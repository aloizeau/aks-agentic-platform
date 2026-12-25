#Requires -Version 7.0

<#
.SYNOPSIS
Starts the PostgreSQL server then the cluster, and waits for the nodes.

.DESCRIPTION
Billing of the compute resumes.

.EXAMPLE
./scripts/start.ps1 -SubscriptionId <id>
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

Assert-Tool az, kubectl
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue

$resourceGroup = "rg-$Prefix"
Assert-ResourceGroupOwned $resourceGroup $Prefix
$cluster = "aks-$Prefix"
$server = "psql-$Prefix"

if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", "Démarrer $server et $cluster (la facturation reprend)")) {
    return
}

try {
    Invoke-Az postgres flexible-server start --resource-group $resourceGroup --name $server
} catch {
    # Azure restarts a stopped server by itself after 7 days.
    $failure = $_
    if ("$failure" -notmatch 'already (been )?(started|running)' -and
        (Get-AzJson postgres flexible-server show --resource-group $resourceGroup --name $server)['state'] -ne 'Ready') {
        throw $failure
    }
    Write-Information "$server est déjà démarré." -InformationAction Continue
}

if ((Get-ClusterPowerState -Prefix $Prefix) -ne 'Running') {
    Invoke-Az aks start --resource-group $resourceGroup --name $cluster
}
Invoke-Az aks get-credentials --resource-group $resourceGroup --name $cluster --admin --overwrite-existing
Invoke-Kubectl --context "$cluster-admin" wait --for=condition=Ready nodes --all --timeout=10m
Write-Information 'Plateforme démarrée.' -InformationAction Continue
# A paid node is never started on the way: it takes its own script.
Write-Information "Le GPU du modèle local n'est pas concerné. Pour l'allumer : ./scripts/gpu-start.ps1 -SubscriptionId <SubscriptionId>" -InformationAction Continue
