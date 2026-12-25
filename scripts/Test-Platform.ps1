#Requires -Version 7.0

<#
.SYNOPSIS
Checks, without changing anything, that the internal gateway answers as expected.

.DESCRIPTION
Reaches the ai-gateway Service through kubectl port-forward, with cluster
credentials written to a temporary file (your kubeconfig is left alone). One OUI
or NON line per check; exit code 1 when a check fails. The token of the signed-in
user is never displayed. The chat check calls the first published model whose name
starts with gpt-light, billed per token, and fails when there is none. When agents
are published, three more checks reach the kagent MCP endpoint (/mcp); the last
one asks an agent a question, billed per token too.

One more line for each component that is enabled: the local model (or, with the
GPU off, the message the gateway answers in its place), the Scaleway model (billed
per token), Prometheus, and the public hosts of Grafana and of the registry. These
are called over the Internet, without a token.

.EXAMPLE
./scripts/Test-Platform.ps1 -SubscriptionId <id>
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [ValidatePattern('^[a-z0-9]{3,10}$')]
    [string]$Prefix = 'agtevt'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Common.psm1')

$script:token = ''
$script:failed = $false

# Verbose and debug streams stay off: the headers hold the token.
function Send-Request {
    param([Parameter(Mandatory)][string]$Path, [switch]$Authenticated, [string]$Model, [hashtable]$Rpc, [string]$BaseUrl = $script:baseUrl)

    $request = @{
        Uri                = "$BaseUrl$Path"
        Method             = 'Get'
        Headers            = @{}
        TimeoutSec         = 120
        SkipHttpErrorCheck = $true
        # The token must go to the port-forward, never to a proxy.
        NoProxy            = $true
        Verbose            = $false
        Debug              = $false
    }
    # PowerShell 7.0-7.3 does not encode a string body as UTF-8 by itself: both
    # bodies are bytes.
    $jsonType = 'application/json; charset=utf-8'
    if ($Authenticated) { $request.Headers['Authorization'] = "Bearer $script:token" }
    if ($Model) {
        $request.Method = 'Post'
        $request.ContentType = $jsonType
        $request.Body = [Text.Encoding]::UTF8.GetBytes((@{ model = $Model; messages = @(@{ role = 'user'; content = 'Réponds OK.' }) } | ConvertTo-Json -Depth 4))
    }
    # The error record of a failed request keeps its headers, token included:
    # drop the new records and rethrow the message alone.
    $known = @($global:Error)
    if ($Rpc) {
        $request.Method = 'Post'
        $request.ContentType = $jsonType
        # The gateway refuses a client that does not accept both.
        $request.Headers['Accept'] = 'application/json, text/event-stream'
        $request.Body = [Text.Encoding]::UTF8.GetBytes(($Rpc | ConvertTo-Json -Depth 6))
        # TimeoutSec stops at the headers of a stream; this one bounds its silences (7.4+).
        if ($PSVersionTable.PSVersion -ge [version]'7.4') { $request.OperationTimeoutSeconds = 120 }
    }
    try { $response = Invoke-WebRequest @request }
    catch {
        $message = "$($_.Exception.Message)"
        if ($script:token) { $message = $message.Replace($script:token, '<jeton>') }
        for ($i = $global:Error.Count - 1; $i -ge 0; $i--) {
            if ($global:Error[$i] -notin $known) { $global:Error.RemoveAt($i) }
        }
        throw $message
    }
    $json = $null
    try { $json = $response.Content | ConvertFrom-Json -AsHashtable }
    catch { $json = $null }
    [pscustomobject]@{ Status = [int]$response.StatusCode; Json = $json; Content = "$($response.Content)" }
}

# A request to a public host, as a visitor without a session: no token, and the
# redirect is returned, not followed.
function Send-PublicRequest([string]$Uri, [string]$Method = 'Get') {
    $request = @{
        Uri                = $Uri
        Method             = $Method
        TimeoutSec         = 30
        SkipHttpErrorCheck = $true
        MaximumRedirection = 0
        # A redirect that is not followed is also reported as an error. A host that
        # does not answer still throws.
        ErrorAction        = 'SilentlyContinue'
        Verbose            = $false
        Debug              = $false
    }
    $response = Invoke-WebRequest @request
    [pscustomobject]@{ Status = [int]$response.StatusCode; Location = "$(@($response.Headers['Location'])[0])" }
}

# Forwards a local port to a Service and returns its URL. The caller cleans up
# $script:forwards. kubectl reads KUBECONFIG, which it inherits.
function Open-Forward([string]$Namespace, [string]$Service, [int]$RemotePort) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()

    $log = [IO.Path]::GetTempFileName()
    $errors = [IO.Path]::GetTempFileName()
    $forward = [pscustomobject]@{ Process = $null; Files = @($log, $errors) }
    $script:forwards.Add($forward)
    $forward.Process = Start-Process -FilePath kubectl -PassThru -RedirectStandardOutput $log -RedirectStandardError $errors -ArgumentList @(
        '-n', $Namespace, 'port-forward', '--address', '127.0.0.1', "service/$Service", "${port}:$RemotePort")
    for ($attempt = 1; "$(Get-Content -Raw -Path $log)" -notmatch 'Forwarding from'; $attempt++) {
        if ($forward.Process.HasExited -or $attempt -ge 60) {
            throw "kubectl port-forward vers $Service n'a pas démarré. $(Get-Content -Raw -Path $errors)"
        }
        Start-Sleep -Milliseconds 500
    }
    "http://127.0.0.1:$port"
}

# The answer to request $Id in an MCP body: plain JSON, or the data lines of an
# SSE stream, which may also carry comments and notifications.
function ConvertFrom-McpBody([string]$Content, [int]$Id) {
    $messages = if ($Content.TrimStart().StartsWith('{')) { $Content }
    else {
        foreach ($sseEvent in $Content -split '\r?\n\r?\n') {
            $data = @(foreach ($line in $sseEvent -split '\r?\n') { if ($line -match '^data: ?(.*)$') { $Matches[1] } })
            if ($data) { $data -join "`n" }
        }
    }
    foreach ($message in $messages) {
        try { $json = $message | ConvertFrom-Json -AsHashtable }
        catch { continue }
        if ($json -is [Collections.IDictionary] -and ($json['id'] -eq $Id -or $json['error'])) { return $json }
    }
}

# Posts one JSON-RPC request to /mcp with the token and returns its result. The
# server keeps no session: there is no Mcp-Session-Id to send back.
function Invoke-Mcp([string]$Method, [hashtable]$Params) {
    $response = Send-Request '/mcp' -Authenticated -Rpc @{ jsonrpc = '2.0'; id = 1; method = $Method; params = $Params }
    $message = ConvertFrom-McpBody $response.Content 1
    if ($message -and $message['error']) {
        # $Error keeps what is thrown: mask the token before, in case the server quotes it.
        $reason = "erreur JSON-RPC $($message['error']['code']) : $($message['error']['message'])" -replace '\s+', ' '
        if ($script:token) { $reason = $reason.Replace($script:token, '<jeton>') }
        throw $reason
    }
    if ($response.Status -ne 200) { throw "réponse $($response.Status)" }
    if (-not $message) { throw 'réponse MCP illisible' }
    $message['result']
}

$initialize = @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'Test-Platform'; version = '1' } }

# The body returns nothing on success, else what was wrong.
function Write-Check([string]$Check, [scriptblock]$Body) {
    try { $problem = & $Body }
    catch { $problem = ("$_" -split "`n")[0] }
    if (-not $problem) {
        Write-Information "OUI  $Check" -InformationAction Continue
        return
    }
    $script:failed = $true
    if ($script:token) { $problem = "$problem".Replace($script:token, '<jeton>') }
    Write-Information "NON  $Check : $problem" -InformationAction Continue
}

Assert-Tool az, terraform, kubectl
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue
$target = Get-PlatformTarget -Prefix $Prefix

$scope = Get-TerraformOutput 'gateway_scope'
$outputs = Get-PlatformOutput
$published = @($outputs['published_models'] | Where-Object { $_ })
$light = $published | Where-Object { $_ -like 'gpt-light*' } | Select-Object -First 1
# Empty when kagent is disabled: no MCP check then.
$agents = @($outputs['agents'] | Where-Object { $_ })
$agent = if ('platform-guide' -in $agents) { 'platform-guide' } else { $agents | Select-Object -First 1 }
# Absent from the outputs when the component is not there: no check then.
$localModel = $outputs['local_model_published_name']
$scalewayModel = $outputs['scaleway_published_name']
if (-not $published) {
    throw "Aucun modèle dans la sortie published_models de terraform/platform. Déployez la plateforme avec deploy-platform.ps1."
}

$tokenFailure = ''
try {
    $script:token = ((Invoke-Az account get-access-token --scope $scope --query accessToken --output tsv) -join '').Trim()
    if (-not $script:token) { $tokenFailure = 'az a renvoyé un jeton vide.' }
} catch { $tokenFailure = "$_" }

$kubeconfig = [IO.Path]::GetTempFileName()
$previousKubeconfig = $env:KUBECONFIG
$script:forwards = [Collections.Generic.List[object]]::new()
try {
    $env:KUBECONFIG = $kubeconfig
    $null = Invoke-Az aks get-credentials --resource-group $target.ResourceGroup --name $target.Cluster --admin --file $kubeconfig --overwrite-existing

    $script:baseUrl = Open-Forward 'agentgateway-system' 'ai-gateway' 80

    Write-Check 'GET /v1/models sans jeton répond 401' {
        $status = (Send-Request '/v1/models').Status
        if ($status -ne 401) { "réponse $status" }
    }
    if ($agents) {
        Write-Check '/mcp sans jeton répond 401' {
            $status = (Send-Request '/mcp' -Rpc @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = $initialize }).Status
            if ($status -ne 401) { "réponse $status" }
        }
    }

    if ($tokenFailure) {
        Write-Information "Contrôles avec jeton impossibles : az n'a pas obtenu de jeton pour la portée $scope. Causes probables : le compte connecté n'est pas affecté à l'application API de la passerelle (variable authorized_principal_object_ids de terraform/), ou az est connecté avec un principal de service ou à un autre tenant.`n$tokenFailure" -InformationAction Continue
    }
    $withToken = [ordered]@{
        'La liste des modèles contient les noms publiés' = {
            $response = Send-Request '/v1/models' -Authenticated
            if ($response.Status -ne 200) { return "réponse $($response.Status)" }
            $listed = @(foreach ($model in $response.Json['data']) { $model['id'] })
            $missing = @($published | Where-Object { $_ -notin $listed })
            if ($missing) { "absent(s) : $($missing -join ', ')" }
        }
        "chat/completions sur $(if ($light) { $light } else { 'gpt-light' }) répond 200" = {
            if (-not $light) { return "aucun modèle publié n'a un nom qui commence par gpt-light" }
            $status = (Send-Request '/v1/chat/completions' -Authenticated -Model $light).Status
            if ($status -ne 200) { "réponse $status" }
        }
        'Un modèle inconnu répond 404 model_not_found' = {
            $response = Send-Request '/v1/chat/completions' -Authenticated -Model 'modele-inconnu'
            $code = "$(try { $response.Json['error']['code'] } catch { '' })"
            if ($response.Status -ne 404 -or $code -ne 'model_not_found') { "réponse $($response.Status) $code" }
        }
    }
    if ($agents) {
        # The gateway lets only these two tools through (charts/gateway).
        $withToken['tools/list de /mcp renvoie list_agents et invoke_agent'] = {
            $null = Invoke-Mcp 'initialize' $initialize
            $expected = 'list_agents', 'invoke_agent'
            $listed = @(foreach ($tool in (Invoke-Mcp 'tools/list' @{})['tools']) { $tool['name'] })
            $problems = @(
                $extra = @($listed | Where-Object { $_ -notin $expected })
                if ($extra) { "en trop : $($extra -join ', ')" }
                $missing = @($expected | Where-Object { $_ -notin $listed })
                if ($missing) { "absent(s) : $($missing -join ', ')" }
            )
            $problems -join ' ; '
        }
        $withToken["invoke_agent sur $agent répond un texte"] = {
            $result = Invoke-Mcp 'tools/call' @{
                name      = 'invoke_agent'
                arguments = @{ agent = @{ namespace = 'kagent'; name = $agent }; message = 'Réponds par le mot OUI.' }
            }
            $text = @(foreach ($part in $result['content']) { $part['text'] }) -join ' '
            if ($result['isError']) { return "erreur : $($text -replace '\s+', ' ')" }
            # Without a reply, kagent answers no error: its text is then the task as JSON.
            $task = $result['structuredContent']
            $state = if ($task) { $task['state'] }
            if ($state -ne 'TASK_STATE_COMPLETED') { return "état $(if ($state) { $state } else { 'inconnu' })" }
            if (-not $text.Trim()) { return 'texte vide' }
            $dump = try { $text | ConvertFrom-Json -AsHashtable } catch { $null }
            if ($dump -is [Collections.IDictionary] -and $dump['id'] -and $dump['id'] -eq $task['task_id']) { 'tâche terminée sans réponse' }
        }
    }
    if ($localModel -and $outputs['gpu_enabled']) {
        $withToken["chat/completions sur $localModel, GPU allumé, répond 200"] = {
            $status = (Send-Request '/v1/chat/completions' -Authenticated -Model $localModel).Status
            if ($status -eq 503) { return 'réponse 503 : le modèle se charge encore, ou gpu-start.ps1 a échoué' }
            if ($status -ne 200) { "réponse $status" }
        }
    } elseif ($localModel) {
        $withToken["chat/completions sur $localModel, GPU éteint, répond 503 local_model_stopped"] = {
            $response = Send-Request '/v1/chat/completions' -Authenticated -Model $localModel
            $code = "$(try { $response.Json['error']['code'] } catch { '' })"
            if ($response.Status -ne 503 -or $code -ne 'local_model_stopped') { "réponse $($response.Status) $code" }
        }
    }
    if ($scalewayModel) {
        $withToken["chat/completions sur $scalewayModel répond 200"] = {
            $status = (Send-Request '/v1/chat/completions' -Authenticated -Model $scalewayModel).Status
            if ($status -in 401, 403) {
                return "réponse $status : Scaleway refuse la clé. Le secret scaleway-api-key de Key Vault contient sans doute encore la valeur d'attente (une nouvelle clé met jusqu'à une heure à arriver)"
            }
            if ($status -ne 200) { "réponse $status" }
        }
    }
    foreach ($check in $withToken.GetEnumerator()) {
        if ($tokenFailure) { Write-Check $check.Key { 'pas de jeton' } }
        else { Write-Check $check.Key $check.Value }
    }

    # After the calls above, which the gateway counts.
    if ($outputs['monitoring_enabled']) {
        Write-Check 'Prometheus a au moins une série agentgateway_requests_total' {
            $prometheus = Open-Forward 'monitoring' 'kps-kube-prometheus-stack-prometheus' 9090
            # A new series appears at the next scrape, 30 seconds apart.
            for ($attempt = 1; $attempt -le 7; $attempt++) {
                if ($attempt -gt 1) { Start-Sleep -Seconds 10 }
                $response = Send-Request '/api/v1/query?query=count(agentgateway_requests_total)' -BaseUrl $prometheus
                if ($response.Status -ne 200) { return "réponse $($response.Status)" }
                foreach ($series in $response.Json['data']['result']) { if ([double]$series['value'][1] -gt 0) { return } }
            }
            'aucune série : Prometheus ne collecte pas la passerelle'
        }
    }

    foreach ($publicHost in $outputs['grafana_host'], $outputs['registry_host']) {
        if (-not $publicHost) { continue }
        Write-Check "https://$publicHost/ sans session redirige vers la connexion" {
            $response = Send-PublicRequest "https://$publicHost/"
            if ($response.Status -notin 301, 302, 303, 307, 308) { return "réponse $($response.Status)" }
            # The address holds the tenant and the state of the sign-in: not displayed.
            if ($response.Location -notmatch '^https://login\.microsoftonline\.com/') { 'redirection ailleurs que vers Entra ID' }
        }
    }
    if ($outputs['registry_host']) {
        # The registry has no authentication of its own: its public route takes only
        # GET and HEAD. The gateway answers 404 to a method no route matches; anything
        # else means that the request got past it. Without a body, nothing would be
        # written even then.
        Write-Check "POST https://$($outputs['registry_host'])/v0/apply est refusé par la passerelle (404)" {
            $status = (Send-PublicRequest "https://$($outputs['registry_host'])/v0/apply" 'Post').Status
            if ($status -ge 200 -and $status -le 299) { return "réponse $status, l'écriture dans le registre est ouverte à tous" }
            if ($status -ne 404) { "réponse $status : la route publique ne se limite pas à la lecture" }
        }
    }
} finally {
    foreach ($forward in $script:forwards) {
        if ($forward.Process) {
            Stop-Process -Id $forward.Process.Id -Force -ErrorAction Ignore
            # Windows keeps the log files open until the process is gone.
            Wait-Process -Id $forward.Process.Id -Timeout 5 -ErrorAction Ignore
        }
        Remove-Item -Path $forward.Files -Force -ErrorAction Ignore
    }
    $env:KUBECONFIG = $previousKubeconfig
    # The kubeconfig holds the admin certificate of the cluster.
    Remove-Item -Path $kubeconfig -Force -ErrorAction Ignore
}

if ($script:failed) { exit 1 }
exit 0
