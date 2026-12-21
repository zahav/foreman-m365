#Requires -Version 7.0
[CmdletBinding()]param(
    [Parameter(Mandatory)][string]$ChangeFile,
    [Parameter(Mandatory)][string]$ExpectedFile,
    [Parameter(Mandatory)][string]$ActualFile,
    [string]$OutputFile
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
. (Join-Path $PSScriptRoot 'Compare-ForemanFindings.ps1')
. (Join-Path $PSScriptRoot 'Test-ForemanAssessment.ps1')
function Read-Json([string]$Path) { Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -ErrorAction Stop }
$change = Read-Json $ChangeFile; $expected = Read-Json $ExpectedFile
$actual = $null
$parseError = $null
$schemaValid = $false
$schemaErrors = @()

try {
    if (-not (Test-Path -LiteralPath $ActualFile -PathType Leaf)) {
        throw "Assessment file does not exist: $ActualFile"
    }

    $file = Get-Item -LiteralPath $ActualFile

    if ($file.Length -eq 0) {
        throw "Assessment file is empty: $ActualFile"
    }

    $content = Get-Content -LiteralPath $ActualFile -Raw

    if ([string]::IsNullOrWhiteSpace($content)) {
        throw "Assessment file contains only whitespace."
    }

    $actual = $content | ConvertFrom-Json -ErrorAction Stop

    if ($null -eq $actual) {
        throw "Assessment JSON must contain an object."
    }
}
catch {
    $parseError = $_.Exception.Message

    $schemaErrors = @(
        [pscustomobject]@{
            path    = ""
            message = "InvalidAssessmentJson: $parseError"
        }
    )
}
if ($null -ne $actual) {
    $schema = Join-Path $root 'schemas/change-assessment.schema.json'
    $python = Get-Command python3 -ErrorAction SilentlyContinue
    if (-not $python) { throw 'Python 3 with jsonschema is required. Install: python3 -m pip install jsonschema' }
    $raw = & $python.Source (Join-Path $PSScriptRoot 'validate_schema.py') $schema $ActualFile
    if ($LASTEXITCODE -eq 2) { throw "Schema validator failed: $raw" }
    $validation = $raw | ConvertFrom-Json
    $schemaValid = [bool]$validation.valid; $schemaErrors = @($validation.errors)
}
$comparison = $null; $integrity = $null; $dimensionMatches = 0; $recommendationCorrect = $false
if ($schemaValid) {
    $comparison = Compare-ForemanFindings -Expected $expected -Actual $actual
    $integrity = Test-ForemanAssessment -Assessment $actual -Change $change
    $recommendationCorrect = $actual.recommendation -eq $expected.expectedRecommendation
    foreach ($property in $expected.expectedReviewDimensions.PSObject.Properties) { if ($actual.reviewDimensions.($property.Name) -eq $property.Value) { $dimensionMatches++ } }
}
$passed = $schemaValid -and $recommendationCorrect -and $integrity.Valid -and $comparison.Missing.Count -eq 0 -and $comparison.BelowMinimumSeverity.Count -eq 0 -and $dimensionMatches -eq 6 -and $comparison.Unexpected.Count -eq 0
$result = [pscustomobject]@{
    changeId = $change.changeId; schemaValid = $schemaValid; schemaErrors = @($schemaErrors); parseError = $parseError
    recommendationCorrect = $recommendationCorrect; findings = $comparison; dimensionMatches = $dimensionMatches
    dimensionTotal = 6; evidenceIntegrity = $integrity
    status = if (-not $schemaValid -or ($integrity -and -not $integrity.Valid)) { 'Fail' }elseif ($passed) { 'Pass' }else { 'RequiresReview' }
}
$json = $result | ConvertTo-Json -Depth 20
if ($OutputFile) { Set-Content -LiteralPath $OutputFile -Value $json -Encoding utf8 }
$json
