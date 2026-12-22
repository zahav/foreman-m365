function Test-ForemanAssessment {
    [CmdletBinding()]param([Parameter(Mandatory)]$Assessment, [Parameter(Mandatory)]$Change)
    $errors = @(); $warnings = @()
    if ($Assessment.changeId -cne $Change.changeId) { $errors += 'ChangeIdMismatch' }
    if ($Assessment.evidenceStatus -notin @('DocumentationOnly', 'Incomplete')) { $errors += 'UnsupportedEvidenceStatus' }
    $ids = @($Assessment.findings | ForEach-Object { $_.id })
    if (@($ids | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique).Count -ne $ids.Count) { $errors += 'DuplicateFindingIds' }
    foreach ($f in @($Assessment.findings)) {
        if ($f.sourceType -eq 'TechnicalAnalysis') { $errors += "UnsupportedTechnicalSource:$($f.id)" }
        if ($f.confidence -eq 'Verified' -and $f.sourceType -eq 'AIReview') { $errors += "ReviewVerifiedClaim:$($f.id)" }
        foreach ($r in @($f.evidenceRefs)) {
            if ($r -notmatch '^change\.(changeId|workload|changeType|operation|submittedRisk|priority|description|justification|implementationPlan|rollbackPlan|validationPlan)(\[\d+\])?$') { $errors += "UnsupportedEvidenceReference:$r" }
        }
        if (@($f.evidenceRefs).Count -eq 0) { $errors += "NoEvidenceReference:$($f.id)" }
    }
    $warnings += 'SemanticEvidenceReviewRequired'
    [pscustomobject]@{Valid = ($errors.Count -eq 0); Errors = @($errors); Warnings = @($warnings) }
}
