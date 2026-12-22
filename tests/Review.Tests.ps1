#Requires -Version 7.0

BeforeAll {
    $root = Resolve-Path (Join-Path $PSScriptRoot '..')
    $runner = Join-Path $root 'src/Review/Invoke-ForemanReview.ps1'
    $changeFile = Join-Path $root 'examples/changes/CHG001-ca-exclusion.json'

    function New-ForemanAssessment {
        param(
            [string]$ChangeId = 'CHG001',
            [string]$EvidenceStatus = 'DocumentationOnly'
        )

        return [pscustomobject]@{
            assessmentId = 'assessment-synthetic-001'
            changeId = $ChangeId
            recommendation = 'ManualReviewRequired'
            evidenceStatus = $EvidenceStatus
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
                    description = 'The submitted change proposes an authentication exclusion.'
                    requiredAction = 'Require human security review.'
                    evidenceRefs = @('change.description', 'change.implementationPlan[1]')
                }
            )
            requiredActions = @('Require human security review.')
            limitations = @('No tenant evidence was supplied.')
        }
    }

    function Save-ForemanMockAssessment {
        param(
            [Parameter(Mandatory)][object]$Assessment
        )
        return [pscustomobject]@{
            choices = @(
                [pscustomobject]@{
                    finish_reason = 'stop'
                    message = [pscustomobject]@{
                        content = ($Assessment | ConvertTo-Json -Depth 20 -Compress)
                    }
                }
            )
        }
    }
}

Describe 'Invoke-ForemanReview' {
    BeforeEach {
        $env:AZURE_OPENAI_ENDPOINT = 'https://synthetic.openai.azure.com'
        $env:AZURE_OPENAI_DEPLOYMENT = 'synthetic-deployment'
        $env:AZURE_OPENAI_API_VERSION = '2024-10-21'
        $env:AZURE_OPENAI_API_KEY = 'synthetic-key'
        Remove-Item Env:AZURE_OPENAI_AUTH_TOKEN -ErrorAction SilentlyContinue
        $script:mockAssessment = New-ForemanAssessment
    }

    AfterEach {
        Remove-Item Env:AZURE_OPENAI_ENDPOINT -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_DEPLOYMENT -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_API_VERSION -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_API_KEY -ErrorAction SilentlyContinue
        Remove-Item Env:AZURE_OPENAI_AUTH_TOKEN -ErrorAction SilentlyContinue
    }

    It 'returns and saves a successful assessment' {
        Mock Invoke-RestMethod {
            $assessment = New-ForemanAssessment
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

        $outputFile = Join-Path $TestDrive 'CHG001-actual.json'
        $result = & $runner -ChangeFile $changeFile -OutputFile $outputFile

        $result.changeId | Should -Be 'CHG001'
        Test-Path -LiteralPath $outputFile | Should -BeTrue
    }

    It 'reports missing authentication configuration' {
        Remove-Item Env:AZURE_OPENAI_API_KEY -ErrorAction SilentlyContinue

        $outputFile = Join-Path $TestDrive 'missing-auth.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*Missing authentication*'
    }

    It 'reports authentication failure from HTTP 401' {
        Mock Invoke-RestMethod {
            throw [System.Net.WebException]::new('401 Unauthorized')
        }

        $outputFile = Join-Path $TestDrive 'auth-failure.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*authentication failed*'
    }

    It 'reports HTTP errors' {
        Mock Invoke-RestMethod {
            throw [System.Net.WebException]::new('503 Service unavailable')
        }

        $outputFile = Join-Path $TestDrive 'http-error.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*server error*'
    }

    It 'reports timeouts' {
        Mock Invoke-RestMethod {
            throw [System.TimeoutException]::new('The operation timed out')
        }

        $outputFile = Join-Path $TestDrive 'timeout.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile -TimeoutSeconds 5 } |
            Should -Throw '*timed out*'
    }

    It 'rejects an empty response' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{choices = @()}
        }

        $outputFile = Join-Path $TestDrive 'empty.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*empty response*'
    }

    It 'rejects malformed assessment JSON' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @(
                    [pscustomobject]@{
                        finish_reason = 'stop'
                        message = [pscustomobject]@{content = '{not-json'}
                    }
                )
            }
        }

        $outputFile = Join-Path $TestDrive 'malformed.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*malformed JSON*'
    }

    It 'rejects a response truncated by the token limit' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @([pscustomobject]@{
                    finish_reason = 'length'
                    message = [pscustomobject]@{content = '{"not":"parsed"}'}
                })
            }
        }
        { & $runner -ChangeFile $changeFile -OutputFile (Join-Path $TestDrive 'finish-length.json') } |
            Should -Throw '*token limit*'
    }

    It 'rejects a response stopped by content filtering' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @([pscustomobject]@{
                    finish_reason = 'content_filter'
                    message = [pscustomobject]@{content = '{"not":"parsed"}'}
                })
            }
        }
        { & $runner -ChangeFile $changeFile -OutputFile (Join-Path $TestDrive 'finish-filter.json') } |
            Should -Throw '*content filtering*'
    }

    It 'rejects unexpected, missing, and null finish reasons' {
        foreach ($finishReason in @('unexpected', $null, '')) {
            if ($finishReason -eq 'unexpected') {
                Mock Invoke-RestMethod {
                    return [pscustomobject]@{
                        choices = @([pscustomobject]@{
                            finish_reason = 'unexpected'
                            message = [pscustomobject]@{content = '{"not":"parsed"}'}
                        })
                    }
                }
                $pattern = '*unexpected finish_reason*'
            }
            elseif ($null -eq $finishReason) {
                Mock Invoke-RestMethod {
                    return [pscustomobject]@{
                        choices = @([pscustomobject]@{
                            finish_reason = $null
                            message = [pscustomobject]@{content = '{"not":"parsed"}'}
                        })
                    }
                }
                $pattern = '*missing finish_reason*'
            }
            else {
                Mock Invoke-RestMethod {
                    return [pscustomobject]@{
                        choices = @([pscustomobject]@{
                            finish_reason = ''
                            message = [pscustomobject]@{content = '{"not":"parsed"}'}
                        })
                    }
                }
                $pattern = '*missing finish_reason*'
            }

            { & $runner -ChangeFile $changeFile -OutputFile (Join-Path $TestDrive "finish-$([guid]::NewGuid()).json") } |
                Should -Throw $pattern
        }
    }

    It 'rejects an explicit model refusal before parsing' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @(
                    [pscustomobject]@{
                        finish_reason = 'stop'
                        message = [pscustomobject]@{
                            refusal = 'synthetic refusal detail'
                            content = '{"not":"parsed"}'
                        }
                    }
                )
            }
        }

        $outputFile = Join-Path $TestDrive 'refusal.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*refused*'
        Test-Path -LiteralPath $outputFile | Should -BeFalse
    }

    It 'accepts a normal response with an empty refusal property' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @([pscustomobject]@{
                    finish_reason = 'stop'
                    message = [pscustomobject]@{
                        refusal = ''
                        content = (New-ForemanAssessment | ConvertTo-Json -Depth 20 -Compress)
                    }
                })
            }
        }
        $result = & $runner -ChangeFile $changeFile -OutputFile (Join-Path $TestDrive 'empty-refusal.json')
        $result.changeId | Should -Be 'CHG001'
    }

    It 'accepts a normal response with a null refusal property' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @([pscustomobject]@{
                    finish_reason = 'stop'
                    message = [pscustomobject]@{
                        refusal = $null
                        content = (New-ForemanAssessment | ConvertTo-Json -Depth 20 -Compress)
                    }
                })
            }
        }
        $result = & $runner -ChangeFile $changeFile -OutputFile (Join-Path $TestDrive 'null-refusal.json')
        $result.changeId | Should -Be 'CHG001'
    }

    It 'rejects schema-invalid assessments' {
        Mock Invoke-RestMethod {
            $invalid = New-ForemanAssessment
            $invalid.PSObject.Properties.Remove('assessmentId')
            return Save-ForemanMockAssessment -Assessment $invalid
        }

        $outputFile = Join-Path $TestDrive 'schema-invalid.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*schema validation*'
    }

    It 'rejects an incorrect changeId' {
        Mock Invoke-RestMethod {
            return Save-ForemanMockAssessment -Assessment (New-ForemanAssessment -ChangeId 'CHG999')
        }

        $outputFile = Join-Path $TestDrive 'wrong-change.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw "*does not match*"
    }

    It 'rejects a case-different changeId' {
        Mock Invoke-RestMethod {
            return Save-ForemanMockAssessment -Assessment (New-ForemanAssessment -ChangeId 'chg001')
        }

        $outputFile = Join-Path $TestDrive 'case-change.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw "*does not match*"
    }

    It 'rejects duplicate finding IDs' {
        Mock Invoke-RestMethod {
            $assessment = New-ForemanAssessment
            $assessment.findings += $assessment.findings[0].PSObject.Copy()
            return Save-ForemanMockAssessment -Assessment $assessment
        }

        $outputFile = Join-Path $TestDrive 'duplicate-finding.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*DuplicateFindingIds*'
    }

    It 'rejects unsupported technical analysis findings' {
        Mock Invoke-RestMethod {
            $assessment = New-ForemanAssessment
            $assessment.findings[0].sourceType = 'TechnicalAnalysis'
            return Save-ForemanMockAssessment -Assessment $assessment
        }

        $outputFile = Join-Path $TestDrive 'technical-analysis.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*UnsupportedTechnicalSource*'
    }

    It 'rejects invalid evidence references' {
        Mock Invoke-RestMethod {
            $assessment = New-ForemanAssessment
            $assessment.findings[0].evidenceRefs = @('tenant.fabricatedProperty')
            return Save-ForemanMockAssessment -Assessment $assessment
        }

        $outputFile = Join-Path $TestDrive 'invalid-evidence-reference.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*UnsupportedEvidenceReference*'
    }

    It 'rejects unsupported evidence statuses' {
        foreach ($status in @('LiveValidated', 'SnapshotValidated')) {
            Mock Invoke-RestMethod {
                return Save-ForemanMockAssessment -Assessment (
                    New-ForemanAssessment -EvidenceStatus $status
                )
            }

            $outputFile = Join-Path $TestDrive "$status.json"
            { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
                Should -Throw "*UnsupportedEvidenceStatus*"
        }
    }

    It 'reports missing deployment configuration' {
        Remove-Item Env:AZURE_OPENAI_DEPLOYMENT -ErrorAction SilentlyContinue

        $outputFile = Join-Path $TestDrive 'missing-deployment.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*AZURE_OPENAI_DEPLOYMENT*'
    }

    It 'reports missing AI message content' {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{
                choices = @([pscustomobject]@{
                    finish_reason = 'stop'
                    message = [pscustomobject]@{}
                })
            }
        }

        $outputFile = Join-Path $TestDrive 'missing-content.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*missing AI message content*'
    }

    It 'uses bearer-token authentication' {
        Remove-Item Env:AZURE_OPENAI_API_KEY -ErrorAction SilentlyContinue
        $env:AZURE_OPENAI_AUTH_TOKEN = 'synthetic-bearer-token'

        Mock Invoke-RestMethod {
            param($Headers)
            $Headers.Authorization | Should -Be 'Bearer synthetic-bearer-token'
            $Headers.ContainsKey('api-key') | Should -BeFalse
            return Save-ForemanMockAssessment -Assessment (New-ForemanAssessment)
        }

        $outputFile = Join-Path $TestDrive 'bearer-auth.json'
        $result = & $runner -ChangeFile $changeFile -OutputFile $outputFile
        $result.changeId | Should -Be 'CHG001'
    }

    It 'reports HTTP 403, 429 and 5xx failures' {
        foreach ($errorText in @('403 Forbidden', '429 Too Many Requests', '503 Service unavailable')) {
            Mock Invoke-RestMethod {
                throw [System.Net.WebException]::new($errorText)
            }

            $outputFile = Join-Path $TestDrive ($errorText.Replace(' ', '-') + '.json')
            if ($errorText.StartsWith('403')) {
                { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
                    Should -Throw '*authorization failed*'
            }
            elseif ($errorText.StartsWith('429')) {
                { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
                    Should -Throw '*rate limit*'
            }
            else {
                { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
                    Should -Throw '*server error*'
            }
        }
    }

    It 'reports request cancellation' {
        Mock Invoke-RestMethod {
            throw [System.OperationCanceledException]::new('The request was cancelled')
        }

        $outputFile = Join-Path $TestDrive 'cancelled.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*cancelled*'
    }

    It 'does not overwrite an existing output file' {
        $outputFile = Join-Path $TestDrive 'existing-output.json'
        Set-Content -LiteralPath $outputFile -Value 'existing' -Encoding utf8

        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*already exists*'
    }

    It 'reports missing endpoint configuration' {
        Remove-Item Env:AZURE_OPENAI_ENDPOINT -ErrorAction SilentlyContinue

        $outputFile = Join-Path $TestDrive 'missing-endpoint.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*AZURE_OPENAI_ENDPOINT*'
    }

    It 'validates the Azure OpenAI endpoint before sending a request' {
        foreach ($endpoint in @(
                'http://synthetic.openai.azure.com',
                'not-a-uri',
                'https://user:password@synthetic.openai.azure.com',
                'https://synthetic.openai.azure.com?secret=value',
                'https://synthetic.openai.azure.com/#fragment',
                'https://synthetic.openai.azure.com/unexpected',
                'https://localhost',
                'https://127.0.0.1',
                'https://synthetic.openai.azure.com.evil.example',
                'https://synthetic.openai.azure.com:8443'
            )) {
            $env:AZURE_OPENAI_ENDPOINT = $endpoint
            Mock Invoke-RestMethod { throw 'The request must not be sent.' }

            $outputFile = Join-Path $TestDrive ("endpoint-$([guid]::NewGuid()).json")
            { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
                Should -Throw '*endpoint*'
            Should -Invoke Invoke-RestMethod -Times 0 -Scope It
        }
    }

    It 'accepts a valid Azure OpenAI resource endpoint' {
        $env:AZURE_OPENAI_ENDPOINT = 'https://synthetic-resource.openai.azure.com/'
        Mock Invoke-RestMethod {
            return Save-ForemanMockAssessment -Assessment (New-ForemanAssessment)
        }

        $outputFile = Join-Path $TestDrive 'valid-endpoint.json'
        $result = & $runner -ChangeFile $changeFile -OutputFile $outputFile
        $result.changeId | Should -Be 'CHG001'
    }

    It 'rejects findings without evidence references' {
        Mock Invoke-RestMethod {
            $assessment = New-ForemanAssessment
            $assessment.findings[0].evidenceRefs = @()
            return Save-ForemanMockAssessment -Assessment $assessment
        }

        $outputFile = Join-Path $TestDrive 'missing-evidence.json'
        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*NoEvidenceReference*'
    }

    It 'rejects empty and whitespace-only change IDs' {
        foreach ($changeId in @('', '   ')) {
            $unsafeChange = [pscustomobject]@{
                changeId = $changeId
                workload = 'Microsoft Entra ID'
                changeType = 'ConditionalAccess'
                operation = 'AddGroupExclusion'
                description = 'Synthetic change'
                justification = 'Synthetic'
                implementationPlan = @('Synthetic step')
                rollbackPlan = @('Synthetic rollback')
                validationPlan = @('Synthetic validation')
            }
            $unsafeFile = Join-Path $TestDrive ("unsafe-empty-$([guid]::NewGuid()).json")
            $unsafeChange | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $unsafeFile -Encoding utf8
            $outputFile = Join-Path $TestDrive 'unsafe-empty-output.json'
            { & $runner -ChangeFile $unsafeFile -OutputFile $outputFile } |
                Should -Throw '*changeId*'
        }
    }

    It 'rejects traversal, separators, and absolute change identifiers' {
        foreach ($changeId in @('../CHG001', '..\CHG001', 'CHG/001', 'CHG\001', '/tmp/CHG001', 'C:\tmp\CHG001')) {
            $unsafeChange = Get-Content -LiteralPath $changeFile -Raw | ConvertFrom-Json
            $unsafeChange.changeId = $changeId
            $unsafeFile = Join-Path $TestDrive ("unsafe-$([guid]::NewGuid()).json")
            $unsafeChange | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $unsafeFile -Encoding utf8
            $outputFile = Join-Path $TestDrive 'unsafe-output.json'
            { & $runner -ChangeFile $unsafeFile -OutputFile $outputFile } |
                Should -Throw '*Unsafe changeId*'
        }
    }

    It 'accepts CHG001 as a valid default change identifier' {
        Mock Invoke-RestMethod {
            return Save-ForemanMockAssessment -Assessment (New-ForemanAssessment)
        }

        $isolatedRoot = Join-Path $TestDrive 'default-output-test'
        foreach ($relativePath in @(
                'src/Review/Invoke-ForemanReview.ps1',
                'src/Evaluation/Test-ForemanAssessment.ps1',
                'src/Evaluation/validate_schema.py',
                'schemas/change-request.schema.json',
                'schemas/change-assessment.schema.json',
                'agent/instructions.md',
                'policies/change-review.md'
            )) {
            $destination = Join-Path $isolatedRoot $relativePath
            $directory = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
                New-Item -ItemType Directory -Path $directory -Force | Out-Null
            }
            Copy-Item -LiteralPath (Join-Path $root $relativePath) -Destination $destination
        }

        $isolatedRunner = Join-Path $isolatedRoot 'src/Review/Invoke-ForemanReview.ps1'
        $defaultOutput = Join-Path $isolatedRoot 'local/actual-results/CHG001-actual.json'
        $result = & $isolatedRunner -ChangeFile $changeFile
        $result.changeId | Should -Be 'CHG001'
        Test-Path -LiteralPath $defaultOutput -PathType Leaf | Should -BeTrue
    }

    It 'rejects empty and malformed change files' {
        $emptyFile = Join-Path $TestDrive 'empty-change.json'
        Set-Content -LiteralPath $emptyFile -Value '' -Encoding utf8
        { & $runner -ChangeFile $emptyFile -OutputFile (Join-Path $TestDrive 'empty-output.json') } |
            Should -Throw '*empty*'

        $malformedFile = Join-Path $TestDrive 'malformed-change.json'
        Set-Content -LiteralPath $malformedFile -Value '{not-json' -Encoding utf8
        { & $runner -ChangeFile $malformedFile -OutputFile (Join-Path $TestDrive 'malformed-output.json') } |
            Should -Throw '*not valid JSON*'
    }

    It 'reports output write failures' {
        Mock Invoke-RestMethod {
            return Save-ForemanMockAssessment -Assessment (New-ForemanAssessment)
        }

        $blocker = Join-Path $TestDrive 'not-a-directory'
        Set-Content -LiteralPath $blocker -Value 'file-parent' -Encoding utf8
        $outputFile = Join-Path $blocker 'write-failure.json'

        { & $runner -ChangeFile $changeFile -OutputFile $outputFile } |
            Should -Throw '*Failed to write assessment output*'
    }

    It 'rejects a missing change file' {
        $missingFile = Join-Path $TestDrive 'missing-change.json'
        $outputFile = Join-Path $TestDrive 'missing-change-output.json'
        { & $runner -ChangeFile $missingFile -OutputFile $outputFile } |
            Should -Throw '*does not exist*'
    }
}
