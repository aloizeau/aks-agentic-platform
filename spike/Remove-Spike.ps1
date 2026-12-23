<#
.SYNOPSIS
Deletes the resource group of the spike, rg-<Prefix>-spike, and nothing else.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Location', Justification = 'The three scripts take the same parameters.')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [string]$Location = 'swedencentral',

    # The pattern and the fixed suffix are what keeps every other group out of reach.
    [ValidatePattern('^[a-z0-9]{1,20}$')]
    [string]$Prefix = 'agtspk'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resourceGroup = "rg-$Prefix-spike"

# Runs an external tool and throws when it fails, which PowerShell does not do by itself.
function Invoke-Tool {
    param([string]$Name, [string[]]$Arguments)

    Set-Variable -Name LASTEXITCODE -Scope Global -Value 0 -WhatIf:$false -Confirm:$false
    & $Name @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Échec (code $LASTEXITCODE) : $Name $($Arguments -join ' ')"
    }
}

Invoke-Tool az @('account', 'set', '--subscription', $SubscriptionId)
$subscriptionName = Invoke-Tool az @('account', 'show', '--query', 'name', '--output', 'tsv')
Write-Information "Abonnement courant : $subscriptionName ($SubscriptionId)" -InformationAction Continue

if ((Invoke-Tool az @('group', 'exists', '--name', $resourceGroup)) -ne 'true') {
    Write-Information "$resourceGroup n'existe pas : rien à supprimer." -InformationAction Continue
    return
}

if ($PSCmdlet.ShouldProcess("abonnement $subscriptionName", "Supprimer $resourceGroup et tout son contenu")) {
    Invoke-Tool az @('group', 'delete', '--name', $resourceGroup, '--yes')
    Write-Information "$resourceGroup supprimé." -InformationAction Continue
}
