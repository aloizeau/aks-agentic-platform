#Requires -Version 7.0

<#
.SYNOPSIS
Checks, without changing anything, that the workstation and the subscription can take the platform.

.DESCRIPTION
Exit code 1 when a blocking check fails, 0 otherwise (warnings included).

.EXAMPLE
./scripts/preflight.ps1 -SubscriptionId <id>
#>
[CmdletBinding(SupportsShouldProcess)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Every script takes -WhatIf; this one only reads.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Prefix', Justification = 'Used inside the script blocks of the checks.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Location', Justification = 'Used inside the script blocks of the checks.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'AiLocation', Justification = 'Used inside the script blocks of the checks.')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')]
    [string]$SubscriptionId,

    [ValidatePattern('^[a-z0-9]{3,10}$')]
    [string]$Prefix = 'agtevt',

    [ValidatePattern('^[a-z0-9]+$')]
    [string]$Location = 'francecentral',

    # Region of the Foundry account (ai_location in Terraform).
    [ValidatePattern('^[a-z0-9]+$')]
    [string]$AiLocation = 'swedencentral'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Common.psm1')

$results = [Collections.Generic.List[object]]::new()

function Add-Result([string]$Status, [string]$Check, [string]$Detail) {
    $results.Add([pscustomobject]@{ Statut = $Status; Contrôle = $Check; Détail = $Detail })
}

# A check that cannot run is a blocking failure, not the end of the script.
function Invoke-Check([string]$Check, [scriptblock]$Body) {
    try { & $Body }
    catch { Add-Result 'Échec' $Check (("$_" -split "`n")[0]) }
}

# The models Terraform will deploy: the model_deployments block of
# terraform.tfvars when it has one, else the default of variables.tf.
function Get-ModelDeployment {
    $sources = @(
        @{ File = 'terraform.tfvars'; Start = '(?m)^\s*model_deployments\s*=\s*\{' }
        @{ File = 'variables.tf'; Start = '(?s)variable\s+"model_deployments".*?\bdefault\s*=\s*\{' }
    )
    foreach ($source in $sources) {
        $text = Get-TerraformText $source.File
        if (-not $text) { continue }
        $start = [regex]::Match($text, $source.Start)
        if (-not $start.Success) { continue }

        $body = [regex]::Match($text.Substring($start.Index + $start.Length - 1),
            '^\{(?<body>(?>[^{}]+|\{(?<depth>)|\}(?<-depth>))*(?(depth)(?!)))\}').Groups['body'].Value
        foreach ($entry in [regex]::Matches($body, '(?<name>[\w-]+)"?\s*=\s*\{(?<values>[^{}]*)\}')) {
            $model = @{ name = $entry.Groups['name'].Value; model_format = 'OpenAI' }
            foreach ($value in [regex]::Matches($entry.Groups['values'].Value, '(\w+)\s*=\s*"?([^"\s,]+)"?')) {
                $model[$value.Groups[1].Value] = $value.Groups[2].Value
            }
            if ($model['enabled'] -ne 'false') { $model }
        }
        return
    }
}

# Nothing else can be checked without the Azure CLI.
Assert-Tool az
$account = Confirm-Subscription -SubscriptionId $SubscriptionId
Write-Information "Abonnement courant : $($account.Name)" -InformationAction Continue

foreach ($tool in 'az', 'terraform', 'kubectl', 'helm', 'kubelogin') {
    Invoke-Check $tool {
        Assert-Tool $tool
        if ($tool -ne 'terraform') {
            Add-Result 'OK' $tool 'présent'
            return
        }
        $json = (Invoke-Terraform -Arguments 'version', '-json') -join "`n" | ConvertFrom-Json
        $version = [version]($json.terraform_version -replace '-.*$')
        $status = if ($version -ge [version]'1.11') { 'OK' } else { 'Échec' }
        Add-Result $status $tool "version $version, 1.11 au minimum"
    }
}

Invoke-Check 'Fournisseurs de ressources' {
    $missing = @(Get-MissingResourceProvider)
    if ($missing) {
        Add-Result 'Avertissement' 'Fournisseurs de ressources' "non enregistrés, deploy.ps1 le fera : $($missing -join ', ')"
    } else {
        Add-Result 'OK' 'Fournisseurs de ressources' 'tous enregistrés'
    }
}

Invoke-Check 'Kubernetes 1.37' {
    $versions = Get-AzJson aks get-versions --location $Location
    if (@($versions['values'] | Where-Object { $_['version'] -eq '1.37' -and -not $_['isPreview'] })) {
        Add-Result 'OK' 'Kubernetes 1.37' "proposé dans $Location"
    } else {
        Add-Result 'Échec' 'Kubernetes 1.37' "absent de $Location"
    }
}

Invoke-Check 'Quota vCPU' {
    $usage = @(Get-AzJson vm list-usage --location $Location)
    $families = @(
        @{ Name = 'standardDASv5Family'; Needed = 12 }
        # The total of the region, which applies on top of the family quotas.
        @{ Name = 'cores'; Needed = 12 }
    )
    foreach ($family in $families) {
        $line = $usage | Where-Object { $_['name']['value'] -eq $family.Name } | Select-Object -First 1
        $free = if ($line) { [int]$line['limit'] - [int]$line['currentValue'] } else { 0 }
        $status = if ($free -ge $family.Needed) { 'OK' } else { 'Échec' }
        Add-Result $status "Quota $($family.Name)" "$free vCPU libres, $($family.Needed) nécessaires"
    }
}

# Blocking only when the GPU is on: the platform runs without it.
Invoke-Check 'GPU' {
    $gpu = Get-GpuSetting
    $pools = @()
    try { $pools = @(Get-GpuPool -ResourceGroup "rg-$Prefix" -Cluster "aks-$Prefix") }
    catch { Write-Verbose "Pas encore de cluster : $_" }
    # 12: the nodes of the cluster, as above.
    foreach ($check in Get-GpuCheck -Location $Location -InstanceType $gpu.InstanceType -Pools $pools -OtherVcpu 12) {
        $status = if ($check.Ok) { 'OK' } elseif ($gpu.Enabled) { 'Échec' } else { 'Avertissement' }
        $note = if ($check.Ok -or $gpu.Enabled) { '' } else { ' (seulement pour gpu-start.ps1)' }
        Add-Result $status $check.Check "$($check.Detail)$note"
    }
}

Invoke-Check 'Modèles Foundry' {
    $models = @(Get-ModelDeployment)
    if (-not $models) { throw 'model_deployments introuvable dans terraform.tfvars et variables.tf.' }
    $catalog = @(Get-AzJson cognitiveservices model list --location $AiLocation)
    $usage = @(Get-AzJson cognitiveservices usage list --location $AiLocation)

    # What the platform already deployed counts as available on a second run.
    $deployed = @()
    try { $deployed = @(Get-AzJson cognitiveservices account deployment list --resource-group "rg-$Prefix" --name "fdy-$Prefix") }
    catch { Write-Verbose "Pas encore de déploiement : $_" }

    foreach ($model in $models) {
        $label = "$($model['name']) : $($model['model_name']) $($model['model_version']) ($($model['sku_name']))"
        $found = $catalog | Where-Object {
            $_['model']['name'] -eq $model['model_name'] -and $_['model']['version'] -eq $model['model_version'] -and
            @($_['model']['skus'] | ForEach-Object { $_['name'] }) -contains $model['sku_name']
        }
        if (-not $found) {
            Add-Result 'Échec' $label "absent du catalogue de $AiLocation"
            continue
        }

        $quotaName = "$($model['model_format']).$($model['sku_name']).$($model['model_name'])"
        $line = $usage | Where-Object { $_['name']['value'] -eq $quotaName } | Select-Object -First 1
        if (-not $line) {
            Add-Result 'Avertissement' $label "quota $quotaName non publié : à vérifier dans le portail Foundry"
            continue
        }
        $free = [int]$line['limit'] - [int]$line['currentValue']
        foreach ($existing in $deployed) {
            if ($existing -and $existing['properties']['model']['name'] -eq $model['model_name'] -and
                $existing['sku']['name'] -eq $model['sku_name']) {
                $free += [int]$existing['sku']['capacity']
            }
        }
        $status = if ($free -ge [int]$model['capacity']) { 'OK' } else { 'Échec' }
        Add-Result $status $label "quota $free K TPM disponibles, $($model['capacity']) K demandés"
    }
}

# The probe runs from this machine. That is where the charts (ghcr.io, quay.io)
# are downloaded, but the cluster pulls the images itself: for those, the probe
# only detects a registry that is down or blocked on this network.
# registry-1.docker.io is the API host of docker.io.
foreach ($registry in 'quay.io', 'ghcr.io', 'registry.librechat.ai', 'cr.agentgateway.dev', 'registry-1.docker.io', 'mcr.microsoft.com', 'registry.k8s.io') {
    $status = 0
    try { $status = [int](Invoke-WebRequest -Uri "https://$registry/v2/" -TimeoutSec 5 -SkipHttpErrorCheck).StatusCode }
    catch { Write-Verbose "$registry : $_" }
    # 401: the registry answers and asks for a token.
    if ($status -in 200, 401) { Add-Result 'OK' "Registre $registry" 'joignable depuis ce poste' }
    else { Add-Result 'Avertissement' "Registre $registry" 'injoignable depuis ce poste : en panne ou bloqué sur ce réseau' }
}

# A Job of the first deployment downloads a pinned binary from github.com. The
# download runs in the cluster: same limit as for the images.
$status = 0
try { $status = [int](Invoke-WebRequest -Uri 'https://github.com/' -TimeoutSec 5 -SkipHttpErrorCheck).StatusCode }
catch { Write-Verbose "github.com : $_" }
if ($status -eq 200) { Add-Result 'OK' 'github.com' 'joignable depuis ce poste' }
else { Add-Result 'Avertissement' 'github.com' 'injoignable depuis ce poste : en panne ou bloqué sur ce réseau' }

# Only public_exposure creates Cloudflare records: without it, no token is needed.
Invoke-Check 'CLOUDFLARE_API_TOKEN' {
    if ($env:CLOUDFLARE_API_TOKEN) {
        Add-Result 'OK' 'CLOUDFLARE_API_TOKEN' 'définie'
    } elseif ((Get-TerraformText 'terraform.tfvars') -match '(?m)^\s*public_exposure\s*=(?!\s*null\b)') {
        Add-Result 'Échec' 'CLOUDFLARE_API_TOKEN' "variable d'environnement absente (Zone:Read et DNS:Edit)"
    } else {
        Add-Result 'Avertissement' 'CLOUDFLARE_API_TOKEN' 'absente : nécessaire seulement avec public_exposure'
    }
}

Add-Result 'Avertissement' 'Rôle Entra ID' "non vérifiable ici : l'identité qui déploie doit pouvoir accorder le consentement à l'échelle du tenant (par exemple Cloud Application Administrator)"

Write-Information ($results | Format-Table -Wrap | Out-String -Width 160) -InformationAction Continue
Write-Information 'Registres : testés depuis ce poste, qui télécharge les charts. Le cluster tire les images lui-même : le test ne détecte qu''un registre en panne ou bloqué sur ce réseau.' -InformationAction Continue
Write-Information 'De même, c''est le cluster qui télécharge un binaire depuis github.com au premier déploiement, avec kagent.' -InformationAction Continue
Write-Information 'Le quota GPT-6 ne se vérifie pas de façon fiable. Sans quota, remplacez les modèles par gpt-5.6 avec model_deployments (voir terraform/terraform.tfvars.example).' -InformationAction Continue

if ($results | Where-Object { $_.Statut -eq 'Échec' }) { exit 1 }
exit 0
