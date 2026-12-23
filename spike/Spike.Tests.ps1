BeforeAll {
    $script:subscription = '00000000-0000-0000-0000-000000000000'

    # Stubs so Pester can mock tools that are not installed, and so that a
    # missing mock can never reach a real cluster or subscription.
    foreach ($tool in 'az', 'kubectl', 'helm', 'kagent') {
        Set-Item -Path "function:global:$tool" -Value { throw 'Unmocked external tool.' }
    }

    # Mocked functions do not set LASTEXITCODE the way native tools do.
    function Write-ExitCode([int]$Code) {
        Set-Variable -Name LASTEXITCODE -Scope Global -Value $Code -WhatIf:$false -Confirm:$false
    }
}

AfterAll {
    foreach ($tool in 'az', 'kubectl', 'helm', 'kagent') {
        Remove-Item -Path "function:global:$tool" -ErrorAction Ignore
    }
}

Describe 'Start-Spike.ps1' {
    BeforeAll {
        $script:start = Join-Path $PSScriptRoot 'Start-Spike.ps1'
    }

    BeforeEach {
        # Mocks run in the scope of the script under test, where $script: means that
        # script. They share this object instead.
        $script:fake = @{}
        $fake.calls = [Collections.Generic.List[string]]::new()
        $fake.versions = '{"values":[{"version":"1.36","patchVersions":{"1.36.4":{}}},{"version":"1.37","patchVersions":{"1.37.1":{}}}]}'
        $fake.failOn = 'nothing'
        $fake.keySeenByKagent = $null
        $fake.kagentVersion = '{"kagent_version":"1.1.1"}'

        Mock az {
            $line = "az $args"
            $fake.calls.Add($line)
            if ($line -match $fake.failOn) { Write-ExitCode 1; return }
            if ($line -match 'account show') { return 'Abonnement de test' }
            if ($line -match 'get-versions') { return $fake.versions }
        }
        Mock kubectl { $fake.calls.Add("kubectl $args") }
        Mock helm {
            $line = "helm $args"
            $fake.calls.Add($line)
            if ($line -match $fake.failOn) { Write-ExitCode 1 }
        }
        Mock kagent {
            $line = "kagent $args"
            $fake.calls.Add($line)
            if ($line -match '^kagent version') { return $fake.kagentVersion }
            $fake.keySeenByKagent = $env:OPENAI_API_KEY
        }
        Mock Invoke-RestMethod { '$env:SPIKE_TEST_INSTALLER = $env:KAGENT_VERSION' }
        Mock Write-Information { }
    }

    AfterEach {
        Remove-Item Env:SPIKE_TEST_INSTALLER -ErrorAction Ignore
    }

    It 'creates nothing under -WhatIf' {
        & $start -SubscriptionId $subscription -WhatIf

        $fake.calls | Should -HaveCount 3
        $fake.calls[0] | Should -Be "az account set --subscription $subscription"
        $fake.calls[1] | Should -Match '^az account show '
        $fake.calls[2] | Should -Match '^az aks get-versions '
        Should -Invoke Invoke-RestMethod -Times 0
    }

    It 'shows the subscription name' {
        & $start -SubscriptionId $subscription -WhatIf
        Should -Invoke Write-Information -ParameterFilter { "$MessageData" -match 'Abonnement de test' }
    }

    It 'composes the cluster creation with the versions under test' {
        & $start -SubscriptionId $subscription -Confirm:$false

        $create = $fake.calls | Where-Object { $_ -like 'az aks create *' }
        $create | Should -HaveCount 1
        foreach ($expected in @(
                '--resource-group rg-agtspk-spike', '--name aks-agtspk-spike', '--kubernetes-version 1.37',
                '--os-sku AzureLinux', '--network-plugin azure', '--network-plugin-mode overlay',
                '--network-dataplane cilium', '--node-count 2', '--node-vm-size Standard_D4as_v5',
                '--enable-oidc-issuer', '--enable-workload-identity', '--enable-ai-toolchain-operator',
                '--tier free', '--generate-ssh-keys')) {
            "$create " | Should -BeLike "*$expected *"
        }
    }

    It 'runs the steps in order' {
        & $start -SubscriptionId $subscription -Confirm:$false

        $steps = 'az account set', 'az aks get-versions', 'az group create', 'az aks create', 'az aks get-credentials',
        'kagent install --profile minimal', 'kubectl .*gateway-api/releases/download/v1.7.0/standard-install.yaml',
        'helm upgrade --install agentgateway-crds ', 'helm upgrade --install agentgateway '
        $positions = foreach ($step in $steps) { $fake.calls.FindIndex([Predicate[string]] { param($call) $call -match "^$step" }) }
        $positions | Should -Not -Contain -1
        $positions | Should -Be ($positions | Sort-Object)
    }

    It 'installs the pinned kagent CLI with a placeholder key and restores the environment' {
        $previousKey = $env:OPENAI_API_KEY
        try {
            $env:OPENAI_API_KEY = 'real-key-that-must-not-leave'
            & $start -SubscriptionId $subscription -Confirm:$false

            $env:OPENAI_API_KEY | Should -Be 'real-key-that-must-not-leave'
            $fake.keySeenByKagent | Should -Be 'spike-placeholder'
            $env:SPIKE_TEST_INSTALLER | Should -Be 'v1.1.1'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { "$Uri" -like '*/v1.1.1/scripts/get-kagent.ps1' }
        } finally {
            $env:OPENAI_API_KEY = $previousKey
        }
    }

    It 'does not install with a kagent CLI that reports <reported>' -ForEach @(
        @{ reported = '{"kagent_version":"0.6.9"}' }
        @{ reported = '{"kagent_version":"1.1.10"}' }
        @{ reported = 'unreadable' }
    ) {
        $fake.kagentVersion = $reported

        { & $start -SubscriptionId $subscription -Confirm:$false -WarningAction SilentlyContinue } | Should -Throw '*v1.1.1*PATH*'
        $fake.calls | Should -Contain 'kagent version --client'
        $fake.calls -match '^kagent install' | Should -BeNullOrEmpty
    }

    It 'stops before creating anything when 1.37 is not offered' {
        $fake.versions = '{"values":[{"version":"1.36","patchVersions":{"1.36.4":{}}}]}'

        { & $start -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*1.37*'
        $fake.calls | Where-Object { $_ -match ' create ' } | Should -BeNullOrEmpty
    }

    It 'stops before creating anything when the subscription cannot be selected' {
        $fake.failOn = 'account set'

        { & $start -SubscriptionId $subscription -Confirm:$false } | Should -Throw '*account set*'
        $fake.calls | Should -HaveCount 1
    }

    It 'uses the first agentgateway registry when it answers' {
        & $start -SubscriptionId $subscription -Confirm:$false
        $fake.calls | Where-Object { $_ -match '^helm upgrade' } | Should -Match 'oci://cr\.agentgateway\.dev/charts/.*--version v1\.8\.1'
        $fake.calls | Where-Object { $_ -match 'ghcr\.io' } | Should -BeNullOrEmpty
    }

    It 'falls back to ghcr.io and reports it' {
        $fake.failOn = 'helm show chart oci://cr\.agentgateway\.dev'
        & $start -SubscriptionId $subscription -Confirm:$false
        $fake.calls | Where-Object { $_ -match '^helm upgrade' } | Should -Match 'oci://ghcr\.io/agentgateway/charts/'
        Should -Invoke Write-Information -ParameterFilter { "$MessageData" -match 'oci://ghcr\.io/agentgateway/charts' }
    }

    It 'warns that the cluster still costs money when a later step fails' {
        $fake.failOn = 'helm show chart'
        { & $start -SubscriptionId $subscription -Confirm:$false -WarningVariable script:warnings -WarningAction SilentlyContinue } | Should -Throw
        "$warnings" | Should -Match 'Remove-Spike\.ps1'
    }
}

Describe 'Remove-Spike.ps1' {
    BeforeAll {
        $script:remove = Join-Path $PSScriptRoot 'Remove-Spike.ps1'
    }

    BeforeEach {
        $script:fake = @{}
        $fake.calls = [Collections.Generic.List[string]]::new()
        $fake.groupExists = 'true'
        Mock az {
            $line = "az $args"
            $fake.calls.Add($line)
            if ($line -match 'account show') { return 'Abonnement de test' }
            if ($line -match 'group exists') { return $fake.groupExists }
        }
        Mock Write-Information { }
    }

    It 'deletes only rg-x-spike' {
        & $remove -SubscriptionId $subscription -Prefix x -Confirm:$false
        $deletions = @($fake.calls | Where-Object { $_ -match 'delete' })
        $deletions | Should -HaveCount 1
        $deletions[0] | Should -Be 'az group delete --name rg-x-spike --yes'
    }

    It 'deletes nothing under -WhatIf' {
        & $remove -SubscriptionId $subscription -Prefix x -WhatIf
        $fake.calls | Where-Object { $_ -match 'delete' } | Should -BeNullOrEmpty
    }

    It 'deletes nothing when the group does not exist' {
        $fake.groupExists = 'false'
        & $remove -SubscriptionId $subscription -Prefix x -Confirm:$false
        $fake.calls | Where-Object { $_ -match 'delete' } | Should -BeNullOrEmpty
    }

    It 'refuses prefix <prefix>' -ForEach @(
        @{ prefix = '' }, @{ prefix = 'x y' }, @{ prefix = 'x --name rg-prod' }, @{ prefix = '*' }
    ) {
        { & $remove -SubscriptionId $subscription -Prefix $prefix -Confirm:$false } | Should -Throw -ErrorId "ParameterArgumentValidationError*"
        $fake.calls | Should -BeNullOrEmpty
    }
}

Describe 'Test-Spike.ps1' {
    BeforeAll {
        $script:test = Join-Path $PSScriptRoot 'Test-Spike.ps1'

        function Get-Verdict([string[]]$Output) {
            $Output | Where-Object { $_ -match '^(OUI|NON) ' }
        }
    }

    BeforeEach {
        $script:fake = @{}
        $fake.calls = [Collections.Generic.List[string]]::new()
        $fake.requests = [Collections.Generic.List[object]]::new()
        $fake.apiVersion = 'certificates.k8s.io/v1'
        $fake.agentReady = $true
        $fake.checkpointLog = '{"msg":"Checkpoint timing breakdown","ate.actor.uid":"actor-1"}'
        $fake.restoreLog = '{"msg":"Restore timing breakdown","ate.actor.uid":"actor-1"}'
        $fake.apiLog = '{"msg":"FinalizeSuspended store call durations"}', '{"msg":"Actor has snapshot; Restoring from snapshot"}'
        $modelError = 'POST "https://api.openai.com/v1/responses": 401 Unauthorized'
        $fake.turnErrors = @($modelError, $modelError)
        $fake.sendFails = $false
        $fake.dropLog = 'Listening for events on 4 CPUs'
        $fake.monitorExited = $false
        $fake.tools = '[{"name":"list_agents"}]'

        Mock Write-Information { }
        Mock Start-Sleep { }
        Mock Test-Connection { $true }
        Mock az { if ("$args" -match 'account show') { 'Abonnement de test' } }
        Mock kubectl {
            $line = "kubectl $args"
            $fake.calls.Add($line)
            switch -Regex ($line) {
                'api-resources' {
                    'NAME SHORTNAMES APIVERSION NAMESPACED KIND'
                    "clustertrustbundles   $($fake.apiVersion)   false   ClusterTrustBundle"
                    "podcertificaterequests   $($fake.apiVersion)   true   PodCertificateRequest"
                }
                'rollout status daemonset/atelet' { 'daemon set "atelet" successfully rolled out' }
                'logs .*app=atelet' { '{"msg":"gVisor release download complete"}'; $fake.checkpointLog; $fake.restoreLog }
                'wait .*agents' { if (-not $fake.agentReady) { Write-ExitCode 1 } }
                'k8s-app=cilium' { 'pod/cilium-a'; 'pod/cilium-b' }
                'podIP' { '10.244.0.7 10.244.1.8' }
                'logs .*app=ate-api-server' { $fake.apiLog }
                'dry-run=server' { 'workspace.kaito.sh/spike-workspace created (server dry run)' }
            }
        }
        Mock Start-Process {
            $line = "$ArgumentList"
            $fake.calls.Add("background $line")
            $isMonitor = $line -match 'cilium-dbg'
            if ($isMonitor) { Set-Content -LiteralPath $RedirectStandardOutput -Value $fake.dropLog }
            [pscustomobject]@{ HasExited = ($isMonitor -and $fake.monitorExited) } |
                Add-Member -MemberType ScriptMethod -Name Kill -Value { $this.HasExited = $true } -PassThru
        }
        Mock Invoke-WebRequest {
            $fake.requests.Add([pscustomobject]@{ Uri = "$Uri"; Body = $Body; Headers = $Headers })
            $content = switch -Regex ("$Uri $Body") {
                'agent-card' { '{"name":"spike_agent"}' }
                'SendMessage' {
                    if ($fake.sendFails) { throw 'A2A unavailable' }
                    $turn = @($fake.requests | Where-Object { $_.Body -match 'SendMessage' }).Count - 1
                    $status = @{ state = 'TASK_STATE_FAILED'; message = @{ parts = @(@{ text = $fake.turnErrors[$turn] }) } }
                    @{ jsonrpc = '2.0'; id = '1'; result = @{ task = @{ id = 't'; contextId = 'ctx-1'; status = $status } } } | ConvertTo-Json -Depth 10
                }
                '"initialize"' { "event: message`ndata: {`"jsonrpc`":`"2.0`",`"id`":1,`"result`":{`"protocolVersion`":`"2025-03-26`"}}`n" }
                'tools/list' { "event: message`ndata: {`"jsonrpc`":`"2.0`",`"id`":2,`"result`":{`"tools`":$($fake.tools)}}`n" }
            }
            [pscustomobject]@{ Content = $content; Headers = @{ 'mcp-session-id' = @('session-1') } }
        }
    }

    It 'answers the seven questions in order' {
        $output = & $test -SubscriptionId $subscription
        $verdicts = Get-Verdict $output
        $verdicts | Should -HaveCount 7
        $verdicts | ForEach-Object { $_ -replace '^OUI (\d)\..*', '$1' } | Should -Be @('1', '2', '3', '4', '5', '6', '7')
    }

    It 'prints the command output as evidence' {
        & $test -SubscriptionId $subscription | Should -Contain '    workspace.kaito.sh/spike-workspace created (server dry run)'
    }

    It 'quotes the log lines that prove the suspension and the resumption' {
        $output = & $test -SubscriptionId $subscription
        $output | Should -Contain "    Veille après l'appel 1 : $($fake.checkpointLog)"
        $output | Should -Contain "    Reprise pendant l'appel 2 : $($fake.restoreLog)"
    }

    It 'only ever targets the spike cluster' {
        & $test -SubscriptionId $subscription -Prefix abc | Out-Null
        $fake.calls | Where-Object { $_ -notmatch '--context aks-abc-spike' } | Should -BeNullOrEmpty
    }

    It 'answers NON to question 1 when the APIs are only v1beta1' {
        $fake.apiVersion = 'certificates.k8s.io/v1beta1'
        (Get-Verdict (& $test -SubscriptionId $subscription))[0] | Should -BeLike 'NON 1.*'
    }

    It 'continues after a failed question' {
        $fake.agentReady = $false
        $verdicts = Get-Verdict (& $test -SubscriptionId $subscription)
        $verdicts[2] | Should -BeLike 'NON 3.*'
        $verdicts[4] | Should -BeLike 'NON 5.*'
        $verdicts[5] | Should -BeLike 'OUI 6.*'
        $verdicts[6] | Should -BeLike 'OUI 7.*'
    }

    It 'resumes the same conversation after the idle period' {
        & $test -SubscriptionId $subscription -IdleSeconds 123 | Out-Null
        $sends = @($fake.requests | Where-Object { $_.Body -match 'SendMessage' })
        $sends | Should -HaveCount 2
        $sends[0].Body | Should -Not -Match 'contextId'
        $sends[1].Body | Should -Match '"contextId":"ctx-1"'
        $sends[0].Headers['A2A-Version'] | Should -Be '1.0'
        Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 123 }
    }

    It 'answers NON to question 4 without proof of <missing>' -ForEach @(
        @{ missing = 'checkpointLog' }, @{ missing = 'restoreLog' }
    ) {
        $fake[$missing] = 'unrelated'
        (Get-Verdict (& $test -SubscriptionId $subscription))[3] | Should -BeLike 'NON 4.*'
    }

    It 'answers NON to question 4 when <case>, although both attempts are logged' -ForEach @(
        @{ case = 'the restore failed'; key = 'restoreLog'; value = '{"msg":"Restore timing breakdown","ate.actor.uid":"actor-1","error.type":"Internal"}' }
        @{ case = 'the checkpoint failed'; key = 'checkpointLog'; value = '{"msg":"Checkpoint timing breakdown","ate.actor.uid":"actor-1","error.type":"Internal"}' }
        @{ case = 'another actor was restored'; key = 'restoreLog'; value = '{"msg":"Restore timing breakdown","ate.actor.uid":"actor-2"}' }
        @{ case = 'the actor crashed'; key = 'apiLog'; value = '{"level":"ERROR","msg":"Setting Actor to crashed due to Atelet error"}' }
        @{ case = 'the second turn never reached the model'; key = 'turnErrors'; value = @('api.openai.com: 401', 'The runtime crashed before this turn completed.') }
    ) {
        $fake[$key] = $value
        (Get-Verdict (& $test -SubscriptionId $subscription))[3] | Should -BeLike 'NON 4.*'
    }

    It 'answers NON to question 5 when the A2A calls failed' {
        $fake.sendFails = $true
        $output = & $test -SubscriptionId $subscription
        (Get-Verdict $output)[2] | Should -BeLike 'OUI 3.*'
        (Get-Verdict $output)[4] | Should -BeLike 'NON 5.*'
        "$output" | Should -Match 'Non concluant'
    }

    It 'watches every node, and answers NON to question 5 when a Substrate pod is dropped' {
        $fake.dropLog = 'xx drop (Policy denied) flow 0x0 to endpoint 12, identity 1->2: 10.244.0.7:4000 -> 10.0.0.1:443 tcp SYN'
        $output = & $test -SubscriptionId $subscription
        (Get-Verdict $output)[4] | Should -BeLike 'NON 5.*'
        $fake.calls | Where-Object { $_ -match '^background .*exec pod/cilium-[ab] .*-- cilium-dbg monitor --type drop$' } | Should -HaveCount 2
    }

    It 'ignores drops that involve no Substrate pod' {
        $fake.dropLog = 'xx drop (Policy denied) flow 0x0 to endpoint 12, identity 1->2: 10.244.0.70:4000 -> 10.0.0.1:443 tcp SYN'
        (Get-Verdict (& $test -SubscriptionId $subscription))[4] | Should -BeLike 'OUI 5.*'
    }

    It 'answers NON to question 5 when the monitor did not run' {
        $fake.monitorExited = $true
        (Get-Verdict (& $test -SubscriptionId $subscription))[4] | Should -BeLike 'NON 5.*'
    }

    It 'answers NON to question 6 when no tool is listed' {
        $fake.tools = '[]'
        (Get-Verdict (& $test -SubscriptionId $subscription))[5] | Should -BeLike 'NON 6.*'
    }

    It 'keeps the MCP session between calls' {
        & $test -SubscriptionId $subscription | Out-Null
        $list = $fake.requests | Where-Object { $_.Body -match 'tools/list' }
        $list.Headers['mcp-session-id'] | Should -Be 'session-1'
    }
}
