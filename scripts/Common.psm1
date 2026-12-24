#Requires -Version 7.0

# Shared functions of the operating scripts. Every external tool goes through a
# wrapper here, so that the tests can replace it.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Exit codes are checked by Invoke-External.
$PSNativeCommandUseErrorActionPreference = $false

$script:terraformDirectory = Join-Path $PSScriptRoot '..' 'terraform'
# The cluster platform: a second root module, with its own state.
$script:platformDirectory = Join-Path $script:terraformDirectory 'platform'

# Filled by Confirm-Subscription: values replaced in everything displayed, and
# the subscription every later az call is pinned to.
$script:hiddenValues = @{}
$script:subscriptionId = $null

# Terraform does not register them (terraform/providers.tf): preflight.ps1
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

# Runs Terraform in the Azure root module, or in the platform root with
# -Platform. -Show displays the output as it comes.
function Invoke-Terraform {
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$Show, [switch]$Platform)

    $directory = if ($Platform) { $script:platformDirectory } else { $script:terraformDirectory }
    Invoke-External -Tool terraform -Arguments (@("-chdir=$directory") + $Arguments) -Show:$Show
}

function Initialize-Terraform {
    param([switch]$Show, [switch]$Platform)

    Invoke-Terraform -Arguments 'init', '-input=false', '-backend-config=backend.hcl' -Show:$Show -Platform:$Platform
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
# changes it makes. The platform root (-Platform) declares no Azure resource:
# any change to one is refused.
function Get-PlanChange {
    param([Parameter(Mandatory)][string]$PlanFile, [Parameter(Mandatory)][string]$Prefix, [switch]$Platform)

    $plan = (Invoke-Terraform -Arguments 'show', '-json', $PlanFile -Platform:$Platform) -join "`n" |
        ConvertFrom-Json -AsHashtable
    foreach ($resource in @($plan['resource_changes'])) {
        if ($null -eq $resource) { continue }
        $actions = @($resource['change']['actions'])
        if (-not ($actions | Where-Object { $_ -notin 'no-op', 'read' })) { continue }

        if ($Platform -and $resource['type'] -match '^(azurerm|azapi|azuread)_') {
            throw "Refus : le plan de la plateforme touche la ressource Azure « $($resource['address']) », alors que terraform/platform n'en déclare aucune."
        }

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

# Says what a plan does, and refuses a destruction without -AllowDestroy.
function Assert-PlanDestroyAllowed {
    param([object[]]$Changes, [switch]$AllowDestroy)

    $destroyed = @($Changes | Where-Object { $_.Actions -contains 'delete' })
    $created = @($Changes | Where-Object { $_.Actions -contains 'create' -and $_.Actions -notcontains 'delete' })
    $updated = @($Changes | Where-Object { $_.Actions -contains 'update' })
    Write-Information "Plan : $($created.Count) à créer, $($updated.Count) à modifier, $($destroyed.Count) à détruire ou remplacer." -InformationAction Continue

    if ($destroyed -and -not $AllowDestroy) {
        # ForEach-Object: on an array, .Address is a method of the array itself.
        $list = ($destroyed | ForEach-Object Address) -join "`n  "
        throw "Le plan détruit ou remplace des ressources :`n  $list`nRelisez-le, puis relancez avec -AllowDestroy si c'est voulu."
    }
}

function Get-ClusterPowerState {
    param(
        [Parameter(Mandatory)][string]$Prefix,
        [string]$ResourceGroup = "rg-$Prefix",
        [string]$Name = "aks-$Prefix"
    )

    (Invoke-Az aks show --resource-group $ResourceGroup --name $Name --query powerState.code --output tsv) -join ''
}

# The cluster the platform root acts on is the one recorded in the Azure state,
# not the one -Prefix names: the two must agree. Reading the state needs no
# running cluster. The API server of a stopped cluster does not answer, hence
# the last check.
function Get-PlatformTarget {
    param([Parameter(Mandatory)][string]$Prefix)

    # Without them, terraform init fails with an error that names no remedy.
    foreach ($file in 'backend.hcl', 'platform/backend.hcl') {
        if (-not (Test-Path (Join-Path $script:terraformDirectory $file))) {
            throw "Fichier terraform/$file introuvable : l'état Terraform n'est pas configuré sur ce poste. Lancez bootstrap-state.ps1, puis relancez ce script."
        }
    }

    $null = Initialize-Terraform
    $target = @{}
    foreach ($name in 'resource_group_name', 'cluster_name') {
        $target[$name] = Get-TerraformOutput $name
        # Without the output, Terraform prints a warning instead of a name.
        if ($target[$name] -notmatch '^[\w.()-]+$') {
            throw "Sortie $name absente de l'état Azure. Lancez d'abord deploy.ps1."
        }
    }
    $resourceGroup = $target['resource_group_name']
    $cluster = $target['cluster_name']
    Assert-ResourceGroupOwned $resourceGroup $Prefix
    if ($cluster -ne "aks-$Prefix") {
        throw "Refus : l'état Azure désigne le cluster « $cluster », pas « aks-$Prefix ». Vérifiez -Prefix."
    }

    $state = Get-ClusterPowerState -Prefix $Prefix -ResourceGroup $resourceGroup -Name $cluster
    if ($state -ne 'Running') {
        throw "Le cluster $cluster n'est pas démarré (état : $state). Lancez start.ps1, puis relancez ce script."
    }
    [pscustomobject]@{ ResourceGroup = $resourceGroup; Cluster = $cluster }
}

# True when nothing of the platform is deployed. Fails closed: a state that
# cannot be read counts as not empty.
function Test-PlatformStateEmpty {
    $configured = Test-Path (Join-Path $script:platformDirectory 'backend.hcl')
    if (-not $configured -and -not (Test-Path (Join-Path $script:platformDirectory '.terraform'))) {
        # Nothing configured at all: the platform was never deployed. With the
        # Azure root configured, it may have been, from another workstation.
        if (-not (Test-Path (Join-Path $script:terraformDirectory 'backend.hcl'))) { return $true }
        Write-Information "terraform/platform n'est pas configuré sur ce poste : son état ne peut pas être vérifié. Lancez bootstrap-state.ps1, puis relancez ce script." -InformationAction Continue
        return $false
    }

    try {
        if ($configured) { $null = Initialize-Terraform -Platform }
        $addresses = @(Invoke-Terraform -Platform -Arguments 'state', 'list')
    } catch {
        # Configured but never applied: there is no state blob yet.
        if ("$_" -match 'No state file was found') { return $true }
        Write-Information "Impossible de lire l'état de la plateforme, considéré comme non vide : $_" -InformationAction Continue
        return $false
    }
    # Data sources are only reads: there is nothing to destroy behind them.
    -not ($addresses | Where-Object { $_ -and $_ -notmatch '^data\.' })
}

function Get-MissingResourceProvider {
    $registered = @(Get-AzJson provider list | Where-Object { $_['registrationState'] -eq 'Registered' } |
            ForEach-Object { $_['namespace'] })
    $script:requiredProviders | Where-Object { $_ -notin $registered }
}

Export-ModuleMember -Function Invoke-Az, Invoke-Kubectl, Invoke-Terraform, Get-AzJson, Confirm-Subscription,
Assert-Tool, Get-TerraformOutput, Assert-ResourceGroupOwned, Get-PlanChange, Get-MissingResourceProvider,
Initialize-Terraform, Assert-PlanDestroyAllowed, Get-ClusterPowerState, Get-PlatformTarget, Test-PlatformStateEmpty
