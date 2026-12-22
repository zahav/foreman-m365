#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ChangeFile,
    [Parameter(Mandatory)][string]$AssessmentFile,
    [string]$OutputFile
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
. (Join-Path $root 'src/Evaluation/Test-ForemanAssessment.ps1')

function Get-ForemanPython {
    $python = Get-Command python3 -ErrorAction SilentlyContinue
    if (-not $python) {
        $python = Get-Command python -ErrorAction SilentlyContinue
    }
    if (-not $python) {
        throw 'Python 3 with the jsonschema package is required.'
    }
    return $python
}

function Invoke-ForemanSchemaValidation {
    param(
        [Parameter(Mandatory)][string]$SchemaFile,
        [Parameter(Mandatory)][string]$InstanceFile,
        [Parameter(Mandatory)][string]$DocumentName
    )

    $python = Get-ForemanPython
    $validator = Join-Path $PSScriptRoot '../Evaluation/validate_schema.py'
    try {
        $raw = & $python.Source $validator $SchemaFile $InstanceFile
        $exitCode = $LASTEXITCODE
    }
    catch {
        throw "$DocumentName schema validator execution failed: $($_.Exception.Message)"
    }
    if ($exitCode -notin @(0, 1, 2)) {
        throw "$DocumentName schema validator exited unexpectedly with code $exitCode."
    }
    if ($exitCode -eq 2) {
        throw "$DocumentName schema validator failed."
    }

    try {
        $validation = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "$DocumentName schema validator returned invalid output."
    }
    if (-not $validation.PSObject.Properties['valid'] -or
        -not $validation.PSObject.Properties['errors']) {
        throw "$DocumentName schema validator returned incomplete output."
    }
    if (($exitCode -eq 0 -and -not [bool]$validation.valid) -or
        ($exitCode -eq 1 -and [bool]$validation.valid)) {
        throw "$DocumentName schema validator returned inconsistent output."
    }

    [pscustomobject]@{
        Valid = [bool]$validation.valid
        Errors = @($validation.errors)
    }
}

function Get-ForemanJsonDocument {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$DocumentName
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "$DocumentName file does not exist: $Path"
    }

    $content = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($content)) {
        throw "$DocumentName file is empty: $Path"
    }

    try {
        $document = $content | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "$DocumentName file is not valid JSON: $($_.Exception.Message)"
    }
    if ($null -eq $document) {
        throw "$DocumentName JSON must contain an object."
    }
    return $document
}

function ConvertTo-ForemanTerminalSafeText {
    param(
        [AllowEmptyString()][string]$Value,
        [switch]$SingleLine
    )

    $clean = [regex]::Replace($Value, '[\x00-\x09\x0B\x0C\x0E-\x1F\x7F-\x9F]', '')
    if ($SingleLine) {
        $clean = [regex]::Replace($clean, '\r\n|\r|\n', ' ')
    }
    return $clean
}

function ConvertTo-ForemanMarkdownText {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value,
        [switch]$SingleLine
    )

    if ($null -eq $Value) {
        return ''
    }

    $escaped = [regex]::Replace(
        (ConvertTo-ForemanTerminalSafeText -Value $Value -SingleLine:$SingleLine),
        '&(?!#(?:\d+|x[0-9A-Fa-f]+);|[A-Za-z][A-Za-z0-9]+;)',
        '&amp;'
    )
    $escaped = $escaped.Replace('<', '&lt;').Replace('>', '&gt;')
    $escaped = $escaped.Replace('\', '\\')
    $escaped = $escaped.Replace([string][char]96, '\' + [char]96)
    $escaped = $escaped.Replace('*', '\*').Replace('_', '\_')
    $escaped = $escaped.Replace('[', '\[').Replace(']', '\]')
    $escaped = $escaped.Replace('(', '\(').Replace(')', '\)')
    $escaped = [regex]::Replace($escaped, '(?<!&)#(?![0-9A-Fa-f]+;)', '\#')
    $escaped = $escaped.Replace('|', '&#124;')
    $escaped = $escaped.Replace('!', '\!').Replace('+', '\+')
    $escaped = $escaped.Replace('{', '\{').Replace('}', '\}')
    $escaped = $escaped.Replace('~', '\~')
    $escaped = [regex]::Replace(
        $escaped,
        '(?i)\b(https?|ftp)://',
        '$1&#58;&#47;&#47;'
    )
    $escaped = [regex]::Replace(
        $escaped,
        '(?i)(?<![A-Za-z0-9])www\.',
        'www&#46;'
    )
    $escaped = [regex]::Replace(
        $escaped,
        '(?i)\b[A-Z0-9._%+\-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b',
        {
            param($match)
            $match.Value.Replace('@', '&#64;')
        }
    )
    $escaped = $escaped.Replace("`r`n", '<br>').Replace("`n", '<br>').Replace("`r", '<br>')
    return $escaped
}

function ConvertTo-ForemanMarkdownCode {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value
    )

    if ($null -eq $Value) {
        return '````'
    }

    $code = (ConvertTo-ForemanTerminalSafeText -Value $Value -SingleLine).Replace('`', '&#96;').Replace('\', '&#92;')
    return "``$code``"
}

function Get-ForemanDimensionLabel {
    param([Parameter(Mandatory)][string]$Name)

    switch ($Name) {
        'SecurityImpact' { return 'Security impact' }
        'Scope' { return 'Scope and dependencies' }
        'Implementation' { return 'Implementation quality' }
        'Rollback' { return 'Rollback readiness' }
        'Validation' { return 'Validation adequacy' }
        'OperationalReadiness' { return 'Operational readiness' }
        default { return $Name }
    }
}

function Add-ForemanMarkdownLine {
    param(
        [Parameter(Mandatory)][System.Collections.IList]$Lines,
        [AllowNull()][AllowEmptyString()][string]$Line
    )

    [void]$Lines.Add($Line)
}

function Write-ForemanReportFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content
    )

    $directory = Split-Path -Parent $Path
    $temporaryPath = $null
    try {
        if ($directory -and -not (Test-Path -LiteralPath $directory)) {
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
        }
        if (Test-Path -LiteralPath $Path) {
            throw "Report output already exists and will not be overwritten: $Path"
        }

        $temporaryPath = Join-Path $directory ('.foreman-report-' + [guid]::NewGuid().ToString('N') + '.tmp')
        $stream = [System.IO.File]::Open(
            $temporaryPath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        try {
            $writer = [System.IO.StreamWriter]::new(
                $stream,
                [System.Text.UTF8Encoding]::new($false)
            )
            try {
                $writer.Write($Content)
                $writer.Flush()
            }
            finally {
                $writer.Dispose()
            }
        }
        finally {
            $stream.Dispose()
        }

        [System.IO.File]::Move($temporaryPath, $Path)
        $temporaryPath = $null
    }
    catch {
        throw "Failed to write report output '$Path': $($_.Exception.Message)"
    }
    finally {
        if ($temporaryPath -and (Test-Path -LiteralPath $temporaryPath)) {
            Remove-Item -LiteralPath $temporaryPath -Force
        }
    }
}

$changeSchema = Join-Path $root 'schemas/change-request.schema.json'
$assessmentSchema = Join-Path $root 'schemas/change-assessment.schema.json'

$change = Get-ForemanJsonDocument -Path $ChangeFile -DocumentName 'Change request'
$assessment = Get-ForemanJsonDocument -Path $AssessmentFile -DocumentName 'Assessment'

$changeValidation = Invoke-ForemanSchemaValidation `
    -SchemaFile $changeSchema `
    -InstanceFile $ChangeFile `
    -DocumentName 'Change request'
if (-not $changeValidation.Valid) {
    $details = ($changeValidation.Errors | ForEach-Object { "$($_.path): $($_.message)" }) -join '; '
    throw "Change request failed schema validation: $details"
}

$assessmentValidation = Invoke-ForemanSchemaValidation `
    -SchemaFile $assessmentSchema `
    -InstanceFile $AssessmentFile `
    -DocumentName 'Assessment'
if (-not $assessmentValidation.Valid) {
    $details = ($assessmentValidation.Errors | ForEach-Object { "$($_.path): $($_.message)" }) -join '; '
    throw "Assessment failed schema validation: $details"
}

if ($assessment.changeId -cne $change.changeId) {
    throw "Assessment changeId '$($assessment.changeId)' does not match submitted changeId '$($change.changeId)'."
}

$integrity = Test-ForemanAssessment -Assessment $assessment -Change $change
if (-not $integrity.Valid) {
    $details = ($integrity.Errors | ForEach-Object { $_ }) -join '; '
    throw "Assessment failed evidence-integrity validation: $details"
}

$lines = [System.Collections.Generic.List[string]]::new()
[void]$lines.Add('# Foreman-M365 Change Assurance Report')
Add-ForemanMarkdownLine -Lines $lines -Line ''
Add-ForemanMarkdownLine -Lines $lines -Line "- **Change ID:** $(ConvertTo-ForemanMarkdownText ([string]$change.changeId) -SingleLine)"
if ($change.PSObject.Properties['title'] -and -not [string]::IsNullOrWhiteSpace([string]$change.title)) {
    Add-ForemanMarkdownLine -Lines $lines -Line "- **Change title:** $(ConvertTo-ForemanMarkdownText ([string]$change.title))"
}
Add-ForemanMarkdownLine -Lines $lines -Line "- **Advisory recommendation:** $(ConvertTo-ForemanMarkdownText ([string]$assessment.recommendation))"
Add-ForemanMarkdownLine -Lines $lines -Line "- **Evidence status:** $(ConvertTo-ForemanMarkdownText ([string]$assessment.evidenceStatus))"
Add-ForemanMarkdownLine -Lines $lines -Line ''
Add-ForemanMarkdownLine -Lines $lines -Line '> Foreman-M365 provides advisory technical recommendations. It does not approve or authorize changes.'
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Executive assessment'
$dimensionNames = @('SecurityImpact', 'Scope', 'Implementation', 'Rollback', 'Validation', 'OperationalReadiness')
$dimensionCounts = @{}
foreach ($dimensionName in $dimensionNames) {
    $classification = [string]$assessment.reviewDimensions.$dimensionName
    if ($dimensionCounts.ContainsKey($classification)) {
        $dimensionCounts[$classification]++
    }
    else {
        $dimensionCounts[$classification] = 1
    }
}
$classificationSummary = ($dimensionCounts.GetEnumerator() |
    Sort-Object Name |
    ForEach-Object { "$($_.Value) $($_.Name)" }) -join ', '
$findingCount = @($assessment.findings).Count
Add-ForemanMarkdownLine -Lines $lines -Line (
    "Recommendation: **$(ConvertTo-ForemanMarkdownText ([string]$assessment.recommendation))**. " +
    "Evidence status: **$(ConvertTo-ForemanMarkdownText ([string]$assessment.evidenceStatus))**. " +
    "Review dimensions: $(ConvertTo-ForemanMarkdownText $classificationSummary). " +
    "Findings reported: **$findingCount**."
)
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Review dimensions'
Add-ForemanMarkdownLine -Lines $lines -Line '| Dimension | Classification |'
Add-ForemanMarkdownLine -Lines $lines -Line '| --- | --- |'
foreach ($dimensionName in $dimensionNames) {
    $label = Get-ForemanDimensionLabel -Name $dimensionName
    $classification = ConvertTo-ForemanMarkdownText ([string]$assessment.reviewDimensions.$dimensionName)
    Add-ForemanMarkdownLine -Lines $lines -Line "| $(ConvertTo-ForemanMarkdownText $label) | $classification |"
}
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Findings'
if ($findingCount -eq 0) {
    Add-ForemanMarkdownLine -Lines $lines -Line 'No findings were reported by the assessment.'
}
else {
    foreach ($finding in @($assessment.findings)) {
        Add-ForemanMarkdownLine -Lines $lines -Line "### Finding $(ConvertTo-ForemanMarkdownText ([string]$finding.id) -SingleLine)"
        Add-ForemanMarkdownLine -Lines $lines -Line "- **Category:** $(ConvertTo-ForemanMarkdownText ([string]$finding.category))"
        Add-ForemanMarkdownLine -Lines $lines -Line "- **Severity:** $(ConvertTo-ForemanMarkdownText ([string]$finding.severity))"
        Add-ForemanMarkdownLine -Lines $lines -Line "- **Confidence:** $(ConvertTo-ForemanMarkdownText ([string]$finding.confidence))"
        Add-ForemanMarkdownLine -Lines $lines -Line "- **Source classification:** $(ConvertTo-ForemanMarkdownText ([string]$finding.sourceType))"
        Add-ForemanMarkdownLine -Lines $lines -Line "- **Description:** $(ConvertTo-ForemanMarkdownText ([string]$finding.description))"
        Add-ForemanMarkdownLine -Lines $lines -Line "- **Required action:** $(ConvertTo-ForemanMarkdownText ([string]$finding.requiredAction))"
        Add-ForemanMarkdownLine -Lines $lines -Line '- **Evidence references:**'
        foreach ($reference in @($finding.evidenceRefs)) {
            Add-ForemanMarkdownLine -Lines $lines -Line "  - $(ConvertTo-ForemanMarkdownCode ([string]$reference))"
        }
        Add-ForemanMarkdownLine -Lines $lines -Line ''
    }
}
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Required actions'
if (@($assessment.requiredActions).Count -eq 0) {
    Add-ForemanMarkdownLine -Lines $lines -Line 'No required actions were reported by the assessment.'
}
else {
    foreach ($action in @($assessment.requiredActions)) {
        Add-ForemanMarkdownLine -Lines $lines -Line "- $(ConvertTo-ForemanMarkdownText ([string]$action))"
    }
}
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Evidence and limitations'
Add-ForemanMarkdownLine -Lines $lines -Line "- **Evidence status:** $(ConvertTo-ForemanMarkdownText ([string]$assessment.evidenceStatus))"
$evidenceReferences = [System.Collections.Generic.List[string]]::new()
foreach ($finding in @($assessment.findings)) {
    foreach ($reference in @($finding.evidenceRefs)) {
        if (-not $evidenceReferences.Contains([string]$reference)) {
            $evidenceReferences.Add([string]$reference)
        }
    }
}
if ($evidenceReferences.Count -eq 0) {
    Add-ForemanMarkdownLine -Lines $lines -Line '- **Available evidence references:** None reported.'
}
else {
    Add-ForemanMarkdownLine -Lines $lines -Line '- **Available evidence references:**'
    foreach ($reference in $evidenceReferences) {
        Add-ForemanMarkdownLine -Lines $lines -Line "  - $(ConvertTo-ForemanMarkdownCode $reference)"
    }
}
Add-ForemanMarkdownLine -Lines $lines -Line '- **Evidence boundary:** References identify submitted change information; they do not establish independently verified tenant configuration.'
if (@($assessment.limitations).Count -eq 0) {
    Add-ForemanMarkdownLine -Lines $lines -Line '- **Assessment limitations:** None reported.'
}
else {
    Add-ForemanMarkdownLine -Lines $lines -Line '- **Assessment limitations:**'
    foreach ($limitation in @($assessment.limitations)) {
        Add-ForemanMarkdownLine -Lines $lines -Line "  - $(ConvertTo-ForemanMarkdownText ([string]$limitation))"
    }
}
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Human decision'
Add-ForemanMarkdownLine -Lines $lines -Line 'Foreman-M365 provides independent technical recommendations. Formal change approval remains with authorized reviewers.'
Add-ForemanMarkdownLine -Lines $lines -Line ''

Add-ForemanMarkdownLine -Lines $lines -Line '## Technical metadata'
Add-ForemanMarkdownLine -Lines $lines -Line "- **Assessment ID:** $(ConvertTo-ForemanMarkdownText ([string]$assessment.assessmentId) -SingleLine)"
Add-ForemanMarkdownLine -Lines $lines -Line "- **Change ID:** $(ConvertTo-ForemanMarkdownText ([string]$assessment.changeId) -SingleLine)"
Add-ForemanMarkdownLine -Lines $lines -Line '- **Framework version:** Not specified in the input documents.'

$report = $lines -join [Environment]::NewLine
if ([string]::IsNullOrWhiteSpace($OutputFile)) {
    return $report
}

$resolvedOutput = [System.IO.Path]::GetFullPath($OutputFile)
Write-ForemanReportFile -Path $resolvedOutput -Content $report
return $report
