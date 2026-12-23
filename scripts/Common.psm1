#Requires -Version 7.0

# Shared functions of the operating scripts. Every external tool goes through a
# wrapper here, so that the tests can replace it.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Exit codes are checked by Invoke-External.
$PSNativeCommandUseErrorActionPreference = $false

$script:terraformDirectory = Join-Path $PSScriptRoot '..' 'terraform'

# Filled by Confirm-Subscription: values replaced in everything displayed, and
# the subscription every later az call is pinned to.
$script:hiddenValues = @{}
$script:subscriptionId = $null

# Terraform only registers the core set (terraform/providers.tf): preflight.ps1
# reports the missing ones and deploy.ps1 registers them.
$script:requiredProviders = @(
    'Microsoft.Compute'
    'Microsoft.ContainerService'
    'Microsoft.CognitiveServices'
    'Microsoft.DBforPostgreSQL'
    'Microsoft.KeyVault'
    'Microsoft.Network'
    'Microsoft.OperationalInsights'
    'Microsoft.Insights'
    'Microsoft.ContainerRegistry'
    'Microsoft.ManagedIdentity'
    'Microsoft.Storage'
    'Microsoft.Consumption'
)

function Protect-Text([string]$Text) {
    foreach ($value in $script:hiddenValues.Keys) {
        $Text = $Text -ireplace [regex]::Escape($value), $script:hiddenValues[$value]
    }
    $Text
}

# Runs an external tool and throws when it fails, which PowerShell does not do by
# itself. Returns its standard output, or displays everything with -Show.
function Invoke-External {
    param([string]$Tool, [string[]]$Arguments, [switch]$Show)

    Set-Variable -Name LASTEXITCODE -Scope Global -Value 0 -WhatIf:$false -Confirm:$false
    $output = [Collections.Generic.List[string]]::new()
    $failure = [Collections.Generic.List[string]]::new()
    & $Tool @Arguments 2>&1 | ForEach-Object {
        $line = "$_"
        if ($Show) { Write-Information (Protect-Text $line) -InformationAction Continue }
        if ($_ -is [Management.Automation.ErrorRecord]) { $failure.Add($line) } else { $output.Add($line) }
    }
    if ($LASTEXITCODE -ne 0) {
        # Only the command words: the option values hold identifiers.
        $words = @(foreach ($argument in $Arguments) {
                if ($argument -like '-chdir=*') { continue }
                if ($argument.StartsWith('-')) { break }
                $argument
            })
        $detail = if ($Show) { '' } else { "`n" + (@($failure) + @($output) -join "`n") }
        throw (Protect-Text "Échec (code $LASTEXITCODE) : $Tool $($words -join ' ')$detail")
    }
    if (-not $Show) { $output }
}

# An 'az account set' in another terminal must not redirect a later command.
# 'az ad' reads the directory and has no --subscription option.
function Add-Subscription([object[]]$Arguments) {
    if ($script:subscriptionId -and $Arguments[0] -ne 'ad') {
        $Arguments + @('--subscription', $script:subscriptionId)
    } else {
        $Arguments
    }
}

# No parameter block: every argument, dashes included, goes to the tool.
function Invoke-Az { Invoke-External -Tool az -Arguments (Add-Subscription $args) }

function Invoke-Kubectl { Invoke-External -Tool kubectl -Arguments $args -Show }

# Runs Terraform in the root module. -Show displays the output as it comes.
function Invoke-Terraform {
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$Show)

    Invoke-External -Tool terraform -Arguments (@("-chdir=$script:terraformDirectory") + $Arguments) -Show:$Show
}

# Returns the JSON answer of az as objects (hashtables).
function Get-AzJson {
    $text = (Invoke-External -Tool az -Arguments (@(Add-Subscription $args) + @('--output', 'json'))) -join "`n"
    if ($text.Trim()) { ConvertFrom-Json -InputObject $text -AsHashtable }
}

function Confirm-Subscription {
    param([Parameter(Mandatory)][string]$SubscriptionId)

    # The check reads the current subscription, not the one of an earlier call.
    $script:subscriptionId = $null
    $account = Get-AzJson account show
    if ($account['id'] -ne $SubscriptionId) {
        throw "L'abonnement courant est « $($account['name']) », pas celui passé à -SubscriptionId. Lancez : az account set --subscription <SubscriptionId>"
    }
    $script:hiddenValues[$account['id']] = '<abonnement>'
    $script:hiddenValues[$account['tenantId']] = '<tenant>'
    $script:subscriptionId = $account['id']
    [pscustomobject]@{ Name = $account['name']; Id = $account['id']; TenantId = $account['tenantId'] }
}

function Assert-Tool {
    param([Parameter(Mandatory)][string[]]$Names)

    $missing = @($Names | Where-Object { -not (Get-Command $_ -ErrorAction Ignore) })
    if ($missing) { throw "Outil(s) introuvable(s) dans le PATH : $($missing -join ', ')" }
}

function Get-TerraformOutput {
    param([Parameter(Mandatory)][string]$Name)

    (Invoke-Terraform -Arguments 'output', '-raw', $Name) -join "`n"
}

function Assert-ResourceGroupOwned {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Prefix)

    if (-not $Name.StartsWith("rg-$Prefix", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refus : le groupe de ressources « $Name » ne commence pas par « rg-$Prefix ». Vérifiez -Prefix."
    }
}

# Reads a saved plan, checks every resource group it touches, and returns the
# changes it makes.
function Get-PlanChange {
    param([Parameter(Mandatory)][string]$PlanFile, [Parameter(Mandatory)][string]$Prefix)

    $plan = (Invoke-Terraform -Arguments 'show', '-json', $PlanFile) -join "`n" | ConvertFrom-Json -AsHashtable
    foreach ($resource in @($plan['resource_changes'])) {
        if ($null -eq $resource) { continue }
        $actions = @($resource['change']['actions'])
        if (-not ($actions | Where-Object { $_ -notin 'no-op', 'read' })) { continue }

        foreach ($side in $resource['change']['before'], $resource['change']['after']) {
            if ($null -eq $side) { continue }
            if ($side['resource_group_name']) { Assert-ResourceGroupOwned $side['resource_group_name'] $Prefix }
            # Some resources name their group only inside another identifier.
            foreach ($key in 'id', 'parent_id', 'scope') {
                if ("$($side[$key])" -match '/resourceGroups/([^/]+)') { Assert-ResourceGroupOwned $Matches[1] $Prefix }
            }
            if ($resource['type'] -eq 'azurerm_resource_group' -and $side['name']) {
                Assert-ResourceGroupOwned $side['name'] $Prefix
            }
        }
        [pscustomobject]@{ Address = $resource['address']; Actions = $actions }
    }
}

function Get-MissingResourceProvider {
    $registered = @(Get-AzJson provider list | Where-Object { $_['registrationState'] -eq 'Registered' } |
            ForEach-Object { $_['namespace'] })
    $script:requiredProviders | Where-Object { $_ -notin $registered }
}

Export-ModuleMember -Function Invoke-Az, Invoke-Kubectl, Invoke-Terraform, Get-AzJson, Confirm-Subscription,
Assert-Tool, Get-TerraformOutput, Assert-ResourceGroupOwned, Get-PlanChange, Get-MissingResourceProvider
