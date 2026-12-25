#Requires -Version 7.0

<#
.SYNOPSIS
Turns off the GPU node that serves the local model, and proves that it is gone.

.DESCRIPTION
Shows the plan, then asks. The plan may destroy the release of the local model
and nothing else. The Workspace disappears before its node: the script succeeds
only once no node pool of KAITO is left, and deletes those that stay after 15
minutes. The model stays published, and the gateway answers that it is stopped.
-WhatIf stops after the plan. Safe to run again.

.EXAMPLE
./scripts/gpu-stop.ps1 -SubscriptionId <id>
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
$pool = @{ ResourceGroup = $target.ResourceGroup; Cluster = $target.Cluster }

# Waits 15 minutes at most and returns the names of the pools that are left. A
# list that cannot be read is not an empty one.
function Wait-GpuPoolRemoval {
    for ($attempt = 1; $attempt -le 30; $attempt++) {
        if ($attempt -gt 1) { Start-Sleep -Seconds 30 }
        $failure = $null
        try { $names = @(Get-GpuPool @pool | ForEach-Object { $_['name'] }) }
        catch { $failure = "$_"; continue }
        if (-not $names) { return }
        if ($attempt -eq 1) { Write-Information "Attente de la suppression du nœud GPU, 15 minutes au plus : $($names -join ', ')" -InformationAction Continue }
    }
    if ($failure) {
        throw "Impossible de vérifier que le nœud GPU a disparu : il est peut-être encore facturé. Relancez gpu-stop.ps1.`n$failure"
    }
    $names
}

$planFile = 'gpu-stop.tfplan'
$null = Initialize-Terraform -Platform
$previous = Set-GpuFlag -Enabled $false
# Until something may have changed, every way out gives the file back.
$restore = $true
try {
    Invoke-Terraform -Platform -Arguments 'plan', '-input=false', '-var', "subscription_id=$($account.Id)", "-out=$planFile" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix -Platform)
    Assert-PlanDestroyAllowed -Changes $changes -Only 'helm_release.local_model[0]'
    # Another variable file could win over the one written here. The Workspace would
    # stay, and KAITO would replace the node this script deletes.
    if ((Get-PlanVariable -PlanFile $planFile -Platform)['gpu_enabled']) {
        throw "Refus : le plan garde gpu_enabled = true. Un autre fichier .auto.tfvars de terraform/platform l'emporte sur gpu.auto.tfvars : retirez-en gpu_enabled. Le GPU reste allumé, et facturé."
    }

    if (-not $PSCmdlet.ShouldProcess("cluster $($target.Cluster) (abonnement $($account.Name))",
            'Appliquer ce plan, puis supprimer le nœud GPU du modèle local')) {
        return
    }

    $restore = $false
    if ($changes) {
        try {
            Invoke-Terraform -Platform -Arguments 'apply', '-input=false', $planFile -Show
        } catch {
            if (-not (Test-ApplyStarted $_)) {
                $restore = $true
                throw "$_`nL'application a échoué avant tout changement : gpu.auto.tfvars retrouve son contenu précédent. Un GPU allumé reste allumé, et facturé. Corrigez la cause, puis relancez gpu-stop.ps1."
            }
            throw "$_`nL'application s'est arrêtée en cours de route, et gpu_enabled reste à false. Le nœud GPU existe peut-être encore, et serait facturé. Corrigez la cause, puis relancez gpu-stop.ps1."
        }
    }

    # KAITO deletes the node, some time after the Workspace. Not before the apply:
    # it would create a new one.
    $left = @(Wait-GpuPoolRemoval)
    if ($left) {
        foreach ($name in $left) {
            Write-Information "Le nœud GPU $name est toujours là : suppression directe." -InformationAction Continue
            # KAITO may be deleting it at last: only the next reading counts.
            try { $null = Invoke-Az aks nodepool delete --resource-group $target.ResourceGroup --cluster-name $target.Cluster --name $name --no-wait }
            catch { Write-Information "$_" -InformationAction Continue }
        }
        $left = @(Wait-GpuPoolRemoval)
    }
    if ($left) {
        throw "GPU encore facturé : le cluster $($target.Cluster) garde le(s) pool(s) $($left -join ', '). Relancez gpu-stop.ps1, ou supprimez-les dans le portail Azure."
    }
    Write-Information "GPU éteint : plus aucun nœud GPU, plus rien n'est facturé pour lui. La passerelle répond que le modèle local est arrêté." -InformationAction Continue
} finally {
    if ($restore) { Restore-GpuFlag $previous }
    # A plan file holds secrets in clear text.
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' 'platform' $planFile) -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
