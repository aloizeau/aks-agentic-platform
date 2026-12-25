#Requires -Version 7.0

<#
.SYNOPSIS
Destroys the cluster platform (terraform/platform). The Azure resources are kept.

.DESCRIPTION
Needs a started cluster. Shows the destruction plan, then asks to type the name
of the cluster. -WhatIf stops after the plan. Run it before destroy.ps1. Refuses
while the GPU is on: only gpu-stop.ps1 checks that its node is gone.

.EXAMPLE
./scripts/destroy-platform.ps1 -SubscriptionId <id> -WhatIf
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

Assert-Tool az, terraform
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue
$target = Get-PlatformTarget -Prefix $Prefix
$cluster = $target.Cluster

# gpu-stop.ps1 needs the platform state this script empties.
$gpuPools = @()
$clusterGone = $false
try {
    $gpuPools = @(Get-GpuPool -ResourceGroup $target.ResourceGroup -Cluster $cluster | ForEach-Object { $_['name'] })
} catch {
    # Without a cluster there is no pool. Any other failure proves nothing.
    if ("$_" -notmatch '\((ResourceNotFound|ResourceGroupNotFound)\)') {
        throw "Refus : impossible de savoir s'il reste un nœud GPU, facturé tant qu'il existe. Réessayez, ou lancez d'abord gpu-stop.ps1.`n$_"
    }
    $clusterGone = $true
}
if (-not $clusterGone -and ($gpuPools -or (Get-GpuSetting).Enabled)) {
    $reason = if ($gpuPools) { "pool $($gpuPools -join ', ')" } else { 'gpu_enabled vaut true' }
    throw "Refus : le GPU est allumé ($reason) et son nœud resterait facturé après la destruction. Éteignez-le d'abord : ./scripts/gpu-stop.ps1 -SubscriptionId <SubscriptionId>"
}

$planFile = 'platform-destroy.tfplan'
try {
    Initialize-Terraform -Platform -Show
    Invoke-Terraform -Platform -Arguments 'plan', '-destroy', '-input=false', "-out=$planFile", '-var', "subscription_id=$($account.Id)" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix -Platform)
    if (-not $changes) {
        Write-Information 'Rien à détruire.' -InformationAction Continue
        return
    }

    # The destruction plan lists what the state holds: no extra call.
    # ForEach-Object: on an array, .Address is a method of the array itself.
    if (($changes | ForEach-Object Address) -match 'kagent|substrate') {
        Write-Information 'Attention : le volume rustfs-data (snapshots des agents) et les autorités de certification disparaissent avec la plateforme.' -InformationAction Continue
    }

    # The volume goes with the namespace, which Terraform manages.
    if (($changes | ForEach-Object Address) -match 'helm_release\.kps|kubernetes_namespace_v1\.monitoring') {
        Write-Information "Attention : le volume de Prometheus (historique d'usage et de coût) disparaît avec la plateforme." -InformationAction Continue
    }

    if (-not $PSCmdlet.ShouldProcess("cluster $cluster (abonnement $($account.Name))", "Détruire les $($changes.Count) ressources de la plateforme")) {
        return
    }
    if ((Read-Host "Retapez le nom du cluster ($cluster) pour confirmer") -cne $cluster) {
        throw "Nom différent : rien n'a été détruit."
    }

    # The saved plan: exactly what was checked and shown, nothing recomputed.
    Invoke-Terraform -Platform -Arguments 'apply', '-input=false', $planFile -Show
    Write-Information 'Plateforme du cluster détruite.' -InformationAction Continue
} finally {
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' 'platform' $planFile) -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
