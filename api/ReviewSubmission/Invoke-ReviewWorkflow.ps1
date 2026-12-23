#Requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$WorkflowPath,
    [Parameter(Mandatory)][string]$ChangeFile,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][int]$TimeoutSeconds
)

$ErrorActionPreference = 'Stop'
try {
    $result = & $WorkflowPath -ChangeFile $ChangeFile -OutputDirectory $OutputDirectory -TimeoutSeconds $TimeoutSeconds
    $summary = [ordered]@{
        workflowStatus = $result.WorkflowStatus
        changeId = $result.ChangeId
        assessmentId = $result.AssessmentId
        recommendation = $result.Recommendation
        evidenceStatus = $result.EvidenceStatus
    } | ConvertTo-Json -Compress
    [Console]::Out.Write($summary)
    exit 0
}
catch {
    [Console]::Error.Write('Review workflow failed.')
    if ($_.FullyQualifiedErrorId -ceq 'ForemanInvalidAssessment' -and
        $_.Exception -is [System.IO.InvalidDataException]) {
        exit 2
    }
    if ($_.FullyQualifiedErrorId -ceq 'ForemanProviderTimeout' -and
        $_.Exception -is [System.TimeoutException]) {
        exit 3
    }
    exit 1
}
