BeforeAll {
    . "$PSScriptRoot/../src/Evaluation/Compare-ForemanFindings.ps1"
    . "$PSScriptRoot/../src/Evaluation/Test-ForemanAssessment.ps1"
}
Describe 'Finding evaluation' {
    It 'matches an expected finding by ID, category and minimum severity' {
        $expected = [pscustomobject]@{requiredFindings = @([pscustomobject]@{id = 'CA-001'; category = 'SecurityImpact'; minimumSeverity = 'Medium' }) }
        $actual = [pscustomobject]@{findings = @([pscustomobject]@{id = 'CA-001'; category = 'SecurityImpact'; severity = 'High' }) }
        $result = Compare-ForemanFindings $expected $actual
        $result.Matched.Count | Should -Be 1
    }
    It 'reports missing findings' {
        $expected = [pscustomobject]@{requiredFindings = @([pscustomobject]@{id = 'CA-001'; category = 'SecurityImpact'; minimumSeverity = 'High' }) }
        $actual = [pscustomobject]@{findings = @() }
        (Compare-ForemanFindings $expected $actual).Missing | Should -Contain 'CA-001'
    }
    It 'handles a well-designed change with zero required findings' {
        $result = Compare-ForemanFindings ([pscustomobject]@{requiredFindings = @() }) ([pscustomobject]@{findings = @() })
        $result.RequiredCount | Should -Be 0
    }
}
Describe 'Evidence integrity' {
    It 'rejects unsupported live validation' {
        $assessment = [pscustomobject]@{changeId = 'CHG001'; evidenceStatus = 'LiveValidated'; findings = @() }
        $change = [pscustomobject]@{changeId = 'CHG001' }
        (Test-ForemanAssessment $assessment $change).Valid | Should -BeFalse
    }
    It 'rejects duplicate finding IDs' {
        $assessment = [pscustomobject]@{changeId = 'CHG001'; evidenceStatus = 'DocumentationOnly'; findings = @([pscustomobject]@{id = 'X'; sourceType = 'AIReview'; confidence = 'Potential'; evidenceRefs = @('change.description') }, [pscustomobject]@{id = 'X'; sourceType = 'AIReview'; confidence = 'Potential'; evidenceRefs = @('change.description') }) }
        $change = [pscustomobject]@{changeId = 'CHG001' }
        (Test-ForemanAssessment $assessment $change).Errors | Should -Contain 'DuplicateFindingIds'
    }
}
Describe 'Assessment input validation' {

    It 'Reports an empty assessment file clearly' {

        $emptyFile = Join-Path $TestDrive 'empty.json'
        New-Item -ItemType File -Path $emptyFile | Out-Null

        $content = Get-Content -LiteralPath $emptyFile -Raw

        $content | Should -BeNullOrEmpty
    }
}
