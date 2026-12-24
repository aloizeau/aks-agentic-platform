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
    param([Parameter(Mandatory)][string]$Path, [switch]$Authenticated, [string]$Model, [hashtable]$Rpc)

    $request = @{
        Uri                = "$script:baseUrl$Path"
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
$null = Initialize-Terraform -Platform
$outputs = (Invoke-Terraform -Platform -Arguments 'output', '-json') -join "`n" | ConvertFrom-Json -AsHashtable
$published = @(if ($outputs -and $outputs['published_models']) { $outputs['published_models']['value'] })
$light = $published | Where-Object { $_ -like 'gpt-light*' } | Select-Object -First 1
# Empty when kagent is disabled: no MCP check then.
$agents = @(if ($outputs -and $outputs['agents']) { $outputs['agents']['value'] })
$agent = if ('platform-guide' -in $agents) { 'platform-guide' } else { $agents | Select-Object -First 1 }
if (-not $published) {
    throw "Aucun modèle dans la sortie published_models de terraform/platform. Déployez la plateforme avec deploy-platform.ps1."
}

$tokenFailure = ''
try {
    $script:token = ((Invoke-Az account get-access-token --scope $scope --query accessToken --output tsv) -join '').Trim()
    if (-not $script:token) { $tokenFailure = 'az a renvoyé un jeton vide.' }
} catch { $tokenFailure = "$_" }

$kubeconfig = [IO.Path]::GetTempFileName()
$forwardLog = [IO.Path]::GetTempFileName()
$forwardErrors = [IO.Path]::GetTempFileName()
$previousKubeconfig = $env:KUBECONFIG
$forward = $null
try {
    $env:KUBECONFIG = $kubeconfig
    $null = Invoke-Az aks get-credentials --resource-group $target.ResourceGroup --name $target.Cluster --admin --file $kubeconfig --overwrite-existing

    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
    $script:baseUrl = "http://127.0.0.1:$port"

    # kubectl reads KUBECONFIG, which it inherits.
    $forward = Start-Process -FilePath kubectl -PassThru -RedirectStandardOutput $forwardLog -RedirectStandardError $forwardErrors -ArgumentList @(
        '-n', 'agentgateway-system', 'port-forward', '--address', '127.0.0.1', 'service/ai-gateway', "${port}:80")
    for ($attempt = 1; "$(Get-Content -Raw -Path $forwardLog)" -notmatch 'Forwarding from'; $attempt++) {
        if ($forward.HasExited -or $attempt -ge 60) {
            throw "kubectl port-forward vers ai-gateway n'a pas démarré. $(Get-Content -Raw -Path $forwardErrors)"
        }
        Start-Sleep -Milliseconds 500
    }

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
    foreach ($check in $withToken.GetEnumerator()) {
        if ($tokenFailure) { Write-Check $check.Key { 'pas de jeton' } }
        else { Write-Check $check.Key $check.Value }
    }
} finally {
    if ($forward) {
        Stop-Process -Id $forward.Id -Force -ErrorAction Ignore
        # Windows keeps the log files open until the process is gone.
        Wait-Process -Id $forward.Id -Timeout 5 -ErrorAction Ignore
    }
    $env:KUBECONFIG = $previousKubeconfig
    # The kubeconfig holds the admin certificate of the cluster.
    Remove-Item -Path $kubeconfig, $forwardLog, $forwardErrors -Force -ErrorAction Ignore
}

if ($script:failed) { exit 1 }
exit 0
