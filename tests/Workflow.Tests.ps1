#Requires -Version 7.0

BeforeAll {
    function Get-ForemanWorkflowAssessment {
        param(
            [string]$ChangeId = 'CHG001',
            [string]$AssessmentId = 'assessment-synthetic-001'
        )

        return [pscustomobject]@{
            assessmentId = $AssessmentId
            changeId = $ChangeId
            recommendation = 'ManualReviewRequired'
            evidenceStatus = 'DocumentationOnly'
            reviewDimensions = [pscustomobject]@{
                SecurityImpact = 'Concern'
                Scope = 'InsufficientInformation'
                Implementation = 'InsufficientInformation'
                Rollback = 'Concern'
                Validation = 'Concern'
                OperationalReadiness = 'InsufficientInformation'
            }
            findings = @(
                [pscustomobject]@{
                    id = 'CA-001'
                    category = 'SecurityImpact'
                    severity = 'High'
                    confidence = 'Potential'
                    sourceType = 'SubmittedEvidence'
                    description = 'The exclusion may weaken phishing-resistant authentication.'
                    requiredAction = 'Require human security review.'
                    evidenceRefs = @('change.description')
                }
            )
            requiredActions = @('Require human security review.')
            limitations = @('No tenant evidence was supplied.')
        }
    }

    function Invoke-ForemanWorkflowCommand {
        throw 'Workflow command seam should be mocked by this test.'
    }
}

Describe 'Invoke-Foreman workflow' {
    BeforeEach {
        $env:AZURE_OPENAI_ENDPOINT = 'https://synthetic.openai.azure.com'
        $env:AZURE_OPENAI_DEPLOYMENT = 'synthetic-deployment'
        $env:AZURE_OPENAI_API_VERSION = '2024-10-21'
        $env:AZURE_OPENAI_API_KEY = 'synthetic-key'
        Remove-Item Env:AZURE_OPENAI_AUTH_TOKEN -ErrorAction SilentlyContinue
    }

    AfterEach {
        Remove-Item Env:AZURE_OPENAI_ENDPOINT -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_DEPLOYMENT -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_API_VERSION -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_API_KEY -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_AUTH_TOKEN -ErrorAction SilentlyContinue
    }

    It 'runs the review and report workflow successfully' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @(
                    [pscustomobject]@{
                        finish_reason = 'stop'
                        message = [pscustomobject]@{
                            content = (Get-ForemanWorkflowAssessment | ConvertTo-Json -Depth 20 -Compress)
                        }
                    }
                )
            }
        }

        $outputDirectory = Join-Path $TestDrive 'reviews/CHG001'
        $result = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory $outputDirectory

        $result.ChangeId | Should -Be 'CHG001'
        $result.AssessmentId | Should -Be 'assessment-synthetic-001'
        $result.Recommendation | Should -Be 'ManualReviewRequired'
        $result.EvidenceStatus | Should -Be 'DocumentationOnly'
        $result.WorkflowStatus | Should -Be 'Completed'
        Test-Path -LiteralPath (Join-Path $outputDirectory 'CHG001-assessment.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $outputDirectory 'CHG001-review.md') | Should -BeTrue
    }

    It 'reports both artifacts as absent when validation fails before output paths are initialized' {
        $missingChange = Join-Path $TestDrive 'missing-before-paths.json'
        $errorRecord = $null

        try {
            & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile $missingChange
        }
        catch {
            $errorRecord = $_
        }

        $errorRecord.Exception.Message | Should -BeLike '*Change file does not exist*Artifacts: assessment=False, report=False.'
    }

    It 'reports a review runner failure with both artifacts absent' {
        Mock Invoke-ForemanWorkflowCommand {
            throw 'Synthetic review runner failure.'
        }

        $errorRecord = $null
        try {
            & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory (Join-Path $TestDrive 'runner-failure')
        }
        catch {
            $errorRecord = $_
        }

        $errorRecord.Exception.Message | Should -BeLike '*Synthetic review runner failure*Artifacts: assessment=False, report=False.'
        Should -Invoke Invoke-ForemanWorkflowCommand -Times 1 -Scope It
    }

    It 'does not overwrite existing workflow outputs or call the provider' {
        $outputDirectory = Join-Path $TestDrive 'existing'
        New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outputDirectory 'CHG001-assessment.json') -Value 'existing' -Encoding utf8
        Set-Content -LiteralPath (Join-Path $outputDirectory 'CHG001-review.md') -Value 'existing' -Encoding utf8
        Mock Invoke-RestMethod { throw 'Provider must not be called.' }

        $errorRecord = $null
        try {
            & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory $outputDirectory
        }
        catch {
            $errorRecord = $_
        }

        $errorRecord.Exception.Message | Should -BeLike '*already exists*Artifacts: assessment=True, report=True.'
        Should -Invoke Invoke-RestMethod -Times 0 -Scope It
    }

    It 'rejects missing, empty, malformed, and unsafe change input' {
        $cases = @(
            [pscustomobject]@{Name = 'missing'; Path = (Join-Path $TestDrive 'missing.json'); Content = $null; Pattern = 'does not exist'},
            [pscustomobject]@{Name = 'empty'; Path = (Join-Path $TestDrive 'empty.json'); Content = ''; Pattern = 'is empty'},
            [pscustomobject]@{Name = 'malformed'; Path = (Join-Path $TestDrive 'malformed.json'); Content = '{not-json'; Pattern = 'not valid JSON'},
            [pscustomobject]@{Name = 'unsafe'; Path = (Join-Path $TestDrive 'unsafe.json'); Content = (@{changeId = '../CHG001'} | ConvertTo-Json); Pattern = 'Unsafe changeId'}
        )
        foreach ($case in $cases) {
            if ($null -ne $case.Content) {
                Set-Content -LiteralPath $case.Path -Value $case.Content -Encoding utf8
            }
            { & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile $case.Path -OutputDirectory (Join-Path $TestDrive $case.Name) } |
                Should -Throw "*$($case.Pattern)*"
        }
    }

    It 'propagates provider failures without exposing credentials' {
        Mock Invoke-RestMethod {
            throw [System.Net.WebException]::new('401 Unauthorized synthetic-key')
        }

        $errorRecord = $null
        try {
            & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory (Join-Path $TestDrive 'provider')
        }
        catch {
            $errorRecord = $_
        }

        $errorRecord | Should -Not -BeNullOrEmpty
        $errorRecord.Exception.Message | Should -Match 'authentication failed'
        $errorRecord.Exception.Message | Should -Not -Match 'synthetic-key'
    }

    It 'preserves an identifiable provider timeout and useful CLI context' {
        Mock Invoke-RestMethod {
            throw [System.TimeoutException]::new('Synthetic timeout with synthetic-key')
        }

        $errorRecord = $null
        try {
            & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') `
                -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') `
                -OutputDirectory (Join-Path $TestDrive 'provider-timeout')
        }
        catch {
            $errorRecord = $_
        }

        $errorRecord.FullyQualifiedErrorId | Should -BeExactly 'ForemanProviderTimeout'
        $errorRecord.Exception | Should -BeOfType ([System.TimeoutException])
        $errorRecord.Exception.Message | Should -Match 'timed out.*Artifacts: assessment=False, report=False'
        $errorRecord.Exception.Message | Should -Not -Match 'synthetic-key'
    }

    It 'rejects invalid assessments before report generation' {
        Mock Invoke-RestMethod {
            $assessment = Get-ForemanWorkflowAssessment
            $assessment.PSObject.Properties.Remove('assessmentId')
            return [pscustomobject]@{
                choices = @(
                    [pscustomobject]@{
                        finish_reason = 'stop'
                        message = [pscustomobject]@{
                            content = ($assessment | ConvertTo-Json -Depth 20 -Compress)
                        }
                    }
                )
            }
        }

        { & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory (Join-Path $TestDrive 'invalid') } |
            Should -Throw '*schema validation*'
        Get-ChildItem -LiteralPath (Join-Path $TestDrive 'invalid') -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
    }

    It 'rejects a missing returned changeId without invoking the reporter' {
        Mock Invoke-ForemanWorkflowCommand {
            param([hashtable]$Arguments)
            if ($Arguments.ContainsKey('AssessmentFile')) {
                throw 'Reporter must not be called.'
            }
            $assessment = Get-ForemanWorkflowAssessment
            $assessment.PSObject.Properties.Remove('changeId')
            $assessment | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Arguments.OutputFile -Encoding utf8
            return $assessment
        }

        { & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory (Join-Path $TestDrive 'missing-returned-change-id') } |
            Should -Throw '*without a changeId*Artifacts: assessment=True, report=False.'
        Should -Invoke Invoke-ForemanWorkflowCommand -Times 1 -Scope It
    }

    It 'rejects a null returned changeId without invoking the reporter' {
        Mock Invoke-ForemanWorkflowCommand {
            param([hashtable]$Arguments)
            if ($Arguments.ContainsKey('AssessmentFile')) {
                throw 'Reporter must not be called.'
            }
            $assessment = Get-ForemanWorkflowAssessment
            $assessment.changeId = $null
            $assessment | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Arguments.OutputFile -Encoding utf8
            return $assessment
        }

        { & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory (Join-Path $TestDrive 'null-returned-change-id') } |
            Should -Throw '*without a changeId*Artifacts: assessment=True, report=False.'
        Should -Invoke Invoke-ForemanWorkflowCommand -Times 1 -Scope It
    }

    It 'rejects case-mismatched and different returned changeIds without invoking the reporter' {
        foreach ($returnedChangeId in @('chg001', 'CHG002')) {
            Mock Invoke-ForemanWorkflowCommand {
                param([hashtable]$Arguments)
                if ($Arguments.ContainsKey('AssessmentFile')) {
                    throw 'Reporter must not be called.'
                }
                $assessment = Get-ForemanWorkflowAssessment -ChangeId $returnedChangeId
                $assessment | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Arguments.OutputFile -Encoding utf8
                return $assessment
            }

            $outputDirectory = Join-Path $TestDrive $returnedChangeId
            { & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory $outputDirectory } |
                Should -Throw '*does not match submitted changeId*Artifacts: assessment=True, report=False.'
        }
        Should -Invoke Invoke-ForemanWorkflowCommand -Times 2 -Scope It
    }

    It 'completes with matching returned IDs and invokes the reporter' {
        Mock Invoke-ForemanWorkflowCommand {
            param([hashtable]$Arguments)
            if ($Arguments.ContainsKey('AssessmentFile')) {
                Set-Content -LiteralPath $Arguments.OutputFile -Value '# Synthetic report' -Encoding utf8
                return '# Synthetic report'
            }
            $assessment = Get-ForemanWorkflowAssessment
            $assessment | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Arguments.OutputFile -Encoding utf8
            return $assessment
        }

        $result = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory (Join-Path $TestDrive 'matching-ids')

        $result.ChangeId | Should -Be 'CHG001'
        $result.AssessmentId | Should -Be 'assessment-synthetic-001'
        $result.WorkflowStatus | Should -Be 'Completed'
        Should -Invoke Invoke-ForemanWorkflowCommand -Times 2 -Scope It
    }

    It 'reports partial output when report generation fails without deleting the assessment' {
        Mock Invoke-ForemanWorkflowCommand {
            param(
                [hashtable]$Arguments
            )
            if ($Arguments.ContainsKey('AssessmentFile')) {
                throw 'Synthetic report generation failure.'
            }
            $assessment = Get-ForemanWorkflowAssessment
            $assessment | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Arguments.OutputFile -Encoding utf8
            return $assessment
        }

        $outputDirectory = Join-Path $TestDrive 'partial'

        { & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory $outputDirectory } |
            Should -Throw '*Artifacts: assessment=True, report=False*'
        Test-Path -LiteralPath (Join-Path $outputDirectory 'CHG001-assessment.json') | Should -BeTrue
    }

    It 'supports paths containing spaces' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @(
                    [pscustomobject]@{
                        finish_reason = 'stop'
                        message = [pscustomobject]@{
                            content = (Get-ForemanWorkflowAssessment | ConvertTo-Json -Depth 20 -Compress)
                        }
                    }
                )
            }
        }

        $outputDirectory = Join-Path $TestDrive 'review output/CHG001'
        $result = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory $outputDirectory
        $result.AssessmentFile | Should -Be (Join-Path $outputDirectory 'CHG001-assessment.json')
    }

    It 'works when invoked from a different working directory' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @(
                    [pscustomobject]@{
                        finish_reason = 'stop'
                        message = [pscustomobject]@{
                            content = (Get-ForemanWorkflowAssessment | ConvertTo-Json -Depth 20 -Compress)
                        }
                    }
                )
            }
        }

        Push-Location $TestDrive
        try {
            $outputDirectory = Join-Path $TestDrive 'different-cwd'
            $result = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-Foreman.ps1') -ChangeFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'examples/changes/CHG001-ca-exclusion.json') -OutputDirectory $outputDirectory
            $result.WorkflowStatus | Should -Be 'Completed'
        }
        finally {
            Pop-Location
        }
    }
}
