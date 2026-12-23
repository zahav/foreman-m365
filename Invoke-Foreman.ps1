#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ChangeFile,
    [string]$OutputDirectory,
    [ValidateRange(1, 3600)][int]$TimeoutSeconds = 120,
    [string]$Endpoint,
    [string]$Deployment,
    [string]$ApiVersion
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path $PSScriptRoot).Path
$assessmentPath = $null
$reportPath = $null
$reviewFailureId = $null

function Get-ForemanWorkflowChange {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Change file does not exist: $Path"
    }

    $content = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($content)) {
        throw "Change file is empty: $Path"
    }

    try {
        $change = $content | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Change file is not valid JSON: $($_.Exception.Message)"
    }
    if ($null -eq $change -or -not $change.PSObject.Properties['changeId']) {
        throw 'Change JSON must contain a changeId.'
    }

    return $change
}

function Get-ForemanWorkflowSafeChangeId {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$ChangeId)

    if ([string]::IsNullOrWhiteSpace($ChangeId)) {
        throw 'Submitted changeId is empty or whitespace-only.'
    }
    if ($ChangeId.Length -gt 128) {
        throw 'Submitted changeId exceeds the maximum filename-safe length of 128 characters.'
    }
    if ($ChangeId -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]*$') {
        throw 'Unsafe changeId. Change identifiers may contain only letters, numbers, hyphen, and underscore.'
    }
    return $ChangeId
}

function Get-ForemanWorkflowPath {
    param([Parameter(Mandatory)][string]$Path)

    return [System.IO.Path]::GetFullPath($Path)
}

function Invoke-ForemanWorkflowCommand {
    param(
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][hashtable]$Arguments
    )

    return & $ScriptPath @Arguments
}

try {
    $changePath = Get-ForemanWorkflowPath -Path $ChangeFile
    $change = Get-ForemanWorkflowChange -Path $changePath
    $safeChangeId = Get-ForemanWorkflowSafeChangeId -ChangeId ([string]$change.changeId)

    if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
        $reviewDirectory = Join-Path $root "local/reviews/$safeChangeId"
    }
    else {
        $reviewDirectory = $OutputDirectory
    }
    $reviewDirectory = Get-ForemanWorkflowPath -Path $reviewDirectory
    $assessmentPath = Join-Path $reviewDirectory "$safeChangeId-assessment.json"
    $reportPath = Join-Path $reviewDirectory "$safeChangeId-review.md"

    if (Test-Path -LiteralPath $assessmentPath) {
        throw "Assessment output already exists and will not be overwritten: $assessmentPath"
    }
    if (Test-Path -LiteralPath $reportPath) {
        throw "Markdown report already exists and will not be overwritten: $reportPath"
    }

    if (-not (Test-Path -LiteralPath $reviewDirectory)) {
        New-Item -ItemType Directory -Path $reviewDirectory -Force | Out-Null
    }

    $runner = Join-Path $root 'src/Review/Invoke-ForemanReview.ps1'
    $reporter = Join-Path $root 'src/Reporting/ConvertTo-ForemanReport.ps1'
    $reviewArguments = @{
        ChangeFile = $changePath
        OutputFile = $assessmentPath
        TimeoutSeconds = $TimeoutSeconds
    }
    if ($PSBoundParameters.ContainsKey('Endpoint')) {
        $reviewArguments.Endpoint = $Endpoint
    }
    if ($PSBoundParameters.ContainsKey('Deployment')) {
        $reviewArguments.Deployment = $Deployment
    }
    if ($PSBoundParameters.ContainsKey('ApiVersion')) {
        $reviewArguments.ApiVersion = $ApiVersion
    }

    try {
        $assessment = Invoke-ForemanWorkflowCommand -ScriptPath $runner -Arguments $reviewArguments
    }
    catch {
        if (($_.FullyQualifiedErrorId -ceq 'ForemanProviderTimeout' -and $_.Exception -is [System.TimeoutException]) -or
            ($_.FullyQualifiedErrorId -ceq 'ForemanInvalidAssessment' -and $_.Exception -is [System.IO.InvalidDataException])) {
            $reviewFailureId = $_.FullyQualifiedErrorId
        }
        throw
    }
    if (-not (Test-Path -LiteralPath $assessmentPath -PathType Leaf)) {
        throw "Review runner did not produce an assessment file: $assessmentPath"
    }
    if ($null -eq $assessment -or
        -not $assessment.PSObject.Properties['assessmentId'] -or
        -not $assessment.PSObject.Properties['recommendation'] -or
        -not $assessment.PSObject.Properties['evidenceStatus'] -or
        [string]::IsNullOrWhiteSpace([string]$assessment.assessmentId) -or
        [string]::IsNullOrWhiteSpace([string]$assessment.recommendation) -or
        [string]::IsNullOrWhiteSpace([string]$assessment.evidenceStatus)) {
        throw 'Review runner did not return a validated assessment.'
    }
    if (-not $assessment.PSObject.Properties['changeId'] -or
        [string]::IsNullOrWhiteSpace([string]$assessment.changeId)) {
        throw 'Review runner returned an assessment without a changeId.'
    }
    if ([string]$assessment.changeId -cne [string]$change.changeId) {
        throw "Review runner returned changeId '$($assessment.changeId)' which does not match submitted changeId '$($change.changeId)'."
    }

    $reportArguments = @{
        ChangeFile = $changePath
        AssessmentFile = $assessmentPath
        OutputFile = $reportPath
    }
    $null = Invoke-ForemanWorkflowCommand -ScriptPath $reporter -Arguments $reportArguments
    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        throw "Report generator did not produce a Markdown report: $reportPath"
    }

    return [pscustomobject]@{
        ChangeId = [string]$change.changeId
        AssessmentId = [string]$assessment.assessmentId
        Recommendation = [string]$assessment.recommendation
        EvidenceStatus = [string]$assessment.evidenceStatus
        AssessmentFile = $assessmentPath
        MarkdownReportFile = $reportPath
        WorkflowStatus = 'Completed'
    }
}
catch {
    $assessmentExists = $false
    $reportExists = $false
    if (-not [string]::IsNullOrWhiteSpace([string]$assessmentPath)) {
        $assessmentExists = Test-Path -LiteralPath $assessmentPath -PathType Leaf
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$reportPath)) {
        $reportExists = Test-Path -LiteralPath $reportPath -PathType Leaf
    }
    $artifactStatus = @(
        "assessment=$assessmentExists"
        "report=$reportExists"
    ) -join ', '
    $message = "Foreman workflow failed: $($_.Exception.Message) Artifacts: $artifactStatus."
    if ($reviewFailureId -ceq 'ForemanProviderTimeout') {
        throw [System.Management.Automation.ErrorRecord]::new(
            [System.TimeoutException]::new($message), $reviewFailureId,
            [System.Management.Automation.ErrorCategory]::OperationTimeout, $null
        )
    }
    if ($reviewFailureId -ceq 'ForemanInvalidAssessment') {
        throw [System.Management.Automation.ErrorRecord]::new(
            [System.IO.InvalidDataException]::new($message), $reviewFailureId,
            [System.Management.Automation.ErrorCategory]::InvalidData, $null
        )
    }
    throw $message
}
