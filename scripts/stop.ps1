#Requires -Version 7.0

<#
.SYNOPSIS
Stops the cluster and the PostgreSQL server to reduce costs. Nothing is deleted, except the GPU node.

.DESCRIPTION
When the GPU is on, runs gpu-stop.ps1 first, which asks its own question, and
does not stop the cluster if a GPU pool remains. A cluster that is already
stopped bills no node: the GPU is then left as it is, with a warning.

.EXAMPLE
./scripts/stop.ps1 -SubscriptionId <id> -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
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

Assert-Tool az
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue

$resourceGroup = "rg-$Prefix"
Assert-ResourceGroupOwned $resourceGroup $Prefix
$cluster = "aks-$Prefix"
$server = "psql-$Prefix"

function Test-GpuOn {
    (Get-GpuSetting).Enabled -or @(Get-GpuPool -ResourceGroup $resourceGroup -Cluster $cluster).Count -gt 0
}

# A KAITO GPU pool is removed with its Workspace, which needs a running cluster.
if ((Get-ClusterPowerState -Prefix $Prefix) -eq 'Stopped') {
    if (Test-GpuOn) {
        Write-Information "Attention : le GPU n'a pas été éteint avant l'arrêt du cluster. Son nœud n'est pas facturé pendant l'arrêt, mais il sera de nouveau facturé dès le prochain démarrage. Lancez alors : ./scripts/gpu-stop.ps1 -SubscriptionId <SubscriptionId>" -InformationAction Continue
    }
} elseif (Test-GpuOn) {
    $parameters = @{ SubscriptionId = $SubscriptionId; Prefix = $Prefix }
    foreach ($name in 'Confirm', 'WhatIf') { if ($PSBoundParameters.ContainsKey($name)) { $parameters[$name] = $PSBoundParameters[$name] } }
    & (Join-Path $PSScriptRoot 'gpu-stop.ps1') @parameters

    # Checked again: the answer to its question may have been no.
    if (-not $WhatIfPreference -and (Test-GpuOn)) {
        throw "Refus : le GPU est encore allumé, et facturé. Éteignez-le avec gpu-stop.ps1, puis relancez stop.ps1. Rien d'autre n'a été arrêté."
    }
}

if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", "Arrêter le cluster $cluster et le serveur PostgreSQL $server")) {
    return
}

if ((Get-ClusterPowerState -Prefix $Prefix) -ne 'Stopped') {
    Invoke-Az aks stop --resource-group $resourceGroup --name $cluster
}
if ((Get-AzJson postgres flexible-server show --resource-group $resourceGroup --name $server)['state'] -ne 'Stopped') {
    Invoke-Az postgres flexible-server stop --resource-group $resourceGroup --name $server
}

Write-Information @"
Cluster et base arrêtés.
Attention : Azure redémarre PostgreSQL tout seul au bout de 7 jours, et sa facturation reprend. Relancez alors stop.ps1.
Reste facturé pendant l'arrêt : les disques, le stockage et les sauvegardes PostgreSQL, l'IP publique, Key Vault,
le registre de conteneurs (ACR), les journaux conservés. Foundry se paie au jeton : rien sans appel.
"@ -InformationAction Continue
