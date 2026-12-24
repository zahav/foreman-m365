#Requires -Version 7.0
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Synthetic CLI commands share explicitly cleaned test state.')]
param()

BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    $script:helper = Join-Path $script:repositoryRoot 'tools/Deploy-ForemanApi.ps1'
    $script:packageFiles = @(
        'host.json', 'profile.ps1', 'requirements.psd1',
        'Health/function.json', 'Health/run.ps1',
        'ReviewSubmission/function.json', 'ReviewSubmission/run.ps1',
        'ReviewSubmission/Invoke-ReviewWorkflow.ps1', 'Modules/ForemanApi/ForemanApi.psm1',
        'Invoke-Foreman.ps1', 'src/Review/Invoke-ForemanReview.ps1',
        'src/Reporting/ConvertTo-ForemanReport.ps1', 'src/Evaluation/Test-ForemanAssessment.ps1',
        'src/Evaluation/validate_schema.py', 'schemas/change-request.schema.json',
        'schemas/change-assessment.schema.json', 'agent/instructions.md', 'policies/change-review.md'
    )
}

Describe 'Deployment package helper' {
    BeforeAll {
        function az { throw 'Package-only execution must not invoke Azure CLI.' }
        function func { throw 'Package-only execution must not invoke Core Tools.' }
    }

    It 'creates only the required files in an inspectable package without Azure tools' {
        $output = Join-Path $TestDrive 'package'
        & $script:helper -RepositoryRoot $script:repositoryRoot -PackageOnly -OutputDirectory $output
        $actual = @(Get-ChildItem -LiteralPath $output -Recurse -File | ForEach-Object {
            [IO.Path]::GetRelativePath($output, $_.FullName).Replace('\', '/')
        } | Sort-Object)
        $actual | Should -Be @($script:packageFiles | Sort-Object)
        foreach ($file in $script:packageFiles) {
            $source = if ($file -in @(
                    'host.json', 'profile.ps1', 'requirements.psd1'
                ) -or $file -match '^(Health|ReviewSubmission|Modules)/') { "api/$file" } else { $file }
            (Get-FileHash -LiteralPath (Join-Path $output $file)).Hash |
                Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:repositoryRoot $source)).Hash
        }
    }

    It 'refuses an existing output directory without overwriting it' {
        $output = Join-Path $TestDrive 'existing'
        New-Item -ItemType Directory -Path $output | Out-Null
        $sentinel = Join-Path $output 'sentinel'
        Set-Content -LiteralPath $sentinel -Value 'unchanged'
        { & $script:helper -RepositoryRoot $script:repositoryRoot -PackageOnly -OutputDirectory $output } |
            Should -Throw '*must not already exist*'
        (Get-Content -LiteralPath $sentinel -Raw).Trim() | Should -BeExactly 'unchanged'
    }

    It 'requires explicit publishing and development intent before any Azure preflight' {
        { & $script:helper -RepositoryRoot $script:repositoryRoot -SubscriptionId 'sub' `
                -ResourceGroupName 'group' -FunctionAppName 'app' -ConfirmDevelopment } |
            Should -Throw '*requires -Publish and -ConfirmDevelopment*'
        { & $script:helper -RepositoryRoot $script:repositoryRoot -SubscriptionId 'sub' `
                -ResourceGroupName 'group' -FunctionAppName 'app' -Publish } |
            Should -Throw '*requires -Publish and -ConfirmDevelopment*'
    }

    It 'does not create a package or contact Azure during WhatIf' {
        $output = Join-Path $TestDrive 'dry-run'
        & $script:helper -RepositoryRoot $script:repositoryRoot -SubscriptionId 'sub' `
            -ResourceGroupName 'group' -FunctionAppName 'app' -Publish -ConfirmDevelopment `
            -OutputDirectory $output -WhatIf
        Test-Path -LiteralPath $output | Should -BeFalse
    }

    It 'does not create a package during package-only WhatIf' {
        $output = Join-Path $TestDrive 'package-dry-run'
        & $script:helper -RepositoryRoot $script:repositoryRoot -PackageOnly -OutputDirectory $output -WhatIf
        Test-Path -LiteralPath $output | Should -BeFalse
    }

    It 'rejects a repository missing a required file before creating a package' {
        $output = Join-Path $TestDrive 'missing-package'
        { & $script:helper -RepositoryRoot $TestDrive -PackageOnly -OutputDirectory $output } |
            Should -Throw '*Required deployment file missing or empty*'
        Test-Path -LiteralPath $output | Should -BeFalse
    }

    It 'excludes unrelated and credential-like files even inside function folders' {
        $sourceRoot = Join-Path $TestDrive 'source'
        foreach ($file in $script:packageFiles) {
            $source = if ($file -in @(
                    'host.json', 'profile.ps1', 'requirements.psd1'
                ) -or $file -match '^(Health|ReviewSubmission|Modules)/') { "api/$file" } else { $file }
            $target = Join-Path $sourceRoot $source
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $script:repositoryRoot $source) -Destination $target
        }
        Set-Content -LiteralPath (Join-Path $sourceRoot 'api/Health/.env') -Value 'synthetic'
        Set-Content -LiteralPath (Join-Path $sourceRoot 'api/Modules/ForemanApi/secret.pfx') -Value 'synthetic'
        $output = Join-Path $TestDrive 'clean-package'
        & $script:helper -RepositoryRoot $sourceRoot -PackageOnly -OutputDirectory $output
        Test-Path -LiteralPath (Join-Path $output 'Health/.env') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $output 'Modules/ForemanApi/secret.pfx') | Should -BeFalse
    }
}

Describe 'Deployment preflight with synthetic CLI commands' {
    BeforeAll {
        function az {
            $global:LASTEXITCODE = 0
            if ($args[0] -eq 'account') { return $global:ForemanDeployAccount }
            if ($args[0] -eq 'resource') {
                return (@{
                    kind = 'functionapp,linux'
                    planId = '/synthetic/plan'
                    runtime = @{ name = 'powershell'; version = $global:ForemanDeployRuntime }
                } | ConvertTo-Json -Compress)
            }
            if ($args[0] -eq 'functionapp') { return $global:ForemanDeployTier }
            throw 'Unexpected synthetic Azure CLI call.'
        }

        function func {
            $global:LASTEXITCODE = 0
            if ($args[0] -eq '--version') { return $global:ForemanDeployCoreTools }
            if ($args[0] -eq 'azure') {
                $global:ForemanDeployPublished = @($args)
                $global:LASTEXITCODE = $global:ForemanDeployExitCode
                return
            }
            throw 'Unexpected synthetic Core Tools call.'
        }
    }

    BeforeEach {
        $global:ForemanDeployAccount = 'synthetic-subscription'
        $global:ForemanDeployRuntime = '7.6'
        $global:ForemanDeployTier = 'FlexConsumption'
        $global:ForemanDeployCoreTools = '4.0.0'
        $global:ForemanDeployExitCode = 0
        $global:ForemanDeployPublished = @()
        Mock Get-Command -ParameterFilter { $Name -in @('az', 'func') } { [pscustomobject]@{ Name = $Name } }
        $script:publishArguments = @{
            RepositoryRoot = $script:repositoryRoot
            SubscriptionId = 'synthetic-subscription'
            ResourceGroupName = 'synthetic-group'
            FunctionAppName = 'synthetic-app'
            OutputDirectory = (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
            Publish = $true
            ConfirmDevelopment = $true
            Confirm = $false
        }
    }

    AfterAll {
        Remove-Variable -Name ForemanDeployAccount, ForemanDeployRuntime, ForemanDeployTier, `
            ForemanDeployCoreTools, ForemanDeployExitCode, ForemanDeployPublished -Scope Global -ErrorAction SilentlyContinue
    }

    It 'uses the expected Core Tools command only after target checks' {
        & $script:helper @script:publishArguments
        $global:ForemanDeployPublished | Should -Be @('azure', 'functionapp', 'publish', 'synthetic-app', '--powershell')
    }

    It 'does not publish when <condition>' -ForEach @(
        @{ condition = 'Azure CLI is not authenticated'; variable = 'ForemanDeployAccount'; value = '' }
        @{ condition = 'the active subscription differs'; variable = 'ForemanDeployAccount'; value = 'other' }
        @{ condition = 'the configured worker differs'; variable = 'ForemanDeployRuntime'; value = '7.4' }
        @{ condition = 'the plan is not Flex'; variable = 'ForemanDeployTier'; value = 'Dynamic' }
        @{ condition = 'Core Tools is not v4'; variable = 'ForemanDeployCoreTools'; value = '3.0.0' }
    ) {
        Set-Variable -Name $variable -Value $value -Scope Global
        { & $script:helper @script:publishArguments } | Should -Throw
        $global:ForemanDeployPublished | Should -HaveCount 0
    }

    It 'reports a Core Tools failure instead of success' {
        $global:ForemanDeployExitCode = 17
        { & $script:helper @script:publishArguments } | Should -Throw '*publish failed with exit code 17*'
        $global:ForemanDeployPublished | Should -HaveCount 5
    }
}
