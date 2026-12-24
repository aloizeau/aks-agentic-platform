#Requires -Version 7.0

<#
.SYNOPSIS
Creates, once, the storage account of the Terraform state and writes the backend files.

.DESCRIPTION
The account accepts Microsoft Entra ID only (shared keys disabled), keeps versions
and deleted data for 7 days, and lives in rg-<Prefix>-tfstate, which destroy.ps1
never touches. Run by a person with Owner on the subscription. Safe to run again.
Writes terraform/backend.hcl, then, for the platform root which has its own
state in the same account, terraform/platform/backend.hcl and state.auto.tfvars.

.EXAMPLE
./scripts/bootstrap-state.ps1 -SubscriptionId <id> -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [ValidatePattern('^[a-z0-9]{3,10}$')]
    [string]$Prefix = 'agtevt',

    [ValidatePattern('^[a-z0-9]+$')]
    [string]$Location = 'francecentral'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Common.psm1')

Assert-Tool az
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue

$resourceGroup = "rg-$Prefix-tfstate"
Assert-ResourceGroupOwned $resourceGroup $Prefix

# Storage account names are global: a suffix derived from the subscription lets a
# second run find the same account.
$hash = [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($account.Id.ToLowerInvariant()))
$storageAccount = "st${Prefix}tf" + [Convert]::ToHexString($hash).Substring(0, 8).ToLowerInvariant()

if (-not $PSCmdlet.ShouldProcess("abonnement $($account.Name)", "Créer $resourceGroup, le compte de stockage $storageAccount et écrire les fichiers backend.hcl et state.auto.tfvars")) {
    return
}

Invoke-Az group create --name $resourceGroup --location $Location --tags event=paris-2027-02 --output none

$exists = $true
try { $null = Invoke-Az storage account show --name $storageAccount --resource-group $resourceGroup --output json }
catch { $exists = $false }
if (-not $exists) {
    Invoke-Az storage account create --name $storageAccount --resource-group $resourceGroup --location $Location `
        --sku Standard_ZRS --kind StorageV2 --min-tls-version TLS1_2 `
        --allow-blob-public-access false --allow-shared-key-access false --output none
}
$storageId = (Get-AzJson storage account show --name $storageAccount --resource-group $resourceGroup)['id']

# A deleted container or state blob comes back within 7 days.
Invoke-Az storage account blob-service-properties update --account-name $storageAccount --resource-group $resourceGroup `
    --enable-versioning true --enable-delete-retention true --delete-retention-days 7 `
    --enable-container-delete-retention true --container-delete-retention-days 7 --output none

# Shared keys are disabled: the caller needs a data-plane role.
$me = Get-AzJson ad signed-in-user show --query id
try {
    Invoke-Az role assignment create --assignee-object-id $me --assignee-principal-type User `
        --role 'Storage Blob Data Contributor' --scope $storageId --output none
} catch {
    if ("$_" -notmatch 'RoleAssignmentExists|already exists') { throw }
}

# The role takes a moment to reach the data plane.
for ($attempt = 1; ; $attempt++) {
    try {
        Invoke-Az storage container create --name tfstate --account-name $storageAccount --auth-mode login --output none
        break
    } catch {
        if ($attempt -ge 12) { throw }
        Write-Information "Attente de la propagation du rôle ($attempt/12)..." -InformationAction Continue
        Start-Sleep -Seconds 15
    }
}

$terraform = Join-Path $PSScriptRoot '..' 'terraform'
$platform = Join-Path $terraform 'platform'
$null = New-Item -ItemType Directory -Path $platform -Force

# One storage account, one state key per root.
foreach ($root in @(
        @{ Directory = $terraform; Key = 'agentic-platform.tfstate' }
        @{ Directory = $platform; Key = 'agentic-platform-cluster.tfstate' })) {
    Set-Content -Path (Join-Path $root.Directory 'backend.hcl') -Value @(
        "resource_group_name  = `"$resourceGroup`""
        "storage_account_name = `"$storageAccount`""
        'container_name       = "tfstate"'
        "key                  = `"$($root.Key)`""
        'use_azuread_auth     = true'
    )
}
# The platform root reads the phase 1 outputs from this state.
Set-Content -Path (Join-Path $platform 'state.auto.tfvars') -Value @(
    "state_resource_group  = `"$resourceGroup`""
    "state_storage_account = `"$storageAccount`""
    'state_container       = "tfstate"'
)
Write-Information 'terraform/backend.hcl, terraform/platform/backend.hcl et terraform/platform/state.auto.tfvars écrits (ignorés par git).' -InformationAction Continue
