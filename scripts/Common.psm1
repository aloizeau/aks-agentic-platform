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
# Written by gpu-start.ps1 and gpu-stop.ps1 only. Terraform reads it after
# terraform.tfvars, so deploy-platform.ps1 keeps the GPU as they left it.
$script:gpuFlagFile = Join-Path $script:platformDirectory 'gpu.auto.tfvars'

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
        $exception = [InvalidOperationException]::new((Protect-Text "Échec (code $LASTEXITCODE) : $Tool $($words -join ' ')$detail"))
        # For Test-ApplyStarted: the message of a displayed command leaves it out.
        if ($Show) { $exception.Data['Output'] = Protect-Text ($output -join "`n") }
        throw $exception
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

# Invoke-Kubectl displays; this one returns.
function Get-KubectlOutput { Invoke-External -Tool kubectl -Arguments $args }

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

# The outputs of the platform root, by name. Terraform leaves out those that are
# null: a missing key means the component is not there.
function Get-PlatformOutput {
    $null = Initialize-Terraform -Platform
    $outputs = (Invoke-Terraform -Platform -Arguments 'output', '-json') -join "`n" | ConvertFrom-Json -AsHashtable
    $values = @{}
    if ($outputs) { foreach ($name in $outputs.Keys) { $values[$name] = $outputs[$name]['value'] } }
    $values
}

# A file under terraform/ without its comments, or nothing when it is absent.
function Get-TerraformText([string]$File) {
    $path = Join-Path $script:terraformDirectory $File
    if (-not (Test-Path $path)) { return }
    # Windows line endings would hide the end of a line from the next pattern.
    $text = (Get-Content -Raw $path) -replace '\r\n?', "`n"
    # Comments go first: a commented fallback is not an override.
    $text -replace '(?m)(#|//)[^"\r\n]*(?:"[^"\r\n]*"[^"\r\n]*)*$', ''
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

# The variables a saved plan was made with, defaults included.
function Get-PlanVariable {
    param([Parameter(Mandatory)][string]$PlanFile, [switch]$Platform)

    $plan = (Invoke-Terraform -Arguments 'show', '-json', $PlanFile -Platform:$Platform) -join "`n" |
        ConvertFrom-Json -AsHashtable
    $values = @{}
    if ($plan['variables']) { foreach ($name in $plan['variables'].Keys) { $values[$name] = $plan['variables'][$name]['value'] } }
    $values
}

# Whether a failed 'terraform apply -Show' had begun to change something: it
# prints one such line before each change.
function Test-ApplyStarted {
    param([Parameter(Mandatory)][Management.Automation.ErrorRecord]$Failure)

    "$($Failure.Exception.Data['Output'])" -match ': (Creating|Modifying|Destroying)\.\.\.'
}

# Says what a plan does, and refuses a destruction without -AllowDestroy. With
# -Only, the listed addresses may be destroyed, not replaced, and nothing else.
function Assert-PlanDestroyAllowed {
    param([object[]]$Changes, [switch]$AllowDestroy, [AllowEmptyCollection()][string[]]$Only)

    $destroyed = @($Changes | Where-Object { $_.Actions -contains 'delete' })
    $created = @($Changes | Where-Object { $_.Actions -contains 'create' -and $_.Actions -notcontains 'delete' })
    $updated = @($Changes | Where-Object { $_.Actions -contains 'update' })
    Write-Information "Plan : $($created.Count) à créer, $($updated.Count) à modifier, $($destroyed.Count) à détruire ou remplacer." -InformationAction Continue

    if ($PSBoundParameters.ContainsKey('Only')) {
        $refused = @($destroyed | Where-Object { $_.Address -notin $Only -or $_.Actions -contains 'create' })
        if ($refused) {
            $list = ($refused | ForEach-Object Address) -join "`n  "
            throw "Refus : ce script ne détruit ni ne remplace ces ressources, que le plan touche :`n  $list`nCe changement ne vient pas du GPU : relisez-le et appliquez-le avec deploy-platform.ps1, puis relancez ce script."
        }
        return
    }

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

# What this workstation asks Terraform for: gpu.auto.tfvars wins over
# terraform.tfvars, which wins over the default.
function Get-GpuSetting {
    $setting = @{ Enabled = 'false'; InstanceType = $null }
    foreach ($file in 'platform/terraform.tfvars', 'platform/gpu.auto.tfvars') {
        $text = Get-TerraformText $file
        if ($text -match '(?m)^\s*gpu_enabled\s*=\s*(true|false)\b') { $setting.Enabled = $Matches[1] }
        if ($text -match '(?m)^\s*gpu_instance_type\s*=\s*"([^"]+)"') { $setting.InstanceType = $Matches[1] }
    }
    if (-not $setting.InstanceType) {
        $setting.InstanceType = [regex]::Match("$(Get-TerraformText 'platform/variables.tf')",
            '(?s)variable\s+"gpu_instance_type".*?\bdefault\s*=\s*"([^"]+)"').Groups[1].Value
    }
    [pscustomobject]@{ Enabled = $setting.Enabled -eq 'true'; InstanceType = $setting.InstanceType }
}

# Writes gpu.auto.tfvars and returns what it held, null when it did not exist:
# what Restore-GpuFlag takes.
function Set-GpuFlag {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'The plan shown under -WhatIf needs the file; the caller restores it.')]
    param([Parameter(Mandatory)][bool]$Enabled)

    $previous = if (Test-Path $script:gpuFlagFile) { [IO.File]::ReadAllText($script:gpuFlagFile) }
    [IO.File]::WriteAllText($script:gpuFlagFile, "gpu_enabled = $($Enabled.ToString().ToLowerInvariant())`n")
    $previous
}

function Restore-GpuFlag {
    param([AllowNull()][object]$Content)

    if ($null -eq $Content) { Remove-Item -Path $script:gpuFlagFile -ErrorAction Ignore -WhatIf:$false -Confirm:$false }
    else { [IO.File]::WriteAllText($script:gpuFlagFile, $Content) }
}

# The node pools KAITO created: they carry the label of their Workspace. As long
# as there is one, its VM is billed, whatever became of the Workspace.
function Get-GpuPool {
    param([Parameter(Mandatory)][string]$ResourceGroup, [Parameter(Mandatory)][string]$Cluster)

    Get-AzJson aks nodepool list --resource-group $ResourceGroup --cluster-name $Cluster |
        Where-Object { $_['nodeLabels'] -and $_['nodeLabels'].Keys -contains 'kaito.sh/workspace' }
}

# Whether the subscription can create the GPU node: the size is offered to it in
# the region, and both quotas have room, for the VM family and for the region.
# None of this guarantees that Azure has a free machine. $Pools: the GPU pools
# already there, whose VM is what uses the quota.
function Get-GpuCheck {
    param(
        [Parameter(Mandatory)][string]$Location,
        [Parameter(Mandatory)][string]$InstanceType,
        [object[]]$Pools,
        # vCPU the caller needs in the region besides the GPU node.
        [int]$OtherVcpu = 0
    )

    # --size is a partial match, and --all adds the sizes the subscription cannot use.
    $sku = Get-AzJson vm list-skus --location $Location --resource-type virtualMachines --size $InstanceType --all |
        Where-Object { $_['name'] -eq $InstanceType } | Select-Object -First 1
    $refusal = if (-not $sku) { 'non proposée' }
    else {
        $zones = @($sku['locationInfo'] | ForEach-Object { if ($_) { $_['zones'] } } | Where-Object { $_ })
        foreach ($restriction in $sku['restrictions']) {
            # Refused in some zones only: the pool can use another one.
            $refusedZones = @(if ($restriction['restrictionInfo']) { $restriction['restrictionInfo']['zones'] })
            if ($restriction['type'] -eq 'Zone' -and ($zones | Where-Object { $_ -notin $refusedZones })) { continue }
            "refusée à cet abonnement ($($restriction['reasonCode']))"
            break
        }
    }
    [pscustomobject]@{
        Check  = "Taille GPU $InstanceType"
        Ok     = -not $refusal
        Detail = "$(if ($refusal) { $refusal } else { 'proposée' }) dans $Location"
    }

    $family = 'standardNVADSA10v5Family'
    $needed = 36
    if ($sku) {
        if ($sku['family']) { $family = $sku['family'] }
        $vcpu = $sku['capabilities'] | Where-Object { $_ -and $_['name'] -eq 'vCPUs' } | Select-Object -First 1
        if ($vcpu) { $needed = [int]$vcpu['value'] }
    }
    $usage = if (-not $Pools) { @(Get-AzJson vm list-usage --location $Location) }
    $quotas = @(
        @{ Label = "Quota $family"; Name = $family; Needed = $needed }
        @{ Label = 'Quota régional avec le GPU'; Name = 'cores'; Needed = $needed + $OtherVcpu }
    )
    foreach ($quota in $quotas) {
        if ($Pools) {
            [pscustomobject]@{ Check = $quota.Label; Ok = $true; Detail = 'le nœud GPU existe déjà' }
            continue
        }
        $line = $usage | Where-Object { $_['name']['value'] -eq $quota.Name } | Select-Object -First 1
        $free = if ($line) { [int]$line['limit'] - [int]$line['currentValue'] } else { 0 }
        [pscustomobject]@{ Check = $quota.Label; Ok = $free -ge $quota.Needed; Detail = "$free vCPU libres, $($quota.Needed) nécessaires" }
    }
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
Initialize-Terraform, Assert-PlanDestroyAllowed, Get-ClusterPowerState, Get-PlatformTarget, Test-PlatformStateEmpty,
Protect-Text, Get-KubectlOutput, Get-PlatformOutput, Get-TerraformText, Get-PlanVariable, Test-ApplyStarted,
Get-GpuSetting, Set-GpuFlag, Restore-GpuFlag, Get-GpuPool, Get-GpuCheck
