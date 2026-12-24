#Requires -Version 7.0

<#
.SYNOPSIS
Plans the cluster platform (terraform/platform), shows it, and applies it after confirmation.

.DESCRIPTION
Run after deploy.ps1, on a started cluster. -WhatIf stops after the plan. A plan
that destroys or replaces something is refused without -AllowDestroy, and a plan
that touches an Azure resource is always refused. Safe to run again after a
failure.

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
Assert-ResourceGroupOwned "rg-$Prefix" $Prefix
Assert-ClusterRunning -Prefix $Prefix

$planFile = 'platform.tfplan'
try {
    Initialize-Terraform -Platform -Show
    Invoke-Terraform -Platform -Arguments 'plan', '-input=false', '-var', "subscription_id=$($account.Id)", "-out=$planFile" -Show

    $changes = @(Get-PlanChange -PlanFile $planFile -Prefix $Prefix -Platform)
    Assert-PlanDestroyAllowed -Changes $changes -AllowDestroy:$AllowDestroy
    if (-not $changes) {
        Write-Information 'Rien à changer.' -InformationAction Continue
        return
    }

    if (-not $PSCmdlet.ShouldProcess("cluster aks-$Prefix (abonnement $($account.Name))", 'Appliquer ce plan de la plateforme')) {
        return
    }

    try {
        Invoke-Terraform -Platform -Arguments 'apply', '-input=false', $planFile -Show
    } catch {
        Write-Information 'Échec de terraform apply. Corrigez la cause, puis relancez ce script.' -InformationAction Continue
        throw
    }
    Write-Information 'Plateforme du cluster déployée. Vérifiez-la avec Test-Platform.ps1.' -InformationAction Continue
} finally {
    # A plan file holds secrets in clear text.
    Remove-Item -Path (Join-Path $PSScriptRoot '..' 'terraform' 'platform' $planFile) -ErrorAction Ignore -WhatIf:$false -Confirm:$false
}
