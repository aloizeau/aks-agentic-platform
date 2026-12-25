BeforeAll {
    $script:subscription = '11111111-1111-1111-1111-111111111111'
    $script:tenant = '22222222-2222-2222-2222-222222222222'

    # The scripts run from a copy, next to a fake terraform directory: no test
    # can write into the repository.
    $root = Join-Path $TestDrive 'repo'
    $script:scripts = Join-Path $root 'scripts'
    $script:terraformDir = Join-Path $root 'terraform'
    New-Item -ItemType Directory -Path $scripts, $terraformDir | Out-Null
    Copy-Item -Path (Join-Path $PSScriptRoot '..' '*.ps*1') -Destination $scripts
    Copy-Item -Path (Join-Path $PSScriptRoot '..' '..' 'terraform' 'variables.tf') -Destination $terraformDir

    # Stubs so Pester can mock tools that are not installed, and so that a
    # missing mock can never reach a real cluster or subscription.
    foreach ($tool in 'az', 'terraform', 'kubectl', 'helm', 'kubelogin') {
        Set-Item -Path "function:global:$tool" -Value { throw 'Unmocked external tool.' }
    }

    Import-Module (Join-Path $scripts 'Common.psm1') -Force

    # Mocked functions do not set LASTEXITCODE the way native tools do.
    function Write-ExitCode([int]$Code) {
        Set-Variable -Name LASTEXITCODE -Scope Global -Value $Code -WhatIf:$false -Confirm:$false
    }

    function ConvertTo-Plan([object[]]$Changes) {
        @{ resource_changes = @($Changes) } | ConvertTo-Json -Depth 8 -Compress
    }

    function ConvertTo-Change([string]$Type, [string[]]$Actions, [hashtable]$Before, [hashtable]$After) {
        @{ address = "$Type.this"; type = $Type; change = @{ actions = $Actions; before = $Before; after = $After } }
    }
}

AfterAll {
    Remove-Module Common -ErrorAction Ignore
    foreach ($tool in 'az', 'terraform', 'kubectl', 'helm', 'kubelogin') {
        Remove-Item -Path "function:global:$tool" -ErrorAction Ignore
    }
}

Describe 'Scripts' {
    BeforeEach {
        # Mocks run outside the scope of the test: they share this object.
        $script:fake = @{}
        $fake.calls = [Collections.Generic.List[string]]::new()
        $fake.messages = [Collections.Generic.List[string]]::new()
        $fake.failOn = 'nothing'
        $fake.failText = 'boom'
        $fake.account = @{ id = $subscription; tenantId = $tenant; name = 'Abonnement de test' } | ConvertTo-Json
        $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azurerm_resource_group' @('create') $null @{ name = 'rg-agtevt' })
        $fake.rgOutput = 'rg-agtevt'
        $fake.clusterOutput = 'aks-agtevt'
        $fake.pools = '[{"name":"system","nodeLabels":null}]'
        $fake.aksPower = 'Running'
        $fake.pgState = 'Ready'
        $fake.registered = @(
            'Microsoft.Compute', 'Microsoft.ContainerService', 'Microsoft.CognitiveServices', 'Microsoft.DBforPostgreSQL',
            'Microsoft.KeyVault', 'Microsoft.Network', 'Microsoft.OperationalInsights', 'Microsoft.Insights',
            'Microsoft.ContainerRegistry', 'Microsoft.ManagedIdentity', 'Microsoft.Storage', 'Microsoft.Consumption')
        $fake.aksVersions = '{"values":[{"version":"1.36"},{"version":"1.37","isPreview":null}]}'
        $fake.gpuLimit = 36
        $fake.dasLimit = 20
        $fake.modelQuota = 100
        $fake.stateList = @()
        $fake.scope = 'api://fake-gateway/access_as_user'
        $fake.published = @('gpt-high-foundry', 'gpt-light-foundry')
        $fake.token = 'FAKE-TOKEN-do-not-print-4f9c'
        $fake.anonymousStatus = 401
        $fake.requests = [Collections.Generic.List[object]]::new()
        $fake.requestError = $null
        $fake.kubeconfig = $null
        $fake.forwardOutput = 'Forwarding from 127.0.0.1:1234 -> 80'
        $fake.registryStatus = 401
        $fake.githubStatus = 200
        $fake.agents = @()
        # The MCP answers of the gateway, as JSON or as an SSE stream.
        $fake.mcpRequests = [Collections.Generic.List[object]]::new()
        $fake.mcpShape = 'sse'
        $fake.mcpTools = @('list_agents', 'invoke_agent')
        # invoke_agent as kagent answers it: the reply in content, the task in structuredContent.
        $fake.mcpCall = @{
            content           = @(@{ type = 'text'; text = 'OUI' })
            structuredContent = @{ session_id = 's-1'; task_id = 't-1'; context_id = 's-1'; state = 'TASK_STATE_COMPLETED'; text = 'OUI' }
        }
        $fake.mcpError = $null

        Mock -ModuleName Common az {
            $line = "az $args"
            $fake.calls.Add($line)
            if ($line -match $fake.failOn) { Write-ExitCode 1; return $fake.failText }
            switch -Regex ($line) {
                '^az account show' { return $fake.account }
                '^az provider list' {
                    return (@($fake.registered | ForEach-Object { @{ namespace = $_; registrationState = 'Registered' } }) | ConvertTo-Json -AsArray)
                }
                '^az aks get-versions' { return $fake.aksVersions }
                '^az aks nodepool list' { return $fake.pools }
                '^az aks show .*--query powerState.code' { return $fake.aksPower }
                '^az account get-access-token' { return $fake.token }
                '^az aks get-credentials .*--file (\S+)' { $fake.kubeconfig = $Matches[1] }
                '^az postgres flexible-server show' { return (@{ state = $fake.pgState } | ConvertTo-Json) }
                '^az vm list-usage' {
                    return (@(
                            @{ name = @{ value = 'standardDASv5Family' }; currentValue = 0; limit = $fake.dasLimit }
                            @{ name = @{ value = 'standardNVADSA10v5Family' }; currentValue = 0; limit = $fake.gpuLimit }
                        ) | ConvertTo-Json -Depth 4)
                }
                '^az cognitiveservices model list' {
                    return (@(
                            foreach ($model in @(
                                    @('gpt-6-sol', '2026-09-22', 'GlobalStandard'),
                                    @('gpt-6.1-terra', '2026-10-26', 'DataZoneStandard'),
                                    @('gpt-6-luna', '2026-09-22', 'DataZoneStandard'))) {
                                @{ model = @{ format = 'OpenAI'; name = $model[0]; version = $model[1]; skus = @(@{ name = $model[2] }) } }
                            }) | ConvertTo-Json -Depth 6)
                }
                '^az cognitiveservices usage list' {
                    return (@(
                            foreach ($name in 'OpenAI.GlobalStandard.gpt-6-sol', 'OpenAI.DataZoneStandard.gpt-6.1-terra', 'OpenAI.DataZoneStandard.gpt-6-luna') {
                                @{ name = @{ value = $name }; currentValue = 0; limit = $fake.modelQuota }
                            }) | ConvertTo-Json -Depth 4)
                }
                '^az cognitiveservices account deployment list' { return '[]' }
                '^az ad signed-in-user show' { return '"33333333-3333-3333-3333-333333333333"' }
                '^az storage account show' { return '{"id":"/fake/storage"}' }
            }
        }
        Mock -ModuleName Common terraform {
            $line = "terraform $args"
            $fake.calls.Add($line)
            if ($line -match $fake.failOn) { Write-ExitCode 1; return $fake.failText }
            if ($line -match '-out=(\S+)') {
                $planName = $Matches[1]
                $null = $line -match '-chdir=(\S+)'
                Set-Content -Path (Join-Path $Matches[1] $planName) -Value 'plan'
            }
            switch -Regex ($line) {
                ' version -json' { return '{"terraform_version":"1.14.3"}' }
                ' show -json' { return $fake.plan }
                ' output -raw resource_group_name' { return $fake.rgOutput }
                ' output -raw gateway_scope' { return $fake.scope }
                ' output -raw cluster_name' { return $fake.clusterOutput }
                ' output -json' { return (@{ published_models = @{ value = @($fake.published) }; agents = @{ value = @($fake.agents) } } | ConvertTo-Json -Depth 4) }
                ' state list' { return $fake.stateList }
            }
        }
        Mock -ModuleName Common kubectl { $fake.calls.Add("kubectl $args") }
        Mock -ModuleName Common Write-Information { $fake.messages.Add("$MessageData") }
        Mock Write-Information { $fake.messages.Add("$MessageData") }
        Mock Start-Sleep { }
        # Nothing in the tests reaches the network or starts a process.
        Mock Invoke-WebRequest {
            $uri = "$Uri"
            if ($uri -eq 'https://github.com/') {
                if (-not $fake.githubStatus) { throw 'No route to host.' }
                return [pscustomobject]@{ StatusCode = $fake.githubStatus; Content = '' }
            }
            if ($uri -notmatch '^http://127\.0\.0\.1:') {
                if (-not $fake.registryStatus) { throw 'No route to host.' }
                return [pscustomobject]@{ StatusCode = $fake.registryStatus; Content = '' }
            }
            $authorization = if ($Headers) { $Headers['Authorization'] }
            if ($uri -like '*/mcp') {
                $rpc = $(if ($Body -is [byte[]]) { [Text.Encoding]::UTF8.GetString($Body) } else { $Body }) | ConvertFrom-Json -AsHashtable
                $fake.mcpRequests.Add([pscustomobject]@{ Method = $rpc['method']; Params = $rpc['params']; Authorization = $authorization
                        ContentType = "$ContentType"; Bytes = $Body -is [byte[]]; Silence = $PesterBoundParameters['OperationTimeoutSeconds']
                        Accept = $Headers['Accept']; NoProxy = [bool]$NoProxy; Timeout = $PesterBoundParameters['TimeoutSec'] ?? $PesterBoundParameters['ConnectionTimeoutSeconds']; Verb = "$Method" })
                if ($fake.requestError) { throw $fake.requestError }
                if (-not $authorization) { return [pscustomobject]@{ StatusCode = $fake.anonymousStatus; Content = 'authentication failure' } }
                $answer = @{ jsonrpc = '2.0'; id = $rpc['id'] }
                if ($fake.mcpError -and $rpc['method'] -eq 'tools/call') { $answer.error = $fake.mcpError }
                else {
                    $answer.result = switch ($rpc['method']) {
                        'initialize' { @{ protocolVersion = '2025-06-18' } }
                        'tools/list' { @{ tools = @($fake.mcpTools | ForEach-Object { @{ name = $_ } }) } }
                        'tools/call' { $fake.mcpCall }
                    }
                }
                $json = $answer | ConvertTo-Json -Depth 8 -Compress
                # A stream may hold a keep-alive comment and a notification before the answer.
                if ($fake.mcpShape -eq 'sse') {
                    $json = ": ping`n`nevent: message`ndata: {`"jsonrpc`":`"2.0`",`"method`":`"notifications/message`"}`n`nevent: message`ndata: $json`n`n"
                }
                return [pscustomobject]@{ StatusCode = 200; Content = $json }
            }
            $text = if ($Body -is [byte[]]) { [Text.Encoding]::UTF8.GetString($Body) } else { $Body }
            $model = if ($text) { ($text | ConvertFrom-Json).model }
            $fake.requests.Add([pscustomobject]@{ Uri = $uri; Authorization = $authorization; Model = $model; NoProxy = [bool]$NoProxy
                    ContentType = "$ContentType"; Bytes = $Body -is [byte[]]; Text = $text
                    Silenced = @('Verbose', 'Debug' | Where-Object { $PesterBoundParameters.ContainsKey($_) -and -not $PesterBoundParameters[$_] }).Count -eq 2
                })
            if ($fake.requestError) {
                # Like the real cmdlet, the record keeps the request and its headers.
                $sent = [Net.Http.HttpRequestMessage]::new('Get', $uri)
                if ($authorization) { $sent.Headers.Add('Authorization', $authorization) }
                throw [Management.Automation.ErrorRecord]::new(
                    [Net.Http.HttpRequestException]::new($fake.requestError), 'FakeRequest', 'ConnectionError', $sent)
            }
            $status = 200
            $content = @{ data = @($fake.published | ForEach-Object { @{ id = $_ } }) }
            if (-not $authorization) { $status = $fake.anonymousStatus }
            elseif ($model -and $model -notin $fake.published) {
                $status = 404
                $content = @{ error = @{ code = 'model_not_found' } }
            }
            [pscustomobject]@{ StatusCode = $status; Content = ($content | ConvertTo-Json -Depth 4) }
        }
        Mock Start-Process {
            $fake.calls.Add("start $FilePath $ArgumentList")
            $fake.forwardKubeconfig = $env:KUBECONFIG
            Set-Content -Path $RedirectStandardOutput -Value $fake.forwardOutput
            [pscustomobject]@{ Id = 4242; HasExited = -not $fake.forwardOutput }
        }
        Mock Stop-Process { $fake.calls.Add("stop-process $Id") }
        Mock Wait-Process { }
        Mock Read-Host { $fake.typed }
        $fake.typed = 'rg-agtevt'
    }

    Context 'Common.psm1' {
        It 'returns the name, id and tenant of the current subscription' {
            $account = Confirm-Subscription -SubscriptionId $subscription
            $account.Name | Should -Be 'Abonnement de test'
            $account.Id | Should -Be $subscription
            $account.TenantId | Should -Be $tenant
        }

        It 'refuses a resource group outside the prefix' {
            { Assert-ResourceGroupOwned 'rg-siteweb' 'agtevt' } | Should -Throw '*rg-siteweb*'
            { Assert-ResourceGroupOwned 'rg-agtevt-nodes' 'agtevt' } | Should -Not -Throw
        }

        It 'names the missing tools' {
            { Assert-Tool 'az', 'outil-absent' } | Should -Throw '*outil-absent*'
        }

        It 'keeps subscription and tenant ids out of error messages' {
            $null = Confirm-Subscription -SubscriptionId $subscription
            $fake.failOn = 'group list'
            $fake.failText = "denied for $subscription in $tenant"
            $message = try { Invoke-Az group list } catch { "$_" }
            $message | Should -Match 'denied for'
            $message | Should -Not -Match $subscription
            $message | Should -Not -Match $tenant
        }

        It 'names the <count> destroyed resource(s) when it refuses a plan' -ForEach @(
            @{ count = 1; addresses = @('helm_release.gateway') }
            @{ count = 2; addresses = @('helm_release.gateway', 'kubernetes_namespace_v1.kagent[0]') }
        ) {
            $changes = @(foreach ($address in $addresses) { [pscustomobject]@{ Address = $address; Actions = @('delete') } })
            $message = try { Assert-PlanDestroyAllowed -Changes $changes } catch { "$_" }
            foreach ($address in $addresses) { $message | Should -BeLike "*$([WildcardPattern]::Escape($address))*" }
        }

        It 'reads a Terraform output from the terraform directory' {
            Get-TerraformOutput 'resource_group_name' | Should -Be 'rg-agtevt'
            $fake.calls[-1] | Should -BeLike "terraform -chdir=*terraform output -raw resource_group_name"
        }
    }

    Context 'Pinned subscription' {
        It 'keeps every later az call on the confirmed subscription' {
            $null = Confirm-Subscription -SubscriptionId $subscription
            Invoke-Az group list
            $null = Get-AzJson aks show --name x
            $null = Get-AzJson ad signed-in-user show
            $null = Confirm-Subscription -SubscriptionId $subscription

            $fake.calls -match 'group list' | Should -Be "az group list --subscription $subscription"
            $fake.calls -match 'aks show' | Should -BeLike "* --subscription $subscription --output json"
            # Directory commands have no such option, and the check itself must see the current one.
            $fake.calls -match '^az (ad|account) ' | Where-Object { $_ -match '--subscription' } | Should -BeNullOrEmpty
        }

        It 'pins every <script> call that reaches the subscription' -ForEach @(
            @{ script = 'deploy.ps1' }, @{ script = 'stop.ps1' }, @{ script = 'start.ps1' }
            @{ script = 'preflight.ps1' }, @{ script = 'bootstrap-state.ps1' }
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }, @{ script = 'Test-Platform.ps1' }
        ) {
            $fake.registered = @()
            $fake.aksPower = if ($script -eq 'start.ps1') { 'Stopped' } else { 'Running' }
            $parameters = @{ SubscriptionId = $subscription; Confirm = $false }
            if ($script -in 'preflight.ps1', 'Test-Platform.ps1') { $parameters.Remove('Confirm') }
            if ($script -eq 'destroy-platform.ps1') { $fake.typed = 'aks-agtevt' }
            if ($script -like '*-platform.ps1') {
                $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'helm_release' @('update') @{ name = 'gateway' } @{ name = 'gateway' })
                New-Item -ItemType Directory -Path (Join-Path $terraformDir 'platform') -Force | Out-Null
                foreach ($file in 'backend.hcl', 'platform/backend.hcl') { Set-Content -Path (Join-Path $terraformDir $file) -Value 'key = "x"' }
            }
            & (Join-Path $scripts $script) @parameters
            Remove-Item -Path (Join-Path $terraformDir 'backend.hcl') -ErrorAction Ignore
            Remove-Item -Path (Join-Path $terraformDir 'platform') -Recurse -Force -ErrorAction Ignore

            $calls = @($fake.calls -match '^az ' -notmatch '^az (account|ad) ')
            $calls | Should -Not -BeNullOrEmpty
            $calls -notmatch "--subscription $subscription" | Should -BeNullOrEmpty
        }
    }

    Context 'Every script' {
        It '<name> requires PowerShell 7' -ForEach @(
            foreach ($file in 'Common.psm1', 'bootstrap-state.ps1', 'preflight.ps1', 'deploy.ps1', 'destroy.ps1', 'stop.ps1', 'start.ps1',
                'deploy-platform.ps1', 'destroy-platform.ps1', 'Test-Platform.ps1') {
                @{ name = $file }
            }
        ) {
            Get-Content -Path (Join-Path $scripts $name) | Should -Contain '#Requires -Version 7.0'
        }
    }

    Context 'deploy.ps1' {
        BeforeAll { $script:deploy = Join-Path $scripts 'deploy.ps1' }

        It 'throws before any terraform call on another subscription' {
            { & $deploy -SubscriptionId '99999999-9999-9999-9999-999999999999' -Confirm:$false } | Should -Throw '*Abonnement de test*'
            $fake.calls -match '^terraform' | Should -BeNullOrEmpty
        }

        It 'stops after the plan under -WhatIf' {
            $fake.registered = @()
            & $deploy -SubscriptionId $subscription -WhatIf
            $fake.calls -match ' plan ' | Should -HaveCount 1
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
            $fake.calls -match 'provider register' | Should -BeNullOrEmpty
        }

        It 'plans phase 1 in the confirmed subscription, registers providers, then applies the saved plan' {
            $fake.registered = @($fake.registered | Where-Object { $_ -ne 'Microsoft.KeyVault' })
            & $deploy -SubscriptionId $subscription -Confirm:$false

            $fake.calls -match ' init ' | Should -BeLike '*-backend-config=backend.hcl*'
            $plan = $fake.calls -match ' plan '
            $plan | Should -BeLike "*-var subscription_id=$subscription*"
            $register = $fake.calls.IndexOf("az provider register --namespace Microsoft.KeyVault --wait --subscription $subscription")
            $apply = $fake.calls.FindIndex({ param($c) $c -like 'terraform * apply *deploy.tfplan' })
            $register | Should -BeGreaterThan -1
            $apply | Should -BeGreaterThan $register
            $fake.messages -join "`n" | Should -Match 'Abonnement de test'
        }

        It 'gives Terraform the subscription id as az writes it, whatever the case typed' {
            $id = 'abcdefab-1111-1111-1111-abcdefabcdef'
            $fake.account = @{ id = $id; tenantId = $tenant; name = 'Abonnement de test' } | ConvertTo-Json
            & $deploy -SubscriptionId $id.ToUpperInvariant() -Confirm:$false
            $fake.calls -match ' plan ' | Should -MatchExactly "-var subscription_id=$id "
        }

        It 'refuses a plan with a destruction without -AllowDestroy' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azurerm_key_vault' @('delete', 'create') @{ resource_group_name = 'rg-agtevt' } @{ resource_group_name = 'rg-agtevt' })
            { & $deploy -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*-AllowDestroy*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }

        It 'applies a destruction with -AllowDestroy' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azurerm_key_vault' @('delete') @{ resource_group_name = 'rg-agtevt' } $null)
            & $deploy -SubscriptionId $subscription -AllowDestroy -Confirm:$false
            $fake.calls -match ' apply ' | Should -HaveCount 1
        }

        It 'refuses a plan touching a resource group outside the prefix' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azurerm_resource_group' @('update') @{ name = 'rg-siteweb' } @{ name = 'rg-siteweb' })
            { & $deploy -SubscriptionId $subscription -AllowDestroy -Confirm:$false } | Should -Throw '*rg-siteweb*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }

        It 'refuses to delete a resource whose <key> points outside the prefix' -ForEach @(
            @{ key = 'id' }, @{ key = 'parent_id' }, @{ key = 'scope' }
        ) {
            $before = @{ $key = '/subscriptions/x/resourcegroups/rg-siteweb/providers/Microsoft.Web/sites/www' }
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azapi_resource' @('delete') $before $null)
            { & $deploy -SubscriptionId $subscription -AllowDestroy -Confirm:$false } | Should -Throw '*rg-siteweb*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }

        It 'accepts ids in both platform groups and outside any group' {
            $fake.plan = ConvertTo-Plan @(
                ConvertTo-Change 'azapi_resource' @('update') @{ id = '/subscriptions/x/resourceGroups/rg-agtevt/providers/a/b/c' } @{ parent_id = '/subscriptions/x/resourceGroups/rg-agtevt-nodes' }
                ConvertTo-Change 'azurerm_role_assignment' @('create') $null @{ scope = '/subscriptions/x' }
            )
            & $deploy -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match ' apply ' | Should -HaveCount 1
        }

        It 'says that running again is safe after a failed apply' {
            $fake.failOn = ' apply '
            { & $deploy -SubscriptionId $subscription -Confirm:$false } | Should -Throw
            $fake.messages -join "`n" | Should -Match 'relancer'
        }
    }

    Context 'destroy.ps1' {
        BeforeAll { $script:destroy = Join-Path $scripts 'destroy.ps1' }

        BeforeEach {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azurerm_resource_group' @('delete') @{ name = 'rg-agtevt' } $null)
            $fake.typed = 'rg-agtevt'
        }

        It 'applies the plan it checked, then deletes it' {
            & $destroy -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match ' plan ' | Should -BeLike "*-destroy*-out=destroy.tfplan*-var subscription_id=$subscription*"
            $fake.calls -match ' apply ' | Should -BeLike 'terraform -chdir=* apply -input=false destroy.tfplan'
            $fake.calls -match ' destroy ' | Should -BeNullOrEmpty
            Join-Path $terraformDir 'destroy.tfplan' | Should -Not -Exist
            $fake.calls -match 'group delete' | Should -BeNullOrEmpty
        }

        It 'gives Terraform the subscription id as az writes it, whatever the case typed' {
            $id = 'abcdefab-1111-1111-1111-abcdefabcdef'
            $fake.account = @{ id = $id; tenantId = $tenant; name = 'Abonnement de test' } | ConvertTo-Json
            & $destroy -SubscriptionId $id.ToUpperInvariant() -Confirm:$false
            $fake.calls -match ' plan ' | Should -MatchExactly "-var subscription_id=$id$"
        }

        It 'stops when the typed name differs' {
            $fake.typed = 'rg-agtev'
            { & $destroy -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*rien n''a été détruit*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }

        It 'destroys nothing under -WhatIf' {
            & $destroy -SubscriptionId $subscription -WhatIf
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
            Should -Invoke Read-Host -Times 0
        }

        It 'refuses a state whose resource group is outside the prefix' {
            $fake.rgOutput = 'rg-siteweb'
            { & $destroy -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*rg-siteweb*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }

        It 'assumes rg-<prefix> when the state has no output left' {
            $fake.rgOutput = 'Warning: No outputs found'
            & $destroy -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match ' apply ' | Should -HaveCount 1
        }

        It 'throws before any terraform call on another subscription' {
            { & $destroy -SubscriptionId '99999999-9999-9999-9999-999999999999' -Confirm:$false } | Should -Throw
            $fake.calls -match '^terraform' | Should -BeNullOrEmpty
        }
    }

    Context 'platform state' {
        BeforeEach {
            $script:platformDir = Join-Path $terraformDir 'platform'
            New-Item -ItemType Directory -Path $platformDir -Force | Out-Null
        }

        AfterEach { Remove-Item -Path $platformDir -Recurse -Force -ErrorAction Ignore }

        It 'is empty, without calling terraform, when nothing was ever configured' {
            Test-PlatformStateEmpty | Should -BeTrue
            $fake.calls | Should -BeNullOrEmpty
        }

        It 'is not empty when only the Azure root is configured, and names bootstrap-state.ps1' {
            $rootBackend = Join-Path $terraformDir 'backend.hcl'
            Set-Content -Path $rootBackend -Value 'key = "x"'
            try {
                Test-PlatformStateEmpty | Should -BeFalse
                $fake.messages -join "`n" | Should -Match 'bootstrap-state\.ps1'
                $fake.calls | Should -BeNullOrEmpty
            } finally { Remove-Item -Path $rootBackend }
        }

        It 'initialises then lists when backend.hcl is there' {
            Set-Content -Path (Join-Path $platformDir 'backend.hcl') -Value 'key = "x"'
            Test-PlatformStateEmpty | Should -BeTrue
            $fake.calls[0] | Should -BeLike 'terraform -chdir=*platform init -input=false -backend-config=backend.hcl'
            $fake.calls[1] | Should -BeLike 'terraform -chdir=*platform state list'
        }

        It 'lists with the initialised backend when backend.hcl is gone' {
            New-Item -ItemType Directory -Path (Join-Path $platformDir '.terraform') | Out-Null
            $fake.stateList = @('helm_release.gateway')
            Test-PlatformStateEmpty | Should -BeFalse
            $fake.calls -match ' init ' | Should -BeNullOrEmpty
        }

        It 'ignores data sources' {
            Set-Content -Path (Join-Path $platformDir 'backend.hcl') -Value 'key = "x"'
            $fake.stateList = @('data.terraform_remote_state.azure', 'data.azurerm_kubernetes_cluster.this')
            Test-PlatformStateEmpty | Should -BeTrue
        }

        It 'is empty when no state was ever written' {
            Set-Content -Path (Join-Path $platformDir 'backend.hcl') -Value 'key = "x"'
            $fake.failOn = 'state list'
            $fake.failText = 'No state file was found!'
            Test-PlatformStateEmpty | Should -BeTrue
        }

        It 'is not empty, and says why, when <step> fails' -ForEach @(@{ step = 'init' }, @{ step = 'state list' }) {
            Set-Content -Path (Join-Path $platformDir 'backend.hcl') -Value 'key = "x"'
            $fake.failOn = " $step"
            Test-PlatformStateEmpty | Should -BeFalse
            $fake.messages -join "`n" | Should -Match 'boom'
        }

        It 'makes destroy.ps1 refuse, naming destroy-platform.ps1, without any destructive terraform call' {
            Set-Content -Path (Join-Path $platformDir 'backend.hcl') -Value 'key = "x"'
            $fake.stateList = @('helm_release.gateway')
            { & (Join-Path $scripts 'destroy.ps1') -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*destroy-platform.ps1*'
            $fake.calls -match ' (plan|apply|destroy) ' | Should -BeNullOrEmpty
        }
    }

    Context 'Cluster power state' {
        It 'reads it from the cluster of the prefix, in the confirmed subscription' {
            $null = Confirm-Subscription -SubscriptionId $subscription
            $fake.aksPower = 'Stopped'
            Get-ClusterPowerState -Prefix 'agtevt' | Should -Be 'Stopped'
            $fake.calls[-1] | Should -Be "az aks show --resource-group rg-agtevt --name aks-agtevt --query powerState.code --output tsv --subscription $subscription"
        }
    }

    Context 'platform scripts' {
        BeforeEach {
            $script:platformDir = Join-Path $terraformDir 'platform'
            New-Item -ItemType Directory -Path $platformDir -Force | Out-Null
            foreach ($root in $terraformDir, $platformDir) { Set-Content -Path (Join-Path $root 'backend.hcl') -Value 'key = "x"' }
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'helm_release' @('create') $null @{ name = 'gateway' })
        }

        AfterEach { Remove-Item -Path $platformDir, (Join-Path $terraformDir 'backend.hcl') -Recurse -Force -ErrorAction Ignore }

        It '<script> names bootstrap-state.ps1, without calling Terraform, when <missing> is missing' -ForEach @(
            foreach ($script in 'deploy-platform.ps1', 'destroy-platform.ps1', 'Test-Platform.ps1') {
                foreach ($missing in 'backend.hcl', 'platform/backend.hcl') { @{ script = $script; missing = $missing } }
            }
        ) {
            Remove-Item -Path (Join-Path $terraformDir $missing)
            $parameters = @{ SubscriptionId = $subscription }
            if ($script -ne 'Test-Platform.ps1') { $parameters.Confirm = $false }
            { & (Join-Path $scripts $script) @parameters } | Should -Throw "*terraform/$missing*bootstrap-state.ps1*"
            $fake.calls -match '^terraform ' | Should -BeNullOrEmpty
        }

        It '<script> refuses a stopped cluster before any terraform plan' -ForEach @(
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }
        ) {
            $fake.aksPower = 'Stopped'
            { & (Join-Path $scripts $script) -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*start.ps1*'
            $fake.calls -match '^terraform .* (plan|apply) ' | Should -BeNullOrEmpty
        }

        It '<script> refuses a state whose cluster differs from -Prefix, before checking any cluster' -ForEach @(
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }, @{ script = 'Test-Platform.ps1' }
        ) {
            $fake.typed = 'aks-other'
            $parameters = @{ SubscriptionId = $subscription }
            if ($script -ne 'Test-Platform.ps1') { $parameters.Confirm = $false }
            { & (Join-Path $scripts $script) @parameters -Prefix 'other' } | Should -Throw '*-Prefix*'
            # A shorter prefix passes the resource group guard, not the cluster name.
            { & (Join-Path $scripts $script) @parameters -Prefix 'agt' } | Should -Throw '*aks-agtevt*-Prefix*'
            $fake.calls -match 'aks (show|get-credentials)| plan | apply ' | Should -BeNullOrEmpty
            Should -Invoke Read-Host -Times 0
        }

        It '<script> refuses a state whose resource group is outside the prefix' -ForEach @(
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }, @{ script = 'Test-Platform.ps1' }
        ) {
            $fake.rgOutput = 'rg-siteweb'
            $parameters = @{ SubscriptionId = $subscription }
            if ($script -ne 'Test-Platform.ps1') { $parameters.Confirm = $false }
            { & (Join-Path $scripts $script) @parameters } | Should -Throw '*rg-siteweb*'
            $fake.calls -match 'aks (show|get-credentials)| plan | apply ' | Should -BeNullOrEmpty
        }

        It '<script> says to deploy phase 1 when the state has no output' -ForEach @(
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }, @{ script = 'Test-Platform.ps1' }
        ) {
            $fake.clusterOutput = 'Warning: No outputs found'
            $parameters = @{ SubscriptionId = $subscription }
            if ($script -ne 'Test-Platform.ps1') { $parameters.Confirm = $false }
            { & (Join-Path $scripts $script) @parameters } | Should -Throw '*deploy.ps1*'
            $fake.calls -match 'aks (show|get-credentials)| plan | apply ' | Should -BeNullOrEmpty
        }

        It 'checks the power state of the cluster named by the state' {
            & (Join-Path $scripts 'deploy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $output = $fake.calls.FindIndex({ param($c) $c -like 'terraform * output -raw cluster_name' })
            $show = $fake.calls.FindIndex({ param($c) $c -like 'az aks show --resource-group rg-agtevt --name aks-agtevt *' })
            $output | Should -BeGreaterThan -1
            $show | Should -BeGreaterThan $output
        }

        It '<script> applies nothing under -WhatIf and removes the plan file' -ForEach @(
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }
        ) {
            & (Join-Path $scripts $script) -SubscriptionId $subscription -WhatIf
            $fake.calls -match ' plan ' | Should -HaveCount 1
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
            Should -Invoke Read-Host -Times 0
            Get-ChildItem -Path $platformDir -Filter '*.tfplan' | Should -BeNullOrEmpty
        }

        It 'deploy-platform.ps1 applies the saved plan of the platform root, then removes it' {
            & (Join-Path $scripts 'deploy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match 'platform init ' | Should -BeLike 'terraform -chdir=*platform init -input=false -backend-config=backend.hcl'
            $fake.calls -match ' plan ' | Should -BeLike "terraform -chdir=*platform plan -input=false -var subscription_id=$subscription -out=platform.tfplan"
            $fake.calls -match ' apply ' | Should -BeLike 'terraform -chdir=*platform apply -input=false platform.tfplan'
            Join-Path $platformDir 'platform.tfplan' | Should -Not -Exist
        }

        It 'deploy-platform.ps1 removes the plan file after a failed apply' {
            $fake.failOn = ' apply '
            { & (Join-Path $scripts 'deploy-platform.ps1') -SubscriptionId $subscription -Confirm:$false } | Should -Throw
            Join-Path $platformDir 'platform.tfplan' | Should -Not -Exist
        }

        It 'deploy-platform.ps1 refuses a destruction without -AllowDestroy, and accepts it with' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'kubernetes_labels' @('delete') @{ id = 'x' } $null)
            $deployPlatform = Join-Path $scripts 'deploy-platform.ps1'
            { & $deployPlatform -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*-AllowDestroy*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
            & $deployPlatform -SubscriptionId $subscription -AllowDestroy -Confirm:$false
            $fake.calls -match ' apply ' | Should -HaveCount 1
        }

        It '<script> stops on any change to an Azure resource' -ForEach @(
            @{ script = 'deploy-platform.ps1' }, @{ script = 'destroy-platform.ps1' }
        ) {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'azurerm_resource_group' @('delete') @{ name = 'rg-agtevt' } $null)
            { & (Join-Path $scripts $script) -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*azurerm_resource_group.this*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }

        It 'destroy-platform.ps1 applies the checked plan after the cluster name is typed' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'helm_release' @('delete') @{ name = 'gateway' } $null)
            $fake.typed = 'aks-agtevt'
            & (Join-Path $scripts 'destroy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match ' plan ' | Should -BeLike "*platform plan -destroy -input=false -out=platform-destroy.tfplan -var subscription_id=$subscription"
            $fake.calls -match ' apply ' | Should -BeLike 'terraform -chdir=*platform apply -input=false platform-destroy.tfplan'
            $fake.calls -match ' destroy ' | Should -BeNullOrEmpty
            Join-Path $platformDir 'platform-destroy.tfplan' | Should -Not -Exist
        }

        It 'destroy-platform.ps1 warns, before the confirmation, that snapshots and authorities are lost' {
            $change = ConvertTo-Change 'helm_release' @('delete') @{ name = 'substrate' } $null
            $change.address = 'helm_release.substrate[0]'
            $fake.plan = ConvertTo-Plan @($change)
            $fake.typed = 'aks-agtevt'
            Mock Read-Host { $fake.warnedFirst = [bool]($fake.messages -match 'rustfs-data.*autorités de certification'); $fake.typed }
            & (Join-Path $scripts 'destroy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $fake.warnedFirst | Should -BeTrue
        }

        It 'destroy-platform.ps1 warns, before the confirmation, that the history of Prometheus is lost' {
            $change = ConvertTo-Change 'helm_release' @('delete') @{ name = 'kps' } $null
            $change.address = 'helm_release.kps[0]'
            $fake.plan = ConvertTo-Plan @($change)
            $fake.typed = 'aks-agtevt'
            Mock Read-Host { $fake.warnedFirst = [bool]($fake.messages -match 'volume de Prometheus.*historique'); $fake.typed }
            & (Join-Path $scripts 'destroy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $fake.warnedFirst | Should -BeTrue
            $fake.messages -match 'rustfs' | Should -BeNullOrEmpty
        }

        It 'destroy-platform.ps1 says nothing about Prometheus without monitoring' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'helm_release' @('delete') @{ name = 'gateway' } $null)
            $fake.typed = 'aks-agtevt'
            & (Join-Path $scripts 'destroy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $fake.messages -match 'Prometheus' | Should -BeNullOrEmpty
        }

        It 'destroy-platform.ps1 says nothing about snapshots without kagent' {
            $fake.plan = ConvertTo-Plan @(ConvertTo-Change 'helm_release' @('delete') @{ name = 'gateway' } $null)
            $fake.typed = 'aks-agtevt'
            & (Join-Path $scripts 'destroy-platform.ps1') -SubscriptionId $subscription -Confirm:$false
            $fake.messages -match 'rustfs' | Should -BeNullOrEmpty
        }

        It 'destroy-platform.ps1 destroys nothing when the typed name differs' {
            $fake.typed = 'aks-agtev'
            { & (Join-Path $scripts 'destroy-platform.ps1') -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*rien n''a été détruit*'
            $fake.calls -match ' apply ' | Should -BeNullOrEmpty
        }
    }

    Context 'Test-Platform.ps1' {
        BeforeAll { $script:testPlatform = Join-Path $scripts 'Test-Platform.ps1' }

        BeforeEach {
            $script:previousKubeconfig = $env:KUBECONFIG
            $env:KUBECONFIG = 'own-kubeconfig'
            $script:platformDir = Join-Path $terraformDir 'platform'
            New-Item -ItemType Directory -Path $platformDir -Force | Out-Null
            foreach ($root in $terraformDir, $platformDir) { Set-Content -Path (Join-Path $root 'backend.hcl') -Value 'key = "x"' }
        }

        AfterEach {
            $env:KUBECONFIG = $previousKubeconfig
            Remove-Item -Path $platformDir, (Join-Path $terraformDir 'backend.hcl') -Recurse -Force -ErrorAction Ignore
        }

        It 'returns 0 with one OUI line per check, through a port-forward and a temporary kubeconfig' {
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            @($fake.messages -match '^OUI ') | Should -HaveCount 4
            $fake.messages -match '^NON ' | Should -BeNullOrEmpty

            $fake.calls -match 'get-access-token' | Should -BeLike "*--scope $($fake.scope) *"
            $fake.calls -match 'get-credentials' | Should -BeLike '*--admin*--file *'
            $fake.calls -match '^start ' | Should -BeLike 'start kubectl *-n agentgateway-system port-forward*service/ai-gateway *:80'
            $fake.forwardKubeconfig | Should -Be $fake.kubeconfig
            $fake.requests | Should -HaveCount 4
            $fake.requests[0].Authorization | Should -BeNullOrEmpty
            $fake.requests[2].Model | Should -Be 'gpt-light-foundry'
            $fake.requests.NoProxy | Should -Not -Contain $false
            $fake.requests.Silenced | Should -Not -Contain $false

            $fake.calls | Should -Contain 'stop-process 4242'
            $fake.kubeconfig | Should -Not -Exist
            $env:KUBECONFIG | Should -Be 'own-kubeconfig'
        }

        It 'sends the chat bodies as UTF-8 bytes, which PowerShell 7.0-7.3 does not do for a string' {
            & $testPlatform -SubscriptionId $subscription
            $chat = @($fake.requests | Where-Object { $_.Model })
            $chat | Should -HaveCount 2
            $chat.Bytes | Should -Not -Contain $false
            $chat.ContentType | Should -Be (@('application/json; charset=utf-8') * 2)
            ($chat[0].Text | ConvertFrom-Json).messages[0].content | Should -Be 'Réponds OK.'
        }

        It 'returns 1 when /v1/models answers 200 without a token' {
            $fake.anonymousStatus = 200
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            @($fake.messages -match '^NON ') | Should -HaveCount 1
        }

        It 'returns 1 when a published model is not listed' {
            $fake.published = @('gpt-light-foundry')
            Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 200; Content = '{"data":[]}' } }
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $fake.messages -match '^NON .*absent\(s\) : gpt-light-foundry$' | Should -Not -BeNullOrEmpty
        }

        It 'never writes the token, even with -Verbose and -Debug and a failing request that quotes it' {
            foreach ($failure in $null, "refused: Bearer $($fake.token)") {
                $fake.requestError = $failure
                $streams = & $testPlatform -SubscriptionId $subscription -Verbose -Debug *>&1 | Out-String
                "$streams`n$($fake.messages -join "`n")`n$($fake.calls -join "`n")" | Should -Not -Match $fake.token
            }
            $fake.requests.Authorization | Should -Contain "Bearer $($fake.token)"
        }

        It 'leaves no trace of the token in $Error after a failed request' {
            $fake.requestError = 'connection refused'
            $global:Error.Clear()
            & $testPlatform -SubscriptionId $subscription
            $fake.requests.Authorization | Should -Contain "Bearer $($fake.token)"
            $global:Error.Count | Should -BeGreaterThan 0
            Get-Error -Newest 256 | Out-String -Width 500 | Should -Not -Match $fake.token
            $fake.messages -match '^NON .*connection refused' | Should -Not -BeNullOrEmpty
        }

        It 'says why the token checks could not run, counts them as NON and returns 1' {
            $fake.failOn = 'get-access-token'
            $fake.failText = 'AADSTS50105: the user is not assigned to a role for the application'
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            @($fake.messages -match '^OUI ') | Should -HaveCount 1
            @($fake.messages -match '^NON ') | Should -HaveCount 3
            $text = $fake.messages -join "`n"
            $text | Should -Match 'jeton(.|\n)*AADSTS50105'
            # The Azure CLI is pre-authorized (terraform/modules/identity): not a consent problem.
            $text | Should -Match 'affecté'
            $text | Should -Match 'principal de service'
            $text | Should -Match 'autre tenant'
            $text | Should -Not -Match 'consentement'
        }

        It 'stops the port-forward and deletes the temporary kubeconfig when a check throws' {
            $fake.requestError = 'connection reset'
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $fake.calls | Should -Contain 'stop-process 4242'
            $fake.kubeconfig | Should -Not -Exist
            $env:KUBECONFIG | Should -Be 'own-kubeconfig'
        }

        It 'cleans up when the port-forward does not start' {
            $fake.forwardOutput = ''
            { & $testPlatform -SubscriptionId $subscription } | Should -Throw '*port-forward*'
            $fake.calls | Should -Contain 'stop-process 4242'
            $fake.kubeconfig | Should -Not -Exist
        }

        It 'runs the other checks when no published model starts with gpt-light' {
            $fake.published = @('gpt-high-foundry')
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            @($fake.messages -match '^OUI ') | Should -HaveCount 3
            $failed = @($fake.messages -match '^NON ')
            $failed | Should -HaveCount 1
            $failed[0] | Should -Match 'chat/completions.*aucun modèle publié.*gpt-light'
            $fake.requests.Model | Where-Object { $_ } | Should -Be 'modele-inconnu'
        }

        It 'fails clearly when nothing is published' {
            $fake.published = @()
            { & $testPlatform -SubscriptionId $subscription } | Should -Throw '*deploy-platform.ps1*'
            $fake.calls -match '^start ' | Should -BeNullOrEmpty
        }

        It 'refuses a stopped cluster' {
            $fake.aksPower = 'Stopped'
            { & $testPlatform -SubscriptionId $subscription } | Should -Throw '*start.ps1*'
        }

        It 'leaves out the agent checks when there is no agent' {
            & $testPlatform -SubscriptionId $subscription
            @($fake.messages -match '^(OUI|NON) ') | Should -HaveCount 4
            $fake.messages -match '/mcp|invoke_agent' | Should -BeNullOrEmpty
            $fake.mcpRequests | Should -HaveCount 0
        }

        It 'checks the agents over MCP when the answers come as <shape>' -ForEach @(@{ shape = 'sse' }, @{ shape = 'json' }) {
            $fake.agents = @('cluster-observer', 'platform-guide')
            $fake.mcpShape = $shape
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            @($fake.messages -match '^OUI ') | Should -HaveCount 7
            $fake.messages -match '^NON ' | Should -BeNullOrEmpty

            $fake.mcpRequests.Method | Should -Be 'initialize', 'initialize', 'tools/list', 'tools/call'
            $fake.mcpRequests[0].Authorization | Should -BeNullOrEmpty
            $fake.mcpRequests[1].Authorization | Should -Be "Bearer $($fake.token)"
            $fake.mcpRequests.Accept | Should -Be (@('application/json, text/event-stream') * 4)
            $fake.mcpRequests.Verb | Should -Be (@('Post') * 4)
            $fake.mcpRequests.NoProxy | Should -Not -Contain $false
            $fake.mcpRequests[3].Timeout | Should -Be 120
            $fake.mcpRequests.ContentType | Should -Be (@('application/json; charset=utf-8') * 4)
            $fake.mcpRequests.Bytes | Should -Not -Contain $false
            # The parameter appeared with PowerShell 7.4: the script sets it only there.
            $silence = if ($PSVersionTable.PSVersion -ge [version]'7.4') { 120 }
            foreach ($request in $fake.mcpRequests) { $request.Silence | Should -Be $silence }
            $call = $fake.mcpRequests[3].Params
            $call['name'] | Should -Be 'invoke_agent'
            $call['arguments']['agent']['namespace'] | Should -Be 'kagent'
            $call['arguments']['agent']['name'] | Should -Be 'platform-guide'
            $call['arguments']['message'] | Should -Be 'Réponds par le mot OUI.'
        }

        It 'calls the first agent when platform-guide is not published' {
            $fake.agents = @('cluster-observer', 'other')
            & $testPlatform -SubscriptionId $subscription
            $fake.mcpRequests[-1].Params['arguments']['agent']['name'] | Should -Be 'cluster-observer'
        }

        It 'says NON when /mcp answers <status> without a token' -ForEach @(@{ status = 200 }, @{ status = 404 }) {
            $fake.agents = @('platform-guide')
            $fake.anonymousStatus = $status
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $fake.messages -match "^NON  /mcp sans jeton répond 401 : réponse $status$" | Should -Not -BeNullOrEmpty
        }

        It 'says NON and names the tools when tools/list returns <case>' -ForEach @(
            @{ case = 'one more'; tools = @('list_agents', 'invoke_agent', 'delete_session'); expected = 'en trop : delete_session' }
            @{ case = 'one less'; tools = @('list_agents'); expected = 'absent\(s\) : invoke_agent' }
            @{ case = 'nothing'; tools = @(); expected = 'absent\(s\) : list_agents, invoke_agent' }
        ) {
            $fake.agents = @('platform-guide')
            $fake.mcpTools = $tools
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $failed = @($fake.messages -match '^NON ')
            $failed | Should -HaveCount 1
            $failed[0] | Should -Match "tools/list.*$expected"
        }

        It 'says NON when invoke_agent returns <case>' -ForEach @(
            @{ case = 'a JSON-RPC error'; rpcError = @{ code = -32602; message = 'unknown tool' }; result = $null; expected = '-32602.*unknown tool' }
            @{ case = 'a tool error'; rpcError = $null; expected = 'agent not ready retry later'
                result = @{ isError = $true; content = @(@{ type = 'text'; text = "agent not ready`nretry later" }) } }
            @{ case = 'an empty text'; rpcError = $null; expected = 'texte vide'
                result = @{ content = @(@{ type = 'text'; text = '' }); structuredContent = @{ task_id = 't-1'; state = 'TASK_STATE_COMPLETED' } } }
        ) {
            $fake.agents = @('platform-guide')
            $fake.mcpError = $rpcError
            if ($result) { $fake.mcpCall = $result }
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $failed = @($fake.messages -match '^NON ')
            $failed | Should -HaveCount 1
            $failed[0] | Should -Match "invoke_agent sur platform-guide.*$expected"
        }

        # Without a reply, kagent answers the whole task as JSON, question included, and no error.
        It 'says NON when the task is <case>' -ForEach @(
            @{ case = 'still working'; state = 'TASK_STATE_WORKING'; expected = 'état TASK_STATE_WORKING' }
            @{ case = 'canceled'; state = 'TASK_STATE_CANCELED'; expected = 'état TASK_STATE_CANCELED' }
            @{ case = 'completed without a reply'; state = 'TASK_STATE_COMPLETED'; expected = 'terminée sans réponse' }
        ) {
            $fake.agents = @('platform-guide')
            $dump = @{ id = 't-1'; contextId = 's-1'; status = @{ state = $state }
                history = @(@{ role = 'ROLE_USER'; parts = @(@{ text = 'Réponds par le mot OUI.' }) }) } | ConvertTo-Json -Depth 6 -Compress
            $fake.mcpCall = @{
                content           = @(@{ type = 'text'; text = $dump })
                structuredContent = @{ session_id = 's-1'; task_id = 't-1'; context_id = 's-1'; state = $state; text = $dump }
            }
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $failed = @($fake.messages -match '^NON ')
            $failed | Should -HaveCount 1
            $failed[0] | Should -Match "invoke_agent sur platform-guide.*$expected"
        }

        It 'says OUI when the reply is itself a JSON object' {
            $fake.agents = @('platform-guide')
            $fake.mcpCall.content = @(@{ type = 'text'; text = '{"id":"autre","reponse":"OUI"}' })
            & $testPlatform -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
        }

        It 'never writes the token in an MCP failure that quotes it' {
            $fake.agents = @('platform-guide')
            $fake.mcpCall = @{ isError = $true; content = @(@{ type = 'text'; text = "refused: Bearer $($fake.token)" }) }
            $streams = & $testPlatform -SubscriptionId $subscription -Verbose -Debug *>&1 | Out-String
            $fake.messages -match '^NON .*<jeton>' | Should -Not -BeNullOrEmpty
            "$streams`n$($fake.messages -join "`n")" | Should -Not -Match $fake.token

            $fake.messages.Clear()
            $fake.mcpError = @{ code = -32603; message = "bad token $($fake.token)" }
            $global:Error.Clear()
            & $testPlatform -SubscriptionId $subscription
            $fake.messages -match '^NON .*<jeton>' | Should -Not -BeNullOrEmpty
            $fake.messages -join "`n" | Should -Not -Match $fake.token
            $global:Error.Count | Should -BeGreaterThan 0
            Get-Error -Newest 256 | Out-String -Width 500 | Should -Not -Match $fake.token
        }

        It 'counts the agent checks that need a token as NON when there is none' {
            $fake.agents = @('platform-guide')
            $fake.failOn = 'get-access-token'
            & $testPlatform -SubscriptionId $subscription
            @($fake.messages -match '^OUI ') | Should -HaveCount 2
            @($fake.messages -match '^NON ') | Should -HaveCount 5
            $fake.mcpRequests | Should -HaveCount 1
        }
    }

    Context 'Repository' {
        It 'no longer mentions the removed phase switch under scripts/ and terraform/' {
            $repository = Join-Path $PSScriptRoot '..' '..'
            $files = Get-ChildItem -Path (Join-Path $repository 'scripts'), (Join-Path $repository 'terraform') -Recurse -File |
                Where-Object { $_.FullName -notmatch '[\\/]\.terraform[\\/]' -and $_.Name -ne 'terraform.tfvars' }
            $files | Select-String -SimpleMatch ('deploy' + '_platform') | Should -BeNullOrEmpty
        }
    }

    Context 'stop.ps1' {
        BeforeAll { $script:stop = Join-Path $scripts 'stop.ps1' }

        It 'does not stop the cluster while a KAITO GPU pool exists' {
            $fake.pools = '[{"name":"system","nodeLabels":null},{"name":"gpu","nodeLabels":{"kaito.sh/workspace":"llm"}}]'
            { & $stop -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*GPU*'
            $fake.calls -match ' stop ' | Should -BeNullOrEmpty
        }

        It 'stops the cluster then PostgreSQL and says what is still billed' {
            & $stop -SubscriptionId $subscription -Confirm:$false
            $stopped = @($fake.calls -match ' stop ')
            $stopped[0] | Should -Be "az aks stop --resource-group rg-agtevt --name aks-agtevt --subscription $subscription"
            $stopped[1] | Should -Be "az postgres flexible-server stop --resource-group rg-agtevt --name psql-agtevt --subscription $subscription"
            $fake.messages -join "`n" | Should -Match '7 jours'
            $fake.messages -join "`n" | Should -Match 'IP publique'
        }

        It 'leaves what is already stopped' {
            $fake.aksPower = 'Stopped'
            $fake.pgState = 'Stopped'
            & $stop -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match ' stop ' | Should -BeNullOrEmpty
        }

        It 'stops nothing under -WhatIf' {
            & $stop -SubscriptionId $subscription -WhatIf
            $fake.calls -match ' stop ' | Should -BeNullOrEmpty
        }
    }

    Context 'start.ps1' {
        BeforeAll { $script:startScript = Join-Path $scripts 'start.ps1' }

        BeforeEach { $fake.aksPower = 'Stopped' }

        It 'succeeds when PostgreSQL answers that it is already started' {
            $fake.failOn = 'flexible-server start'
            $fake.failText = 'The server is already started.'
            & $startScript -SubscriptionId $subscription -Confirm:$false
            $fake.calls | Should -Contain "az aks start --resource-group rg-agtevt --name aks-agtevt --subscription $subscription"
            $fake.calls[-1] | Should -BeLike 'kubectl --context aks-agtevt-admin wait --for=condition=Ready nodes --all*'
        }

        It 'stops on any other PostgreSQL error' {
            $fake.failOn = 'flexible-server start'
            $fake.pgState = 'Stopped'
            { & $startScript -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*boom*'
            $fake.calls -match 'aks start' | Should -BeNullOrEmpty
        }

        It 'starts nothing under -WhatIf' {
            & $startScript -SubscriptionId $subscription -WhatIf
            $fake.calls -match ' start ' | Should -BeNullOrEmpty
        }
    }

    Context 'preflight.ps1' {
        BeforeAll { $script:preflight = Join-Path $scripts 'preflight.ps1' }

        BeforeEach {
            $script:previousToken = $env:CLOUDFLARE_API_TOKEN
            $env:CLOUDFLARE_API_TOKEN = 'secret-token-value'
        }

        AfterEach {
            $env:CLOUDFLARE_API_TOKEN = $previousToken
            Remove-Item -Path (Join-Path $terraformDir 'terraform.tfvars') -ErrorAction Ignore
        }

        It 'returns 1 when <tool> is missing' -ForEach @(@{ tool = 'helm' }, @{ tool = 'kubectl' }) {
            Mock -ModuleName Common Get-Command { } -ParameterFilter { "$Name" -eq $tool }
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
        }

        It 'asks each registry once, without authentication, and accepts 401' {
            & $preflight -SubscriptionId $subscription
            foreach ($url in 'https://quay.io/v2/', 'https://ghcr.io/v2/', 'https://registry.librechat.ai/v2/',
                'https://cr.agentgateway.dev/v2/', 'https://registry-1.docker.io/v2/') {
                Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { "$Uri" -eq $url -and $TimeoutSec -le 10 -and -not $Headers }
            }
            $fake.messages -join "`n" | Should -Not -Match 'Avertissement\s+Registre'
        }

        It 'only warns when a registry <case>' -ForEach @(
            @{ case = 'does not answer'; status = 0 }, @{ case = 'refuses'; status = 403 }
        ) {
            $fake.registryStatus = $status
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            $text = $fake.messages -join "`n"
            foreach ($registry in 'quay.io', 'cr.agentgateway.dev', 'registry-1.docker.io') {
                $text | Should -Match "Avertissement\s+Registre $([regex]::Escape($registry))"
            }
            $text | Should -Match 'depuis ce poste'
            $text | Should -Match 'tire les images'
        }

        It 'asks github.com once, without authentication' {
            & $preflight -SubscriptionId $subscription
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { "$Uri" -eq 'https://github.com/' -and $TimeoutSec -le 10 -and -not $Headers }
            $fake.messages -join "`n" | Should -Match 'OK\s+github\.com\s+joignable depuis ce poste'
        }

        It 'only warns when github.com <case>' -ForEach @(
            @{ case = 'does not answer'; status = 0 }, @{ case = 'refuses'; status = 403 }
        ) {
            $fake.githubStatus = $status
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            $text = $fake.messages -join "`n"
            $text | Should -Match 'Avertissement\s+github\.com\s+injoignable depuis ce poste'
            $text | Should -Match 'le cluster.*github\.com'
        }

        It 'returns 0 when everything is there, without changing anything or printing the token' {
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            $fake.calls -match ' (create|register|update|delete|apply) ' | Should -BeNullOrEmpty
            $output = $fake.messages -join "`n"
            $output | Should -Not -Match 'secret-token-value'
            $output | Should -Match 'Cloud Application Administrator'
            $output | Should -Match 'gpt-5\.6'
        }

        It 'checks the cluster in the platform region and the models in the Foundry region' {
            & $preflight -SubscriptionId $subscription
            ($fake.calls -match '^az (aks get-versions|vm list-usage) ') | ForEach-Object { $_ | Should -Match '--location francecentral' }
            ($fake.calls -match '^az cognitiveservices (model|usage) list ') | ForEach-Object { $_ | Should -Match '--location swedencentral' }

            $fake.calls.Clear()
            & $preflight -SubscriptionId $subscription -Location northeurope -AiLocation westeurope
            ($fake.calls -match '^az aks get-versions ') | Should -Match '--location northeurope'
            ($fake.calls -match '^az cognitiveservices model list ') | Should -Match '--location westeurope'
        }

        It 'returns 1 when 1.37 is missing' {
            $fake.aksVersions = '{"values":[{"version":"1.36"}]}'
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
        }

        It 'returns 0 when only the GPU quota is missing' {
            $fake.gpuLimit = 0
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
        }

        It 'returns 1 when <name>' -ForEach @(
            @{ name = 'the DASv5 quota is short'; key = 'dasLimit'; value = 8 }
            @{ name = 'a model quota is short'; key = 'modelQuota'; value = 10 }
        ) {
            $fake[$key] = $value
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
        }

        It 'returns 1 without CLOUDFLARE_API_TOKEN when public_exposure is set' {
            $env:CLOUDFLARE_API_TOKEN = ''
            $tfvars = "public_exposure = {`r`n  zone       = `"example.com`"`r`n  subdomain  = `"events`"`r`n  acme_email = `"a`"`r`n}`r`n"
            [IO.File]::WriteAllText((Join-Path $terraformDir 'terraform.tfvars'), $tfvars)
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
        }

        It 'only warns without CLOUDFLARE_API_TOKEN when <case>' -ForEach @(
            @{ case = 'there is no terraform.tfvars'; tfvars = $null }
            @{ case = 'public_exposure is commented out'; tfvars = "# public_exposure = {`r`n#   zone = `"example.com`"`r`n# }`r`n" }
            @{ case = 'public_exposure is null'; tfvars = "public_exposure = null`r`n" }
        ) {
            $env:CLOUDFLARE_API_TOKEN = ''
            if ($tfvars) { [IO.File]::WriteAllText((Join-Path $terraformDir 'terraform.tfvars'), $tfvars) }
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            $fake.messages -join "`n" | Should -Match 'Avertissement\s+CLOUDFLARE_API_TOKEN'
        }

        It 'only warns about an unregistered resource provider' {
            $fake.registered = @()
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 0
            $fake.messages -join "`n" | Should -Match 'Microsoft\.KeyVault'
        }

        It 'ignores comments in a file with Windows line endings' {
            $tfvars = @'
# model_deployments = {}
model_deployments = {
  gpt-high = {
    alias         = "gpt-high"
    model_name    = "gpt-absent"
    # model_name  = "gpt-6-sol"
    model_version = "2026-09-22"
    sku_name      = "GlobalStandard" // GlobalStandard only
    capacity      = 50 # thousands of tokens per minute
  }
}
'@
            [IO.File]::WriteAllText((Join-Path $terraformDir 'terraform.tfvars'), ($tfvars -replace '\r?\n', "`r`n"))
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $fake.messages -join "`n" | Should -Match 'gpt-absent 2026-09-22 \(GlobalStandard\)'
        }

        It 'checks the models overridden in terraform.tfvars' {
            Set-Content -Path (Join-Path $terraformDir 'terraform.tfvars') -Value @'
model_deployments = {
  gpt-high = {
    alias         = "gpt-high"
    model_name    = "gpt-absent" # { not a brace
    model_version = "2026-07-09"
    sku_name      = "GlobalStandard"
    capacity      = 50
  }
}
'@
            & $preflight -SubscriptionId $subscription
            $LASTEXITCODE | Should -Be 1
            $fake.messages -join "`n" | Should -Match 'gpt-absent'
        }
    }

    Context 'bootstrap-state.ps1' {
        BeforeAll { $script:bootstrap = Join-Path $scripts 'bootstrap-state.ps1' }

        AfterEach {
            Remove-Item -Path (Join-Path $terraformDir 'backend.hcl') -ErrorAction Ignore
            Remove-Item -Path (Join-Path $terraformDir 'platform') -Recurse -ErrorAction Ignore
        }

        It 'creates nothing under -WhatIf' {
            & $bootstrap -SubscriptionId $subscription -WhatIf
            $fake.calls -match ' (create|update) ' | Should -BeNullOrEmpty
            Join-Path $terraformDir 'backend.hcl' | Should -Not -Exist
            Join-Path $terraformDir 'platform' | Should -Not -Exist
        }

        It 'writes the backend and the state location of the platform root, with its own state key' {
            & $bootstrap -SubscriptionId $subscription -Confirm:$false

            $platform = Join-Path $terraformDir 'platform'
            $root = Get-Content -Raw (Join-Path $terraformDir 'backend.hcl')
            $backend = Get-Content -Raw (Join-Path $platform 'backend.hcl')
            $variables = Get-Content -Raw (Join-Path $platform 'state.auto.tfvars')

            $account = [regex]::Match($root, 'stagtevttf[0-9a-f]{8}').Value
            $account | Should -Not -BeNullOrEmpty
            $root | Should -Match 'key\s+= "agentic-platform\.tfstate"'
            $backend | Should -Match 'resource_group_name\s+= "rg-agtevt-tfstate"'
            $backend | Should -Match "storage_account_name = `"$account`""
            $backend | Should -Match 'container_name\s+= "tfstate"'
            $backend | Should -Match 'key\s+= "agentic-platform-cluster\.tfstate"'
            $backend | Should -Match 'use_azuread_auth\s+= true'
            $variables | Should -Match 'state_resource_group\s+= "rg-agtevt-tfstate"'
            $variables | Should -Match "state_storage_account = `"$account`""
            $variables | Should -Match 'state_container\s+= "tfstate"'
            $backend | Should -Not -Match $subscription
            $variables | Should -Not -Match $subscription
        }

        It 'creates a keyless versioned state account and writes backend.hcl without ids' {
            # A second run: the role assignment is already there.
            $fake.failOn = 'role assignment create'
            $fake.failText = 'RoleAssignmentExists'
            & $bootstrap -SubscriptionId $subscription -Confirm:$false

            $fake.calls -match 'group create' | Should -BeLike '*--name rg-agtevt-tfstate *'
            $fake.calls -match 'blob-service-properties update' | Should -BeLike '*--enable-versioning true*'
            $backend = Get-Content -Raw (Join-Path $terraformDir 'backend.hcl')
            $backend | Should -Match 'resource_group_name\s+= "rg-agtevt-tfstate"'
            $backend | Should -Match 'storage_account_name = "stagtevttf[0-9a-f]{8}"'
            $backend | Should -Match 'use_azuread_auth\s+= true'
            $backend | Should -Not -Match $subscription
        }

        It 'creates the account without shared keys when it does not exist' {
            Mock -ModuleName Common az {
                $line = "az $args"
                $fake.calls.Add($line)
                if ($line -match '^az account show') { return $fake.account }
                if ($line -match '^az storage account show' -and -not ($fake.calls -match 'storage account create')) {
                    Write-ExitCode 3
                    return 'ResourceNotFound'
                }
                if ($line -match '^az storage account show') { return '{"id":"/fake/storage"}' }
                if ($line -match 'signed-in-user') { return '"me"' }
            }
            & $bootstrap -SubscriptionId $subscription -Confirm:$false
            $fake.calls -match 'storage account create' | Should -BeLike '*--sku Standard_ZRS*--allow-shared-key-access false*'
        }
    }
}
