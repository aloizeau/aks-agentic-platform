#Requires -Version 7.0

<#
.SYNOPSIS
Stops the cluster and the PostgreSQL server to reduce costs. Nothing is deleted.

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

# A KAITO GPU pool is removed with its Workspace, which needs a running cluster.
$gpuPools = @(Get-AzJson aks nodepool list --resource-group $resourceGroup --cluster-name $cluster |
        Where-Object { $_['nodeLabels'] -and $_['nodeLabels'].Keys -contains 'kaito.sh/workspace' })
if ($gpuPools) {
    throw "Coupez d'abord le GPU : un pool porte le label kaito.sh/workspace (supprimez le Workspace KAITO avec le script du plan 4), puis relancez stop.ps1."
}

if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", "Arrêter le cluster $cluster et le serveur PostgreSQL $server")) {
    return
}

if ((Get-AzJson aks show --resource-group $resourceGroup --name $cluster)['powerState']['code'] -ne 'Stopped') {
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
