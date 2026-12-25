#Requires -Version 7.0

<#
.SYNOPSIS
Plans the cluster platform (terraform/platform), shows it, and applies it after confirmation.

.DESCRIPTION
Run after deploy.ps1, on a started cluster. -WhatIf stops after the plan. A plan
that destroys or replaces something is refused without -AllowDestroy, and a plan
that touches an Azure resource, or that creates, changes or replaces the release
of the local model, is always refused: only gpu-start.ps1 creates the GPU node.
Safe to run again after a failure.

.EXAMPLE
./scripts/deploy-platform.ps1 -SubscriptionId <id> -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [ValidatePattern('^[a-z0-9]{3,10}$')]
    [string]$Prefix = 'agtevt',

    [switch]$AllowDestroy
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Common.psm1')

Assert-Tool az, terraform
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue
$target = Get-PlatformTarget -Prefix $Prefix

$planFile = 'platform.tfplan'
try {
    Initialize-Terraform -Platform -Show
    Invoke-Terraform -Platform -Arguments 'plan', '-input=false', '-var', "subscription_id=$($account.Id)", "-out=$planFile" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix -Platform)
    $localModel = $changes | Where-Object { $_.Address -eq 'helm_release.local_model[0]' }
    # KAITO takes a new name for a second model, on a second node, and accepts no
    # other change of a Workspace that exists.
    if ($localModel -and ($localModel.Actions -contains 'update' -or ($localModel.Actions -contains 'create' -and $localModel.Actions -contains 'delete'))) {
        throw "Refus : le GPU est allumé, et ce plan change le modèle local. KAITO pourrait créer un second nœud, facturé lui aussi, sans les contrôles de gpu-start.ps1. Dans l'ordre : éteignez le GPU avec gpu-stop.ps1, relancez deploy-platform.ps1, puis rallumez-le avec gpu-start.ps1.`nSi gpu-stop.ps1 refuse parce que d'autres ressources restent à créer : écrivez gpu_enabled = false dans terraform/platform/gpu.auto.tfvars, lancez deploy-platform.ps1 -AllowDestroy, qui retire le modèle local, puis gpu-stop.ps1, qui vérifie que son nœud a disparu."
    }
    if ($localModel -and $localModel.Actions -contains 'create') {
        throw "Refus : ce plan crée le nœud GPU, facturé à l'heure, sans les contrôles de gpu-start.ps1. Remettez d'abord gpu_enabled à false dans terraform/platform (supprimez gpu.auto.tfvars, ou écrivez-y gpu_enabled = false).`nUn gpu-start.ps1 interrompu a pu laisser un nœud GPU que l'état Terraform ne connaît pas, déjà facturé : lancez gpu-stop.ps1, qui le cherche, ou cherchez vous-même un pool dont les labels contiennent kaito.sh/workspace :`n  az aks nodepool list --resource-group $($target.ResourceGroup) --cluster-name $($target.Cluster) --query `"[].{name:name, labels:nodeLabels}`"`nRelancez ensuite ce script, puis allumez le GPU avec gpu-start.ps1."
    }
    Assert-PlanDestroyAllowed -Changes $changes -AllowDestroy:$AllowDestroy

    $gpuStop = './scripts/gpu-stop.ps1 -SubscriptionId <SubscriptionId>'
    $gpuNote = if ($localModel -and $localModel.Actions -contains 'delete') {
        "Attention : le modèle local est retiré, mais son nœud GPU peut rester facturé. Vérifiez qu'il disparaît avec : $gpuStop"
    } elseif ((Get-PlanVariable -PlanFile $planFile -Platform)['gpu_enabled']) {
        "Rappel : le GPU est allumé, et son nœud est facturé à l'heure. Pour l'éteindre : $gpuStop"
    }
    if (-not $changes) {
        Write-Information 'Rien à changer.' -InformationAction Continue
        if ($gpuNote) { Write-Information $gpuNote -InformationAction Continue }
        return
    }

    if (-not $PSCmdlet.ShouldProcess("cluster $($target.Cluster) (abonnement $($account.Name))", 'Appliquer ce plan de la plateforme')) {
        return
    }

    try {
        Invoke-Terraform -Platform -Arguments 'apply', '-input=false', $planFile -Show
    } catch {
        Write-Information 'Échec de terraform apply. Corrigez la cause, puis relancez ce script.' -InformationAction Continue
        if ($gpuNote) { Write-Information $gpuNote -InformationAction Continue }
        throw
    }
    Write-Information 'Plateforme du cluster déployée. Vérifiez-la avec Test-Platform.ps1.' -InformationAction Continue
    if ($gpuNote) { Write-Information $gpuNote -InformationAction Continue }
} finally {
    # A plan file holds secrets in clear text.
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' 'platform' $planFile) -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
