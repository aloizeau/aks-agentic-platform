#Requires -Version 7.0

<#
.SYNOPSIS
Turns on the GPU node that serves the local model, and waits until the model answers.

.DESCRIPTION
Creates a paid virtual machine, billed by the hour until gpu-stop.ps1. Checks the
offer and the quotas, shows the plan, then asks. Writes gpu_enabled in
terraform/platform/gpu.auto.tfvars, which gets its previous content back when
nothing was changed. -WhatIf stops after the plan. Safe to run again after a
timeout: it goes back to waiting.

.EXAMPLE
./scripts/gpu-start.ps1 -SubscriptionId <id>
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

$outputs = Get-PlatformOutput
$workspace = $outputs['kaito_workspace']
$namespace = $outputs['local_model_namespace']
$model = $outputs['local_model_published_name']
if (-not ($workspace -and $namespace -and $model)) {
    throw "Aucun modèle local n'est publié : le GPU ne servirait à rien. Renseignez kaito_model dans terraform/platform/terraform.tfvars (null le retire), lancez deploy-platform.ps1, puis relancez ce script."
}

$size = (Get-GpuSetting).InstanceType
$pools = @(Get-GpuPool -ResourceGroup $target.ResourceGroup -Cluster $target.Cluster)
$refused = @(Get-GpuCheck -Location (Get-TerraformOutput 'location') -InstanceType $size -Pools $pools | Where-Object { -not $_.Ok })
if ($refused) {
    throw "Le nœud GPU ne peut pas être créé, rien n'a été changé :`n  $(($refused | ForEach-Object { "$($_.Check) : $($_.Detail)" }) -join "`n  ")"
}

$billed = "Le nœud GPU $size est facturé à l'heure tant qu'il existe, même sans appel. Pour l'éteindre : ./scripts/gpu-stop.ps1 -SubscriptionId <SubscriptionId>"

function Format-Condition([object]$Condition) {
    # The messages of Azure quote the identifiers of its resources.
    (Protect-Text "$($Condition['type']) = $($Condition['status']) $($Condition['reason']) $($Condition['message'])").Trim()
}

# Reads what is missing before the model answers: nothing when it is ready.
# WorkspaceSucceeded is not enough: KAITO 0.6.0 sets it as soon as the Deployment
# exists on a second pass, even when the pod never became ready.
function Get-ModelProblem([string]$Kubeconfig) {
    try {
        $status = @{}
        foreach ($kind in 'workspace', 'deployment') {
            # Helm has created the Workspace; KAITO creates the Deployment once the
            # node is ready.
            $text = (Get-KubectlOutput --kubeconfig $Kubeconfig --request-timeout=20s -n $namespace get "$kind/$workspace" --ignore-not-found -o json) -join "`n"
            $json = if ($text.Trim()) { $text | ConvertFrom-Json -AsHashtable }
            $status[$kind] = if ($json -and $json['status']) { $json['status'] } else { @{} }
        }
    } catch {
        "Lecture impossible : $(("$_" -split "`n") -join ' ')"
        return
    }

    $conditions = @($status['workspace']['conditions'] | Where-Object { $_ })
    $succeeded = $conditions | Where-Object { $_['type'] -eq 'WorkspaceSucceeded' -and $_['status'] -eq 'True' }
    $available = @($status['deployment']['conditions'] | Where-Object { $_ -and $_['type'] -eq 'Available' })
    $replicas = [int]$status['deployment']['readyReplicas']
    if ($succeeded -and $replicas -ge 1 -and ($available | Where-Object { $_['status'] -eq 'True' })) { return }

    if (-not $conditions) { "Workspace $workspace : aucune condition" }
    foreach ($condition in $conditions) { "Workspace $workspace : $(Format-Condition $condition)" }
    if (-not $available) { "Deployment $workspace : absent ou sans état" }
    foreach ($condition in $available) { "Deployment $workspace : $(Format-Condition $condition), $replicas réplique(s) prête(s)" }
}

$planFile = 'gpu-start.tfplan'
$kubeconfig = [IO.Path]::GetTempFileName()
$previous = Set-GpuFlag -Enabled $true
# Until something may have changed, every way out gives the file back.
$restore = $true
try {
    Invoke-Terraform -Platform -Arguments 'plan', '-input=false', '-var', "subscription_id=$($account.Id)", "-out=$planFile" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix -Platform)
    Assert-PlanDestroyAllowed -Changes $changes -Only @()
    # Another variable file could win over the one written here.
    $variables = Get-PlanVariable -PlanFile $planFile -Platform
    if (-not $variables['gpu_enabled']) {
        throw "Refus : le plan garde gpu_enabled = false. Un autre fichier .auto.tfvars de terraform/platform l'emporte sur gpu.auto.tfvars : retirez-en gpu_enabled."
    }
    if ($variables['gpu_instance_type'] -ne $size) {
        throw "Refus : le plan demande la taille $($variables['gpu_instance_type']), alors que les contrôles ont porté sur $size. Fixez gpu_instance_type dans terraform/platform/terraform.tfvars seulement."
    }

    if ($changes) {
        if (-not $PSCmdlet.ShouldProcess("cluster $($target.Cluster) (abonnement $($account.Name))",
                "Appliquer ce plan et créer un nœud GPU $size, facturé à l'heure tant qu'il existe")) {
            return
        }
    } elseif ($WhatIfPreference) {
        return
    }
    # Before the node exists: a failure here costs nothing.
    $null = Invoke-Az aks get-credentials --resource-group $target.ResourceGroup --name $target.Cluster --admin --file $kubeconfig --overwrite-existing

    # Before the apply: an interruption there leaves the node, and nothing after it
    # is displayed.
    Write-Information $billed -InformationAction Continue
    $restore = $false
    if ($changes) {
        try {
            Invoke-Terraform -Platform -Arguments 'apply', '-input=false', $planFile -Show
        } catch {
            if (-not (Test-ApplyStarted $_)) {
                $restore = $true
                throw "$_`nL'application a échoué avant tout changement : gpu.auto.tfvars retrouve son contenu précédent. Corrigez la cause, puis relancez ce script."
            }
            # The models release goes first: the "stopped" answer may be gone already.
            throw "$_`nL'application s'est arrêtée en cours de route, et gpu_enabled reste à true. Un nœud GPU $size peut exister et être facturé. Le modèle publié $model peut ne plus renvoyer le message d'arrêt : il répond alors un 503 brut, jusqu'à ce que gpu-stop.ps1 soit lancé. Corrigez la cause et relancez ce script, ou éteignez : ./scripts/gpu-stop.ps1 -SubscriptionId <SubscriptionId>"
        }
    } else {
        Write-Information 'Rien à changer : le GPU est déjà demandé.' -InformationAction Continue
    }

    Write-Information "Attente du modèle, 45 minutes au plus (création du nœud, puis chargement). D'ici là, $model répond un 503 brut, par exemple « dns resolution failed »." -InformationAction Continue
    $shown = ''
    for ($attempt = 1; $attempt -le 90; $attempt++) {
        if ($attempt -gt 1) { Start-Sleep -Seconds 30 }
        $problem = @(Get-ModelProblem $kubeconfig)
        if (-not $problem) { break }
        if ("$problem" -ne $shown) {
            $shown = "$problem"
            Write-Information ($problem -join "`n") -InformationAction Continue
        }
    }
    if ($problem) {
        Write-Information "Dernier état :`n$($problem -join "`n")" -InformationAction Continue
        throw "Le modèle local n'est pas prêt après 45 minutes. $billed`nPour attendre encore, relancez ce script."
    }
    Write-Information "Modèle local prêt : $model`n$billed" -InformationAction Continue
} finally {
    if ($restore) { Restore-GpuFlag $previous }
    # A plan file holds secrets in clear text, the kubeconfig an admin certificate.
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' 'platform' $planFile), $kubeconfig -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
