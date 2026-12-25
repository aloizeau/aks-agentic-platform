#Requires -Version 7.0

<#
.SYNOPSIS
Turns off the GPU node that serves the local model, and proves that it is gone.

.DESCRIPTION
Shows the plan, then asks. The plan may destroy the release of the local model
and nothing else, and may create nothing. The Workspace disappears before its
node: the script succeeds only once the cluster has no Workspace and no NodeClaim
left, and Azure no node pool of KAITO. It deletes the pools that stay after 15
minutes, never while a Workspace or a NodeClaim could have them created again. The model stays published, and the gateway answers that it is stopped.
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

Assert-Tool az, terraform, kubectl
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue
$target = Get-PlatformTarget -Prefix $Prefix
$azureNames = "--resource-group $($target.ResourceGroup) --cluster-name $($target.Cluster)"
$listPools = "az aks nodepool list $azureNames --query `"[].{name:name, labels:nodeLabels}`""
$getCredentials = "az aks get-credentials --resource-group $($target.ResourceGroup) --name $($target.Cluster) --admin"

# What can still be billed, in the order KAITO removes it: the Workspace, its
# NodeClaim, then the node pool. Read in that order, nothing slips between two
# readings. Throws on an answer it does not understand.
function Get-GpuRemainder {
    $objects = @{}
    foreach ($kind in 'workspaces.kaito.sh', 'nodeclaims.karpenter.sh') {
        $list = (Get-KubectlOutput --kubeconfig $kubeconfig --request-timeout=20s get $kind --all-namespaces -o json) -join "`n" | ConvertFrom-Json -AsHashtable
        if ($list -isnot [Collections.IDictionary] -or -not $list.Contains('items')) { throw "Réponse illisible de kubectl get $kind." }
        $objects[$kind] = @($list['items'] | Where-Object { $_ } | ForEach-Object { $_['metadata'] })
    }
    [pscustomobject]@{
        Workspaces = $objects['workspaces.kaito.sh']
        # Node auto-provisioning is off (terraform/modules/foundation): only KAITO makes them.
        Claims     = @($objects['nodeclaims.karpenter.sh'] | ForEach-Object { $_['name'] })
        Pools      = @(Get-GpuPool -ResourceGroup $target.ResourceGroup -Cluster $target.Cluster | ForEach-Object { $_['name'] })
    }
}

# KAITO creates a new node for a Workspace or a NodeClaim whose pool is deleted.
function Assert-NoKaitoObject([object]$Remainder) {
    $commands = @(
        foreach ($workspace in $Remainder.Workspaces) { "kubectl delete workspaces.kaito.sh $($workspace['name']) --namespace $($workspace['namespace'])" }
        if (-not $Remainder.Workspaces) { foreach ($claim in $Remainder.Claims) { "kubectl delete nodeclaims.karpenter.sh $claim" } }
    )
    if ($commands) {
        $names = @($Remainder.Workspaces | ForEach-Object { "Workspace $($_['name'])" }) + @($Remainder.Claims | ForEach-Object { "NodeClaim $_" })
        throw "GPU encore facturé, ou sur le point de l'être : il reste dans le cluster $($names -join ', '), pour qui KAITO garde ou recrée un nœud. Aucun pool n'a été supprimé directement. Lancez :`n  $($commands -join "`n  ")`npuis relancez gpu-stop.ps1. (Identifiants de kubectl : $getCredentials)"
    }
}

# Waits 15 minutes at most and returns what is left, or nothing. What cannot be
# read is not gone.
function Wait-GpuRemoval {
    for ($attempt = 1; $attempt -le 30; $attempt++) {
        if ($attempt -gt 1) { Start-Sleep -Seconds 30 }
        $failure = $null
        try { $remainder = Get-GpuRemainder }
        catch { $failure = "$_"; continue }
        # Terraform has deleted its own: this one is not in the state, and stays.
        $kept = @($remainder.Workspaces | Where-Object { -not $_['deletionTimestamp'] })
        if ($kept) { Assert-NoKaitoObject $remainder }
        if (-not ($remainder.Workspaces -or $remainder.Claims -or $remainder.Pools)) { return }
        if ($attempt -eq 1) {
            Write-Information "Attente de la suppression du nœud GPU, 15 minutes au plus. $(@($remainder.Claims + $remainder.Pools) -join ', ')" -InformationAction Continue
        }
    }
    if ($failure) {
        # What cannot be read may never be: name the way out by hand. The pool goes
        # last, or KAITO creates it again for its Workspace.
        throw @"
Impossible de vérifier que le nœud GPU a disparu : il est peut-être encore facturé. Relancez gpu-stop.ps1.
$failure
Si l'échec se répète, supprimez-le à la main, dans cet ordre (identifiants de kubectl : $getCredentials) :
  1. kubectl get workspaces.kaito.sh --all-namespaces
     et, s'il en reste un : kubectl delete workspaces.kaito.sh <nom> -n <namespace>
  2. kubectl get nodeclaims.karpenter.sh
     KAITO doit les supprimer après le Workspace : laissez-lui quelques minutes.
  3. Seulement quand il ne reste plus aucun Workspace, sinon KAITO recrée le pool :
     $listPools
     puis, pour chaque pool dont les labels contiennent kaito.sh/workspace :
     az aks nodepool delete $azureNames --name <pool>
  4. Relancez la liste des pools : tant qu'un pool GPU y figure, il est facturé.
"@
    }
    $remainder
}

$planFile = 'gpu-stop.tfplan'
$null = Initialize-Terraform -Platform
$kubeconfig = [IO.Path]::GetTempFileName()
$previous = Set-GpuFlag -Enabled $false
# Until something may have changed, every way out gives the file back.
$restore = $true
try {
    Invoke-Terraform -Platform -Arguments 'plan', '-input=false', '-var', "subscription_id=$($account.Id)", "-out=$planFile" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix -Platform)
    $created = @($changes | Where-Object { $_.Actions -contains 'create' } | ForEach-Object { $_.Address })
    if ($created) {
        throw "Refus : éteindre le GPU ne crée rien, alors que le plan crée ou remplace :`n  $($created -join "`n  ")`ngpu.auto.tfvars retrouve son contenu précédent. Un GPU allumé reste allumé, et facturé.`nAppliquez d'abord ces créations avec deploy-platform.ps1, puis relancez gpu-stop.ps1.`nSi l'état est vide alors que la plateforme existe, écrivez vous-même gpu_enabled = false dans terraform/platform/gpu.auto.tfvars, et cherchez un pool dont les labels contiennent kaito.sh/workspace, encore facturé s'il existe :`n  $listPools"
    }
    # Only kaito_model = null removes it. deploy-platform.ps1, which the next guard
    # names, would refuse that value while the GPU is on.
    if ($changes | Where-Object { $_.Address -eq 'kubernetes_namespace_v1.local_model[0]' -and $_.Actions -contains 'delete' }) {
        throw "Refus : kaito_model vaut null, et le plan détruit le namespace du modèle local, où KAITO doit encore travailler pour supprimer son nœud. Un GPU allumé reste allumé, et facturé. Remettez kaito_model à sa valeur précédente dans terraform/platform/terraform.tfvars (sans cette ligne, c'est Phi-4-mini), et retirez local_model s'il y est. Relancez gpu-stop.ps1, puis remettez kaito_model = null et lancez deploy-platform.ps1 -AllowDestroy."
    }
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

    # Before the apply: without it, nothing could be verified afterwards.
    $null = Invoke-Az aks get-credentials --resource-group $target.ResourceGroup --name $target.Cluster --admin --file $kubeconfig --overwrite-existing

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

    # KAITO deletes the node, some time after the Workspace.
    $remainder = Wait-GpuRemoval
    if ($remainder) {
        Assert-NoKaitoObject $remainder
        foreach ($name in $remainder.Pools) {
            Write-Information "Le nœud GPU $name est toujours là : suppression directe." -InformationAction Continue
            # KAITO may be deleting it at last: only the next reading counts.
            try { $null = Invoke-Az aks nodepool delete --resource-group $target.ResourceGroup --cluster-name $target.Cluster --name $name --no-wait }
            catch { Write-Information "$_" -InformationAction Continue }
        }
        $remainder = Wait-GpuRemoval
    }
    if ($remainder) {
        Assert-NoKaitoObject $remainder
        throw "GPU encore facturé : le cluster $($target.Cluster) garde le(s) pool(s) $($remainder.Pools -join ', '). Relancez gpu-stop.ps1, ou supprimez-les dans le portail Azure."
    }
    Write-Information "GPU éteint : plus aucun nœud GPU, plus rien n'est facturé pour lui. La passerelle répond que le modèle local est arrêté." -InformationAction Continue
} finally {
    if ($restore) { Restore-GpuFlag $previous }
    # A plan file holds secrets in clear text, the kubeconfig an admin certificate.
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' 'platform' $planFile), $kubeconfig -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
