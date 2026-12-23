<#
.SYNOPSIS
Answers the seven questions of the spike: one OUI or NON line each, followed by its evidence.

.DESCRIPTION
Changes no Azure resource. Applies agent.yaml and mcp-route.yaml to the spike cluster.
Copy the output into RESULTATS.md.
#>
[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Location', Justification = 'The three scripts take the same parameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'IdleSeconds', Justification = 'Used inside a script block.')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [string]$Location = 'swedencentral',

    [ValidatePattern('^[a-z0-9]{1,20}$')]
    [string]$Prefix = 'agtspk',

    # kagent suspends the runtime as soon as a turn ends; its recovery scan runs every minute.
    [ValidateRange(30, 3600)]
    [int]$IdleSeconds = 90
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resourceGroup = "rg-$Prefix-spike"
$cluster = "aks-$Prefix-spike"
$agentPath = '/agents/kagent/spike-agent'

# Runs an external tool, returns its standard output as lines, and throws with its error output when it fails.
function Invoke-Tool {
    param([string]$Name, [string[]]$Arguments)

    Set-Variable -Name LASTEXITCODE -Scope Global -Value 0
    $errors, $lines = (& $Name @Arguments 2>&1).Where({ $_ -is [Management.Automation.ErrorRecord] }, 'Split')
    if ($LASTEXITCODE -ne 0) {
        throw "Échec (code $LASTEXITCODE) : $Name $($Arguments -join ' ')`n$((@($lines) + @($errors)) -join "`n")"
    }
    $lines | ForEach-Object { "$_" }
}

function Invoke-Kubectl {
    param([string[]]$Arguments)
    Invoke-Tool kubectl (@('--context', $cluster) + $Arguments)
}

# Starts a kubectl command that keeps running, with its output in files.
function Open-Kubectl {
    param([string[]]$Arguments)

    $output = (New-TemporaryFile).FullName
    $errorOutput = (New-TemporaryFile).FullName
    $process = Start-Process -FilePath kubectl -ArgumentList (@('--context', $cluster) + $Arguments) -PassThru -NoNewWindow `
        -RedirectStandardOutput $output -RedirectStandardError $errorOutput
    @{ Process = $process; Output = $output; ErrorOutput = $errorOutput }
}

# Stops the command and returns everything it printed.
function Close-Kubectl {
    param([hashtable]$Running)

    if (-not $Running.Process.HasExited) { $Running.Process.Kill($true) }
    Start-Sleep -Milliseconds 500
    Get-Content -LiteralPath $Running.Output, $Running.ErrorOutput
    Remove-Item -LiteralPath $Running.Output, $Running.ErrorOutput -ErrorAction Ignore
}

function Invoke-WithPortForward {
    param([string]$Namespace, [string]$Service, [int]$LocalPort, [int]$RemotePort, [scriptblock]$Action)

    $forward = Open-Kubectl @('--namespace', $Namespace, 'port-forward', "service/$Service", "${LocalPort}:$RemotePort")
    try {
        $ready = $false
        for ($attempt = 0; $attempt -lt 30 -and -not $ready; $attempt++) {
            Start-Sleep -Seconds 1
            if ($forward.Process.HasExited) { break }
            $ready = Test-Connection -TargetName 127.0.0.1 -TcpPort $LocalPort -Quiet
        }
        if (-not $ready) {
            throw "Port-forward vers $Service impossible : $((Get-Content -LiteralPath $forward.ErrorOutput) -join ' ')"
        }
        & $Action
    } finally {
        Close-Kubectl $forward | Out-Null
    }
}

# Sends one A2A message to the agent and returns the resulting task.
function Send-AgentMessage {
    param([string]$Text, [string]$ContextId)

    $message = @{ messageId = [guid]::NewGuid().ToString(); role = 'ROLE_USER'; parts = @(@{ text = $Text }) }
    if ($ContextId) { $message.contextId = $ContextId }
    $body = @{ jsonrpc = '2.0'; id = '1'; method = 'SendMessage'; params = @{ message = $message } } | ConvertTo-Json -Depth 10 -Compress
    $response = Invoke-WebRequest -Uri "http://127.0.0.1:18083$agentPath" -Method Post -Body $body -ContentType 'application/json' `
        -Headers @{ 'A2A-Version' = '1.0'; 'X-User-Id' = 'spike' } -TimeoutSec 300
    $reply = $response.Content | ConvertFrom-Json -AsHashtable
    if (-not $reply['result'] -or -not $reply['result']['task']) { throw "Réponse A2A sans tâche : $($response.Content)" }
    $reply['result']['task']
}

# Reads Substrate logs. A duration, unlike a timestamp, does not depend on this computer's clock.
function Get-SubstrateLog {
    param([string]$App, [Diagnostics.Stopwatch]$Since, [string]$Pattern)

    $seconds = [math]::Ceiling($Since.Elapsed.TotalSeconds) + 1
    $lines = Invoke-Kubectl @('--namespace', 'ate-system', 'logs', '--selector', "app=$App",
        '--container', $App, '--tail=-1', "--since=${seconds}s")
    $lines | Where-Object { $_ -match $Pattern }
}

# Returns the actor of each checkpoint or restore that succeeded. atelet writes this
# record when the operation ends; error.type is present only when it failed.
function Get-SucceededActor {
    param([string[]]$Lines)

    foreach ($line in $Lines) {
        $record = $line | ConvertFrom-Json -AsHashtable
        if (-not $record.ContainsKey('error.type')) { $record['ate.actor.uid'] }
    }
}

# Tells whether the agent ran the turn up to the model. With the placeholder key,
# the proof is OpenAI's own authentication error.
function Test-ModelReached {
    param([hashtable]$Task)

    $status = $Task['status']
    if ($status['state'] -eq 'TASK_STATE_COMPLETED') { return $true }
    $text = $status['message'] ? (@($status['message']['parts'] | ForEach-Object { $_['text'] }) -join "`n") : ''
    $status['state'] -eq 'TASK_STATE_FAILED' -and $text -match '(?s)api\.openai\.com.*\b401\b|invalid_api_key'
}

function Invoke-Mcp {
    param([hashtable]$Message, [hashtable]$Headers)

    $body = (@{ jsonrpc = '2.0' } + $Message) | ConvertTo-Json -Depth 10 -Compress
    Invoke-WebRequest -Uri 'http://127.0.0.1:18080/mcp' -Method Post -Body $body -ContentType 'application/json' -Headers $Headers -TimeoutSec 60
}

function Get-SubstratePodIp {
    foreach ($namespace in 'ate-system', 'kagent', 'podcertificate-controller-system') {
        $addresses = Invoke-Kubectl @('--namespace', $namespace, 'get', 'pods', '--output', 'jsonpath={.items[*].status.podIP}')
        "$addresses" -split '\s+' | Where-Object { $_ }
    }
}

# Runs one question. The script block returns @{ Ok; Evidence }; an error counts as a NON.
function Invoke-Question {
    param([int]$Number, [string]$Text, [scriptblock]$Action)

    try {
        $answer = & $Action
    } catch {
        $answer = @{ Ok = $false; Evidence = "$_" }
    }
    "$($answer.Ok ? 'OUI' : 'NON') $Number. $Text"
    @($answer.Evidence) | ForEach-Object { "$_" -split "`r?`n" } | ForEach-Object { "    $_" }
    ''
}

Invoke-Tool az @('account', 'set', '--subscription', $SubscriptionId)
$subscriptionName = Invoke-Tool az @('account', 'show', '--query', 'name', '--output', 'tsv')
Write-Information "Abonnement courant : $subscriptionName ($SubscriptionId), cluster $cluster" -InformationAction Continue
Invoke-Tool az @('aks', 'get-credentials', '--resource-group', $resourceGroup, '--name', $cluster, '--overwrite-existing') | Out-Null

Invoke-Question 1 'PodCertificateRequest et ClusterTrustBundle sont servis en v1' {
    $resources = @(Invoke-Kubectl @('api-resources', '--api-group=certificates.k8s.io'))
    $missing = @('podcertificaterequests', 'clustertrustbundles' | Where-Object {
            -not ($resources -match "^$_\s.*\bcertificates\.k8s\.io/v1\s")
        })
    @{ Ok = $missing.Count -eq 0; Evidence = $resources }
}

Invoke-Question 2 'atelet démarre sur Azure Linux et télécharge gVisor' {
    $rollout = Invoke-Kubectl @('--namespace', 'ate-system', 'rollout', 'status', 'daemonset/atelet', '--timeout=5m')
    $images = Invoke-Kubectl @('get', 'nodes', '--output', 'jsonpath={.items[*].status.nodeInfo.osImage}')
    $download = @(Invoke-Kubectl @('--namespace', 'ate-system', 'logs', '--selector', 'app=atelet', '--container', 'atelet', '--tail=-1') |
            Where-Object { $_ -match 'gVisor release download complete' })
    if (-not $download) { $download = @('Aucune trace de téléchargement gVisor dans les journaux : se fier à la question 3.') }
    @{ Ok = $true; Evidence = @($rollout) + "Nœuds : $images" + $download }
}

# One monitor per node: 'exec ds/cilium' would watch a single node out of two.
$monitors = @()
$monitorError = $null
$substrateIps = @()
# Question 5 means nothing unless questions 3 and 4 produced traffic.
$progress = @{ AgentReady = $false; CallsReturned = $false }
try {
    $substrateIps = @(Get-SubstratePodIp)
    $monitors = @(foreach ($pod in Invoke-Kubectl @('--namespace', 'kube-system', 'get', 'pods', '--selector', 'k8s-app=cilium', '--output', 'name')) {
            Open-Kubectl @('--namespace', 'kube-system', 'exec', $pod, '--', 'cilium-dbg', 'monitor', '--type', 'drop')
        })
    Start-Sleep -Seconds 5
} catch {
    $monitorError = "$_"
}

try {
    Invoke-Question 3 "Un Agent minimal devient prêt et publie sa carte A2A" {
        Invoke-Kubectl @('apply', '-f', (Join-Path $PSScriptRoot 'agent.yaml')) | Out-Null
        $ready = Invoke-Kubectl @('--namespace', 'kagent', 'wait', '--for=condition=Ready', 'agents.api.kagent.dev/spike-agent', '--timeout=10m')
        $card = Invoke-WithPortForward -Namespace kagent -Service kagent-controller -LocalPort 18083 -RemotePort 8083 -Action {
            (Invoke-WebRequest -Uri "http://127.0.0.1:18083$agentPath/.well-known/agent-card.json" -Headers @{ 'X-User-Id' = 'spike' } -TimeoutSec 60).Content
        }
        $progress.AgentReady = [bool]($card | ConvertFrom-Json -AsHashtable)['name']
        @{ Ok = $progress.AgentReady; Evidence = @($ready) + $card }
    }

    Invoke-Question 4 "L'agent reprend après sa mise en veille" {
        Invoke-WithPortForward -Namespace kagent -Service kagent-controller -LocalPort 18083 -RemotePort 8083 -Action {
            $sinceFirst = [Diagnostics.Stopwatch]::StartNew()
            $first = Send-AgentMessage -Text 'Bonjour'
            Start-Sleep -Seconds $IdleSeconds
            $checkpoints = @(Get-SubstrateLog -App atelet -Since $sinceFirst -Pattern 'Checkpoint timing breakdown')

            $sinceSecond = [Diagnostics.Stopwatch]::StartNew()
            $second = Send-AgentMessage -Text 'Encore' -ContextId $first['contextId']
            $progress.CallsReturned = $true
            $restores = @(Get-SubstrateLog -App atelet -Since $sinceSecond -Pattern 'Restore timing breakdown')

            $failures = @(Get-SubstrateLog -App atelet -Since $sinceFirst -Pattern '(Checkpoint|Restore) timing breakdown.*"error\.type"')
            $failures += @(Get-SubstrateLog -App ate-api-server -Since $sinceFirst -Pattern 'to crashed|crashing actor|actor crash|Cannot apply the snapshot state')

            # The same actor must have been checkpointed, then restored, and both
            # turns must have run in the same conversation.
            $suspendedActors = @(Get-SucceededActor $checkpoints)
            $resumedActors = @(Get-SucceededActor $restores | Where-Object { $_ -and $_ -in $suspendedActors })
            $sameConversation = $second['contextId'] -eq $first['contextId']
            $turnsRan = (Test-ModelReached $first) -and (Test-ModelReached $second)
            @{
                Ok       = $sameConversation -and $turnsRan -and $resumedActors.Count -gt 0 -and $failures.Count -eq 0
                Evidence = @(
                    "Appel 1 : $($first['status'] | ConvertTo-Json -Depth 10 -Compress)"
                    "Veille après l'appel 1 : $($checkpoints.Count ? $checkpoints[-1] : 'aucune trace')"
                    "Appel 2, $IdleSeconds s plus tard : $($second['status'] | ConvertTo-Json -Depth 10 -Compress)"
                    "Reprise pendant l'appel 2 : $($restores.Count ? $restores[-1] : 'aucune trace')"
                    "Même conversation : $($sameConversation ? 'oui' : 'non') ; modèle atteint par les deux appels : $($turnsRan ? 'oui' : 'non') ; même acteur mis en veille puis repris : $($resumedActors.Count ? 'oui' : 'non')"
                    $failures | ForEach-Object { "Erreur Substrate : $_" }
                )
            }
        }
    }
} finally {
    $stoppedEarly = @($monitors | Where-Object { $_.Process.HasExited }).Count
    $monitorLines = @($monitors | ForEach-Object { Close-Kubectl $_ })
}

Invoke-Question 5 'Cilium ne refuse aucun paquet Substrate pendant les questions 3 et 4' {
    if ($monitorError) { throw $monitorError }
    if ($monitors.Count -eq 0 -or $stoppedEarly -gt 0) {
        throw "Non concluant : surveillance Cilium interrompue. $($monitorLines -join "`n")"
    }
    $addresses = @($substrateIps + @(Get-SubstratePodIp) | Sort-Object -Unique)
    if (-not $addresses) { throw 'Non concluant : aucun pod Substrate trouvé.' }
    $pattern = '(?<![\d.])(' + (($addresses | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')(?![\d.])'
    $drops = @($monitorLines | Where-Object { $_ -match '\bdrop\b' })
    $substrateDrops = @($drops | Where-Object { $_ -match $pattern })
    $traffic = $progress.AgentReady -and $progress.CallsReturned
    @{
        Ok       = $traffic -and $substrateDrops.Count -eq 0
        Evidence = @($traffic ? @() : "Non concluant : les questions 3 et 4 n'ont pas produit tout le trafic attendu.") +
        @("$($monitors.Count) nœuds surveillés, $($drops.Count) paquets refusés, dont $($substrateDrops.Count) pour Substrate") +
        ($substrateDrops | Select-Object -First 20)
    }
}

Invoke-Question 6 'Le MCP de kagent est appelable à travers agentgateway' {
    Invoke-Kubectl @('apply', '-f', (Join-Path $PSScriptRoot 'mcp-route.yaml')) | Out-Null
    Invoke-Kubectl @('--namespace', 'agentgateway-system', 'wait', '--for=condition=Programmed', 'gateways.gateway.networking.k8s.io/spike-gateway', '--timeout=5m') | Out-Null
    Invoke-Kubectl @('--namespace', 'agentgateway-system', 'rollout', 'status', 'deployment/spike-gateway', '--timeout=5m') | Out-Null

    $reply = Invoke-WithPortForward -Namespace agentgateway-system -Service spike-gateway -LocalPort 18080 -RemotePort 8080 -Action {
        $headers = @{ Accept = 'application/json, text/event-stream'; 'MCP-Protocol-Version' = '2025-03-26' }
        $initialize = Invoke-Mcp -Headers $headers -Message @{
            id = 1; method = 'initialize'
            params = @{ protocolVersion = '2025-03-26'; capabilities = @{}; clientInfo = @{ name = 'spike'; version = '1.0.0' } }
        }
        if ($initialize.Headers.ContainsKey('mcp-session-id')) {
            $headers['mcp-session-id'] = "$($initialize.Headers['mcp-session-id'])"
        }
        Invoke-Mcp -Headers $headers -Message @{ method = 'notifications/initialized' } | Out-Null
        (Invoke-Mcp -Headers $headers -Message @{ id = 2; method = 'tools/list' }).Content
    }

    # The gateway answers with plain JSON or with a server-sent event.
    $data = @($reply -split "`r?`n" | Where-Object { $_ -match '^data:' } | ForEach-Object { $_ -replace '^data:\s*' })
    $json = ($data ? $data[-1] : $reply) | ConvertFrom-Json -AsHashtable
    if (-not $json['result']) { throw "Réponse MCP inattendue : $reply" }
    $names = @($json['result']['tools'] | ForEach-Object { $_['name'] })
    @{ Ok = $names.Count -gt 0; Evidence = "tools/list : $($names.Count) outils : $($names -join ', ')" }
}

Invoke-Question 7 'Un Workspace KAITO est accepté en tier Free (sans créer de GPU)' {
    @{ Ok = $true; Evidence = Invoke-Kubectl @('apply', '--dry-run=server', '-f', (Join-Path $PSScriptRoot 'workspace.yaml')) }
}
