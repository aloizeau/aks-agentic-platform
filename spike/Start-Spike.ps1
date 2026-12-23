<#
.SYNOPSIS
Creates the throwaway AKS cluster of the spike and installs kagent, Agent Substrate and agentgateway on it.

.DESCRIPTION
Creates paid Azure resources. Delete them the same day with Remove-Spike.ps1.
Safe to run again after a failure: every step is idempotent.

.EXAMPLE
./spike/Start-Spike.ps1 -SubscriptionId <id> -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [ValidatePattern('^[a-z0-9]+$')]
    [string]$Location = 'swedencentral',

    [ValidatePattern('^[a-z0-9]{1,20}$')]
    [string]$Prefix = 'agtspk'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resourceGroup = "rg-$Prefix-spike"
$cluster = "aks-$Prefix-spike"
$kagentVersion = 'v1.1.1'
$agentgatewayVersion = 'v1.8.1'
$gatewayApiVersion = 'v1.7.0'

# Runs an external tool and throws when it fails, which PowerShell does not do by itself.
function Invoke-Tool {
    param([string]$Name, [string[]]$Arguments)

    Set-Variable -Name LASTEXITCODE -Scope Global -Value 0 -WhatIf:$false -Confirm:$false
    & $Name @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Échec (code $LASTEXITCODE) : $Name $($Arguments -join ' ')"
    }
}

function Install-KagentPlatform {
    # Both variables are restored afterwards. They are read by the installer and by 'kagent install'.
    $previousVersion = $env:KAGENT_VERSION
    $previousKey = $env:OPENAI_API_KEY
    try {
        $env:KAGENT_VERSION = $kagentVersion
        $installer = Invoke-RestMethod -Uri "https://raw.githubusercontent.com/kagent-dev/kagent/$kagentVersion/scripts/get-kagent.ps1"
        & ([scriptblock]::Create($installer))

        # An older kagent found first on the PATH would install its own version.
        $reported = (Invoke-Tool kagent @('version', '--client')) -join "`n"
        $wanted = [regex]::Escape($kagentVersion.TrimStart('v'))
        if ($reported -notmatch "`"kagent_version`":\s*`"v?$wanted`"") {
            throw "Le CLI kagent trouvé n'est pas en version $kagentVersion : retirez l'autre version du PATH, puis relancez."
        }

        # The CLI refuses to install without a key for its default provider
        # (OpenAI). A real key is never sent to this cluster.
        $env:OPENAI_API_KEY = 'spike-placeholder'
        Invoke-Tool kagent @('install', '--profile', 'minimal')
    } finally {
        $env:KAGENT_VERSION = $previousVersion
        $env:OPENAI_API_KEY = $previousKey
    }
}

function Install-Agentgateway {
    Invoke-Tool kubectl @('--context', $cluster, 'apply', '--server-side', '-f',
        "https://github.com/kubernetes-sigs/gateway-api/releases/download/$gatewayApiVersion/standard-install.yaml")

    $registry = $null
    foreach ($candidate in 'oci://cr.agentgateway.dev/charts', 'oci://ghcr.io/agentgateway/charts') {
        try {
            Invoke-Tool helm @('show', 'chart', "$candidate/agentgateway-crds", '--version', $agentgatewayVersion) | Out-Null
            $registry = $candidate
            break
        } catch {
            Write-Information "Pas de réponse de $candidate." -InformationAction Continue
        }
    }
    if (-not $registry) { throw "Aucun registre ne fournit les charts agentgateway $agentgatewayVersion." }
    Write-Information "Charts agentgateway lus depuis $registry (à noter dans RESULTATS.md)." -InformationAction Continue

    foreach ($chart in 'agentgateway-crds', 'agentgateway') {
        Invoke-Tool helm @('upgrade', '--install', $chart, "$registry/$chart", '--version', $agentgatewayVersion,
            '--namespace', 'agentgateway-system', '--create-namespace', '--kube-context', $cluster, '--wait', '--timeout', '5m')
    }
}

Invoke-Tool az @('account', 'set', '--subscription', $SubscriptionId)
$subscriptionName = Invoke-Tool az @('account', 'show', '--query', 'name', '--output', 'tsv')
Write-Information "Abonnement courant : $subscriptionName ($SubscriptionId)" -InformationAction Continue

$versions = (Invoke-Tool az @('aks', 'get-versions', '-l', $Location, '--output', 'json')) -join "`n" | ConvertFrom-Json -AsHashtable
$patches = @($versions['values'] | ForEach-Object { $_['patchVersions'].Keys } | Where-Object { $_ -match '^1\.37\.\d+$' })
if (-not $patches) {
    throw "AKS ne propose aucune version 1.37.x dans $Location. Rien n'a été créé."
}
Write-Information "Versions 1.37 proposées dans ${Location} : $($patches -join ', ')" -InformationAction Continue

if (-not $PSCmdlet.ShouldProcess("abonnement $subscriptionName", "Créer $resourceGroup et le cluster payant $cluster, puis y installer kagent et agentgateway")) {
    return
}

try {
    Invoke-Tool az @('group', 'create', '--name', $resourceGroup, '--location', $Location, '--tags', 'event=paris-2027-02', '--output', 'none')
    Invoke-Tool az @('aks', 'create', '--resource-group', $resourceGroup, '--name', $cluster, '--location', $Location,
        '--kubernetes-version', '1.37', '--os-sku', 'AzureLinux',
        '--network-plugin', 'azure', '--network-plugin-mode', 'overlay', '--network-dataplane', 'cilium',
        '--node-count', '2', '--node-vm-size', 'Standard_D4as_v5',
        '--enable-oidc-issuer', '--enable-workload-identity', '--enable-ai-toolchain-operator',
        '--tier', 'free', '--generate-ssh-keys', '--output', 'none')
    # Also makes this context current: 'kagent install' has no context option.
    Invoke-Tool az @('aks', 'get-credentials', '--resource-group', $resourceGroup, '--name', $cluster, '--overwrite-existing')

    Install-KagentPlatform
    Install-Agentgateway
} catch {
    Write-Warning "Installation incomplète. Si le cluster existe, il est facturé : relancez ce script, ou supprimez tout avec Remove-Spike.ps1."
    throw
}

Write-Information 'Essai prêt. Lancez Test-Spike.ps1, puis Remove-Spike.ps1 le jour même.' -InformationAction Continue
