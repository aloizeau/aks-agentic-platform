#Requires -Version 7.0

<#
.SYNOPSIS
Plans phase 1 of the platform, shows it, and applies it after confirmation.

.DESCRIPTION
Creates paid Azure resources. -WhatIf stops after the plan. A plan that destroys
or replaces something is refused without -AllowDestroy. Safe to run again after a
failure.

.EXAMPLE
./scripts/deploy.ps1 -SubscriptionId <id> -WhatIf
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

$planFile = 'deploy.tfplan'
try {
    Invoke-Terraform -Arguments 'init', '-input=false', '-backend-config=backend.hcl' -Show
    # -var wins over terraform.tfvars: Terraform acts on the confirmed subscription.
    # The id as az writes it: another case would change IDs built from it.
    Invoke-Terraform -Arguments 'plan', '-input=false', '-var', "subscription_id=$($account.Id)",
    '-var', 'deploy_platform=false', "-out=$planFile" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix)
    $destroyed = @($changes | Where-Object { $_.Actions -contains 'delete' })
    $created = @($changes | Where-Object { $_.Actions -contains 'create' -and $_.Actions -notcontains 'delete' })
    $updated = @($changes | Where-Object { $_.Actions -contains 'update' })
    Write-Information "Plan : $($created.Count) à créer, $($updated.Count) à modifier, $($destroyed.Count) à détruire ou remplacer." -InformationAction Continue

    if ($destroyed -and -not $AllowDestroy) {
        $list = $destroyed.Address -join "`n  "
        throw "Le plan détruit ou remplace des ressources :`n  $list`nRelisez-le, puis relancez avec -AllowDestroy si c'est voulu."
    }
    if (-not $changes) {
        Write-Information 'Rien à changer.' -InformationAction Continue
        return
    }

    $missing = @(Get-MissingResourceProvider)
    $action = 'Appliquer ce plan (ressources payantes)'
    if ($missing) { $action += " et enregistrer les fournisseurs $($missing -join ', ')" }
    if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", $action)) { return }

    foreach ($namespace in $missing) {
        Write-Information "Enregistrement de $namespace..." -InformationAction Continue
        Invoke-Az provider register --namespace $namespace --wait
    }

    try {
        Invoke-Terraform -Arguments 'apply', '-input=false', $planFile -Show
    } catch {
        Write-Information 'Échec de terraform apply. Vous pouvez relancer ce script sans risque : par exemple, un 403 à l''écriture des secrets Key Vault vient de la propagation des rôles, et disparaît au second passage.' -InformationAction Continue
        throw
    }
    Write-Information 'Phase 1 déployée.' -InformationAction Continue
} finally {
    # A plan file holds secrets in clear text.
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' $planFile) -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
