#Requires -Version 7.0

<#
.SYNOPSIS
Destroys the Azure resources. The Terraform state group, rg-<Prefix>-tfstate, is kept.

.DESCRIPTION
Refuses while the cluster platform is deployed: run destroy-platform.ps1 first.
Shows the destruction plan, then asks to type the name of the resource group.
-WhatIf stops after the plan.

.EXAMPLE
./scripts/destroy.ps1 -SubscriptionId <id> -WhatIf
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

# Destroying the cluster first would leave a platform state nothing can apply.
if (-not (Test-PlatformStateEmpty)) {
    throw "La plateforme du cluster est encore déployée (état de terraform/platform non vide ou illisible). Lancez d'abord destroy-platform.ps1, puis relancez ce script."
}

$planFile = 'destroy.tfplan'
# The id as az writes it: another case would change IDs built from it.
$variables = @('-var', "subscription_id=$($account.Id)")
try {
    Initialize-Terraform -Show

    # A partly destroyed state may have lost its outputs.
    $output = ''
    try { $output = Get-TerraformOutput 'resource_group_name' }
    catch { Write-Verbose "terraform output : $_" }
    # Without the output, Terraform fails or prints a warning instead of a name.
    if ($output -match '^[\w.()-]+$') {
        $resourceGroup = $output
    } else {
        $resourceGroup = "rg-$Prefix"
        Write-Information "Sortie resource_group_name absente de l'état : $resourceGroup supposé." -InformationAction Continue
    }
    Assert-ResourceGroupOwned $resourceGroup $Prefix

    Invoke-Terraform -Arguments (@('plan', '-destroy', '-input=false', "-out=$planFile") + $variables) -Show
    # Also checks every resource group the plan touches.
    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix)
    if (-not $changes) {
        Write-Information 'Rien à détruire.' -InformationAction Continue
        return
    }

    if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", "Détruire les $($changes.Count) ressources de la plateforme ($resourceGroup)")) {
        return
    }
    if ((Read-Host "Retapez le nom du groupe de ressources ($resourceGroup) pour confirmer") -cne $resourceGroup) {
        throw "Nom différent : rien n'a été détruit."
    }

    # The saved plan: exactly what was checked and shown, nothing recomputed.
    Invoke-Terraform -Arguments 'apply', '-input=false', $planFile -Show
    Write-Information "Plateforme détruite. L'état reste dans rg-$Prefix-tfstate." -InformationAction Continue
} catch {
    Write-Information 'Si le cluster ou PostgreSQL sont arrêtés, lancez start.ps1 puis relancez ce script.' -InformationAction Continue
    throw
} finally {
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' $planFile) -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
