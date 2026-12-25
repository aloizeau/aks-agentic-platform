#Requires -Version 7.0

<#
.SYNOPSIS
Starts the PostgreSQL server then the cluster, and waits for the nodes.

.DESCRIPTION
Billing of the compute resumes. This script never turns the GPU on, but a GPU node
the cluster was stopped with comes back with it: the question then says so.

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

# Read before the question: the list is available on a stopped cluster too.
$gpuWarning = ''
try {
    $gpuPools = @(Get-GpuPool -ResourceGroup $resourceGroup -Cluster $cluster | ForEach-Object { $_['name'] })
    if ($gpuPools) { $gpuWarning = "Le nœud GPU $($gpuPools -join ', ') redémarre avec le cluster, et il est facturé à l'heure" }
    elseif ((Get-GpuSetting).Enabled) { $gpuWarning = "gpu_enabled vaut true : KAITO peut recréer un nœud GPU, facturé à l'heure" }
} catch {
    Write-Verbose "$_"
    $gpuWarning = "L'état du GPU est illisible : un nœud GPU peut redémarrer avec le cluster, et être facturé à l'heure"
}

$question = "Démarrer $server et $cluster (la facturation reprend)"
if ($gpuWarning) { $question += ". ATTENTION : $gpuWarning" }
if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", $question)) {
    return
}

if ($gpuWarning) {
    $gpuWarning = "Attention : $gpuWarning. Pour l'éteindre, une fois le cluster démarré : ./scripts/gpu-stop.ps1 -SubscriptionId <SubscriptionId>"
    # Now and at the end: a failure on the way would hide the second one.
    Write-Information $gpuWarning -InformationAction Continue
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
if ($gpuWarning) {
    Write-Information $gpuWarning -InformationAction Continue
} else {
    Write-Information "Le GPU du modèle local n'est pas concerné. Pour l'allumer : ./scripts/gpu-start.ps1 -SubscriptionId <SubscriptionId>" -InformationAction Continue
}
