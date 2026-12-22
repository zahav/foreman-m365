#Requires -Version 7.0

BeforeAll {
    $root = Resolve-Path (Join-Path $PSScriptRoot '..')
    $reporter = Join-Path $root 'src/Reporting/ConvertTo-ForemanReport.ps1'

    function New-ForemanReportChange {
        return [pscustomobject]@{
            changeId = 'CHG001'
            title = 'Conditional Access exclusion review'
            workload = 'Microsoft Entra ID'
            changeType = 'ConditionalAccess'
            operation = 'AddGroupExclusion'
            submittedRisk = 'Low'
            description = 'Exclude Service Desk from a Conditional Access policy.'
            justification = 'Reduce authentication-related support incidents.'
            implementationPlan = @('Open the policy.', 'Add the exclusion.', 'Save the policy.')
            rollbackPlan = @('Remove the exclusion.')
            validationPlan = @('Confirm representative sign-in behavior.')
        }
    }

    function New-ForemanReportAssessment {
        param([switch]$ZeroFindings)

        $findings = @()
        if (-not $ZeroFindings) {
            $findings = @(
                [pscustomobject]@{
                    id = 'CA-001'
                    category = 'SecurityImpact'
                    severity = 'High'
                    confidence = 'Potential'
                    sourceType = 'SubmittedEvidence'
                    description = 'The exclusion may weaken phishing-resistant authentication.'
                    requiredAction = 'Require human security review.'
                    evidenceRefs = @('change.description', 'change.implementationPlan[1]')
                }
            )
        }

        return [pscustomobject]@{
            assessmentId = 'assessment-synthetic-001'
            changeId = 'CHG001'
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
            findings = $findings
            requiredActions = @('Require human security review.')
            limitations = @('No tenant evidence was supplied.')
        }
    }

    function Save-ForemanReportFixture {
        param(
            [Parameter(Mandatory)][string]$Path,
            [Parameter(Mandatory)][object]$Value
        )

        $Value | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Path -Encoding utf8
    }

    function New-ForemanReportFixtureFiles {
        param([switch]$ZeroFindings)

        $changePath = Join-Path $TestDrive 'change.json'
        $assessmentPath = Join-Path $TestDrive 'assessment.json'
        Save-ForemanReportFixture -Path $changePath -Value (New-ForemanReportChange)
        Save-ForemanReportFixture -Path $assessmentPath -Value (
            New-ForemanReportAssessment -ZeroFindings:$ZeroFindings
        )
        return [pscustomobject]@{
            Change = $changePath
            Assessment = $assessmentPath
        }
    }

    function Invoke-ForemanReport {
        param(
            [Parameter(Mandatory)][string]$Change,
            [Parameter(Mandatory)][string]$Assessment,
            [string]$Output
        )

        if ($PSBoundParameters.ContainsKey('Output')) {
            return & $reporter -ChangeFile $Change -AssessmentFile $Assessment -OutputFile $Output
        }
        return & $reporter -ChangeFile $Change -AssessmentFile $Assessment
    }

    function New-ForemanFakePython {
        param(
            [Parameter(Mandatory)][string]$Directory,
            [Parameter(Mandatory)][ValidateSet('UnexpectedExit', 'MalformedOutput')][string]$Mode
        )

        New-Item -ItemType Directory -Path $Directory -Force | Out-Null
        if ($IsWindows) {
            $path = Join-Path $Directory 'python3.cmd'
            if ($Mode -eq 'UnexpectedExit') {
                Set-Content -LiteralPath $path -Value "@echo off`r`nexit /b 7`r`n" -Encoding ascii
            }
            else {
                Set-Content -LiteralPath $path -Value "@echo off`r`necho not-json`r`nexit /b 0`r`n" -Encoding ascii
            }
        }
        else {
            $path = Join-Path $Directory 'python3'
            if ($Mode -eq 'UnexpectedExit') {
                Set-Content -LiteralPath $path -Value "#!/bin/sh`nexit 7`n" -Encoding ascii
            }
            else {
                Set-Content -LiteralPath $path -Value "#!/bin/sh`necho not-json`nexit 0`n" -Encoding ascii
            }
            & chmod +x $path
        }
        return $path
    }
}

Describe 'ConvertTo-ForemanReport' {
    It 'produces Markdown for a valid assessment' {
        $files = New-ForemanReportFixtureFiles

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match '# Foreman-M365 Change Assurance Report'
        $report | Should -Match 'CHG001'
    }

    It 'includes all six review dimensions' {
        $files = New-ForemanReportFixtureFiles
        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        foreach ($label in @(
                'Security impact',
                'Scope and dependencies',
                'Implementation quality',
                'Rollback readiness',
                'Validation adequacy',
                'Operational readiness'
            )) {
                $escapedLabel = [regex]::Escape($label)
                $report | Should -Match $escapedLabel
        }
    }

    It 'retains finding severity and other classifications' {
        $files = New-ForemanReportFixtureFiles
        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match '\*\*Severity:\*\* High'
        $report | Should -Match '\*\*Confidence:\*\* Potential'
        $report | Should -Match '\*\*Source classification:\*\* SubmittedEvidence'
    }

    It 'includes required actions' {
        $files = New-ForemanReportFixtureFiles
        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match 'Require human security review'
    }

    It 'includes evidence references and limitations' {
        $files = New-ForemanReportFixtureFiles
        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match '(?m)^  - `change\.description`$'
        $report | Should -Match '(?m)^  - `change\.implementationPlan\[1\]`$'
        ([regex]::Matches($report, '(?m)^  - `change\.description`$')).Count | Should -Be 2
        $report | Should -Match 'No tenant evidence was supplied'
    }

    It 'preserves ordinary punctuation and readable identifiers' {
        $files = New-ForemanReportFixtureFiles
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].description = 'CHG001 / CA-001: Review v0.2.0. Path /tenant/policy.'
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match 'CHG001 / CA-001: Review v0\.2\.0\. Path /tenant/policy\.'
    }

    It 'neutralizes terminal controls and line breaks in assessment, finding, and change identifiers' {
        $files = New-ForemanReportFixtureFiles
        $escape = [char]27
        $change = New-ForemanReportChange
        $change.changeId = "CHG001$escape[31m`r`nInjected"
        $assessment = New-ForemanReportAssessment
        $assessment.changeId = $change.changeId
        $assessment.assessmentId = "assessment$escape[2J`nInjected"
        $assessment.findings[0].id = "CA$escape[31m-001`rInjected"
        Save-ForemanReportFixture -Path $files.Change -Value $change
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        $normalized = $report.Replace("`r`n", "`n")

        [regex]::IsMatch($normalized, '[\x00-\x09\x0B-\x1F\x7F-\x9F]') | Should -BeFalse
        $report.Contains('- **Change ID:** CHG001\[31m Injected') | Should -BeTrue
        $report.Contains('- **Assessment ID:** assessment\[2J Injected') | Should -BeTrue
        $report.Contains('### Finding CA\[31m-001 Injected') | Should -BeTrue
        $report.Contains('<br>Injected') | Should -BeFalse
    }

    It 'removes unsafe C0, DEL, and C1 controls from text while preserving legitimate line breaks' {
        $files = New-ForemanReportFixtureFiles
        $unsafeControls = -join (@((0..9) + (11..12) + (14..31) + (127..159)) | ForEach-Object { [char]$_ })
        $change = New-ForemanReportChange
        $change.title = "Title${unsafeControls}End"
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].description = "First${unsafeControls}part`r`nSecond`nThird`rFourth"
        $assessment.findings[0].requiredAction = "Finding${unsafeControls}action"
        $assessment.requiredActions = @("Required${unsafeControls}action")
        $assessment.limitations = @("Limit${unsafeControls}end")
        Save-ForemanReportFixture -Path $files.Change -Value $change
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment
        $originalChange = [System.IO.File]::ReadAllText($files.Change)
        $originalAssessment = [System.IO.File]::ReadAllText($files.Assessment)
        $output = Join-Path $TestDrive 'sanitized-report.md'

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment -Output $output
        $savedReport = [System.IO.File]::ReadAllText($output)
        $normalized = $report.Replace("`r`n", "`n")

        [regex]::IsMatch($normalized, '[\x00-\x09\x0B-\x1F\x7F-\x9F]') | Should -BeFalse
        $report.Contains('TitleEnd') | Should -BeTrue
        $report.Contains('Firstpart<br>Second<br>Third<br>Fourth') | Should -BeTrue
        $report.Contains('Findingaction') | Should -BeTrue
        $report.Contains('Requiredaction') | Should -BeTrue
        $report.Contains('Limitend') | Should -BeTrue
        ($savedReport -ceq $report) | Should -BeTrue
        ([System.IO.File]::ReadAllText($files.Change) -ceq $originalChange) | Should -BeTrue
        ([System.IO.File]::ReadAllText($files.Assessment) -ceq $originalAssessment) | Should -BeTrue
    }

    It 'escapes Markdown and autolinks after removing embedded controls' {
        $files = New-ForemanReportFixtureFiles
        $escape = [char]27
        $backspace = [char]8
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].description = "ww${escape}w.example.com reviewer${backspace}@example.com <scr${escape}ipt> # heading"
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report.Contains('www&#46;example.com') | Should -BeTrue
        $report.Contains('reviewer&#64;example.com') | Should -BeTrue
        $report.Contains('&lt;script&gt; \# heading') | Should -BeTrue
        $report.Contains([string]$escape) | Should -BeFalse
        $report.Contains([string]$backspace) | Should -BeFalse
    }

    It 'neutralizes bare URLs and email autolinks in findings and actions' {
        $files = New-ForemanReportFixtureFiles
        $payload = 'www.example.com WWW.example.com reviewer@example.com https://example.com http://example.com ftp://example.com'
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].description = $payload
        $assessment.findings[0].requiredAction = "Review $payload"
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Not -Match '(?i)(?<![A-Za-z0-9])www\.[A-Za-z]'
        $report | Should -Not -Match '(?i)\b[A-Z0-9._%+\-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b'
        $report | Should -Not -Match '(?i)\b(?:https?|ftp)://'
        $report | Should -Match 'www&#46;example\.com'
        $report | Should -Match 'WWW&#46;example\.com'
        $report | Should -Match 'reviewer&#64;example\.com'
        $report | Should -Match 'https&#58;&#47;&#47;example\.com'
    }

    It 'does not double-encode existing HTML entities' {
        $files = New-ForemanReportFixtureFiles
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].description = '&amp; &lt;tag&gt; &#35; &#x23;'
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match '&amp; &lt;tag&gt; &#35; &#x23;'
        $report | Should -Not -Match '&amp;amp;|&amp;lt;|&\\#35;'
    }

    It 'rejects URL-like evidence references before rendering' {
        $files = New-ForemanReportFixtureFiles
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].evidenceRefs = @('https://example.com')
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*UnsupportedEvidenceReference*'
    }

    It 'handles assessments with zero findings' {
        $files = New-ForemanReportFixtureFiles -ZeroFindings
        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Match 'No findings were reported by the assessment'
    }

    It 'rejects a missing change file' {
        $files = New-ForemanReportFixtureFiles

        {
            Invoke-ForemanReport `
                -Change (Join-Path $TestDrive 'missing-change.json') `
                -Assessment $files.Assessment
        } | Should -Throw '*Change request file does not exist*'
    }

    It 'rejects a missing assessment file' {
        $files = New-ForemanReportFixtureFiles

        {
            Invoke-ForemanReport `
                -Change $files.Change `
                -Assessment (Join-Path $TestDrive 'missing-assessment.json')
        } | Should -Throw '*Assessment file does not exist*'
    }

    It 'rejects empty input files' {
        $files = New-ForemanReportFixtureFiles
        Set-Content -LiteralPath $files.Change -Value '' -Encoding utf8
        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*Change request file is empty*'

        Set-Content -LiteralPath $files.Change -Value (New-ForemanReportChange | ConvertTo-Json -Depth 20) -Encoding utf8
        Set-Content -LiteralPath $files.Assessment -Value '' -Encoding utf8
        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*Assessment file is empty*'
    }

    It 'rejects malformed JSON' {
        $files = New-ForemanReportFixtureFiles
        Set-Content -LiteralPath $files.Assessment -Value '{not-json' -Encoding utf8

        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*Assessment file is not valid JSON*'
    }

    It 'rejects schema-invalid assessments' {
        $files = New-ForemanReportFixtureFiles
        $invalid = New-ForemanReportAssessment
        $invalid.PSObject.Properties.Remove('assessmentId')
        Save-ForemanReportFixture -Path $files.Assessment -Value $invalid

        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*Assessment failed schema validation*'
    }

    It 'rejects case-mismatched change IDs' {
        $files = New-ForemanReportFixtureFiles
        $assessment = New-ForemanReportAssessment
        $assessment.changeId = 'chg001'
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*does not match*'
    }

    It 'rejects evidence-integrity failures' {
        $files = New-ForemanReportFixtureFiles
        $assessment = New-ForemanReportAssessment
        $assessment.evidenceStatus = 'LiveValidated'
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        } | Should -Throw '*evidence-integrity validation*'
    }

    It 'escapes Markdown and HTML injection in input content' {
        $files = New-ForemanReportFixtureFiles
        $change = New-ForemanReportChange
        $change.title = '# Injected heading'
        $assessment = New-ForemanReportAssessment
        $assessment.findings[0].description = @'
# Injected heading
| injected | table |
[link](https://evil.example) ![image](https://evil.example/image.png)
<script>alert(1)</script> `inline` ```fence``` \path
'@
        Save-ForemanReportFixture -Path $files.Change -Value $change
        Save-ForemanReportFixture -Path $files.Assessment -Value $assessment

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Not -Match '(?m)^# Injected heading'
        $report | Should -Not -Match '\[link\]\(https://evil\.example\)'
        $report | Should -Not -Match '!\[image\]\(https://evil\.example/image\.png\)'
        $report | Should -Not -Match '\| injected \| table \|'
        $report | Should -Not -Match '<script>'
        $report | Should -Match '\\#'
        $report | Should -Match '&lt;script&gt;'
        $report | Should -Match '<br>'
        $escapedBacktick = [regex]::Escape('\`')
        $report | Should -Match $escapedBacktick
        $report | Should -Match '\\\\path'
    }

    It 'handles empty and null optional content' {
        $files = New-ForemanReportFixtureFiles -ZeroFindings
        $change = New-ForemanReportChange
        $change.title = $null
        Save-ForemanReportFixture -Path $files.Change -Value $change

        $report = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $report | Should -Not -Match 'Change title'
        $report | Should -Match 'Available evidence references:\*\* None reported'
    }

    It 'rejects an unexpected schema validator exit code' {
        $files = New-ForemanReportFixtureFiles
        $fakeDirectory = Join-Path $TestDrive 'fake-python-unexpected'
        New-ForemanFakePython -Directory $fakeDirectory -Mode UnexpectedExit | Out-Null
        $oldPath = $env:PATH
        try {
            $env:PATH = "$fakeDirectory$([System.IO.Path]::PathSeparator)$oldPath"
            {
                Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
            } | Should -Throw '*exited unexpectedly with code 7*'
        }
        finally {
            $env:PATH = $oldPath
        }
    }

    It 'rejects malformed schema validator output' {
        $files = New-ForemanReportFixtureFiles
        $fakeDirectory = Join-Path $TestDrive 'fake-python-malformed'
        New-ForemanFakePython -Directory $fakeDirectory -Mode MalformedOutput | Out-Null
        $oldPath = $env:PATH
        try {
            $env:PATH = "$fakeDirectory$([System.IO.Path]::PathSeparator)$oldPath"
            {
                Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
            } | Should -Throw '*schema validator returned invalid output*'
        }
        finally {
            $env:PATH = $oldPath
        }
    }

    It 'does not overwrite an existing report' {
        $files = New-ForemanReportFixtureFiles
        $output = Join-Path $TestDrive 'report.md'
        Set-Content -LiteralPath $output -Value 'existing report' -Encoding utf8

        {
            Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment -Output $output
        } | Should -Throw '*already exists*'
        Get-Content -LiteralPath $output -Raw | Should -Be "existing report$([Environment]::NewLine)"
    }

    It 'reports output write failures' {
        $files = New-ForemanReportFixtureFiles
        $blocker = Join-Path $TestDrive 'not-a-directory'
        Set-Content -LiteralPath $blocker -Value 'file-parent' -Encoding utf8

        {
            Invoke-ForemanReport `
                -Change $files.Change `
                -Assessment $files.Assessment `
                -Output (Join-Path $blocker 'report.md')
        } | Should -Throw '*Failed to write report output*'
    }

    It 'produces identical Markdown for identical inputs' {
        $files = New-ForemanReportFixtureFiles

        $first = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment
        $second = Invoke-ForemanReport -Change $files.Change -Assessment $files.Assessment

        $second | Should -Be $first
    }
}
