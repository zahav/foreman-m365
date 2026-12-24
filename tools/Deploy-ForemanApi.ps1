#Requires -Version 7.0
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$RepositoryRoot,
    [string]$SubscriptionId,
    [string]$ResourceGroupName,
    [string]$FunctionAppName,
    [switch]$PackageOnly,
    [string]$OutputDirectory,
    [switch]$KeepStaging,
    [switch]$Publish,
    [switch]$ConfirmDevelopment
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-File {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -eq 0) {
        throw "Required deployment file missing or empty: $Path"
    }
}

$repo = (Resolve-Path -LiteralPath $RepositoryRoot).Path
if (-not $PackageOnly) {
    foreach ($value in @($SubscriptionId, $ResourceGroupName, $FunctionAppName)) {
        if ([string]::IsNullOrWhiteSpace($value)) { throw 'Publishing requires -SubscriptionId, -ResourceGroupName, and -FunctionAppName.' }
    }
    if (-not $Publish -or -not $ConfirmDevelopment) {
        throw 'Publishing requires -Publish and -ConfirmDevelopment after independently verifying the development target.'
    }
}
if ($PackageOnly -and [string]::IsNullOrWhiteSpace($OutputDirectory)) {
    throw 'PackageOnly requires -OutputDirectory so the package can be inspected.'
}
if ($PackageOnly -and $Publish) {
    throw '-PackageOnly and -Publish cannot be combined.'
}

$files = @(
    'api/host.json', 'api/profile.ps1', 'api/requirements.psd1',
    'api/Health/function.json', 'api/Health/run.ps1',
    'api/ReviewSubmission/function.json', 'api/ReviewSubmission/run.ps1',
    'api/ReviewSubmission/Invoke-ReviewWorkflow.ps1',
    'api/Modules/ForemanApi/ForemanApi.psm1',
    'Invoke-Foreman.ps1',
    'src/Review/Invoke-ForemanReview.ps1',
    'src/Reporting/ConvertTo-ForemanReport.ps1',
    'src/Evaluation/Test-ForemanAssessment.ps1',
    'src/Evaluation/validate_schema.py',
    'schemas/change-request.schema.json',
    'schemas/change-assessment.schema.json',
    'agent/instructions.md', 'policies/change-review.md'
)
foreach ($relative in $files) {
    Assert-File -Path (Join-Path $repo $relative)
}
if ($OutputDirectory -and (Test-Path -LiteralPath $OutputDirectory)) {
    throw 'OutputDirectory must not already exist. Choose a fresh path.'
}
if ($WhatIfPreference) {
    $target = if ($PackageOnly) { $OutputDirectory } else { "$FunctionAppName ($ResourceGroupName, $SubscriptionId)" }
    [void]$PSCmdlet.ShouldProcess($target, 'Stage the allowlisted package and, unless package-only, publish')
    Write-Output 'Dry run: source files checked; no package, Azure preflight, or publish performed.'
    return
}

$stage = $null
$deleteStage = $false
try {
    if ($OutputDirectory) {
        $fullOutput = [System.IO.Path]::GetFullPath($OutputDirectory)
        [void](New-Item -ItemType Directory -Path $fullOutput)
        $stage = $fullOutput
    }
    else {
        $stage = [System.IO.Directory]::CreateTempSubdirectory('foreman-deploy-').FullName
        $deleteStage = -not $KeepStaging
    }

    foreach ($relative in $files) {
        $destination = if ($relative.StartsWith('api/')) { $relative.Substring(4) } else { $relative }
        $source = Join-Path $repo $relative
        $target = Join-Path $stage $destination
        [void](New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force)
        Copy-Item -LiteralPath $source -Destination $target -ErrorAction Stop
        Assert-File -Path $target
        if ((Get-FileHash -LiteralPath $source).Hash -cne (Get-FileHash -LiteralPath $target).Hash) {
            throw "Package file differs from source: $destination"
        }
    }
    if (@(Get-ChildItem -LiteralPath $stage -Recurse -Force -File).Count -ne $files.Count) {
        throw 'Staged package contains unexpected files.'
    }
    Write-Output "Staged Foreman API at: $stage ($($files.Count) files)"
    if ($PackageOnly) {
        Write-Output 'PackageOnly complete. No Azure calls or publishing performed.'
        return
    }

    foreach ($command in @('az', 'func')) {
        if (-not (Get-Command $command -CommandType Application -ErrorAction SilentlyContinue)) {
            throw "Required command unavailable: $command"
        }
    }
    $funcVersion = (& func --version 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $funcVersion -notmatch '^4\.') { throw "Azure Functions Core Tools v4 required; found: $funcVersion" }
    $account = & az account show --query id -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $account) { throw 'Azure CLI login required.' }
    if ($account.Trim() -ine $SubscriptionId.Trim()) { throw 'Active Azure CLI subscription does not match -SubscriptionId. Select it explicitly with az account set.' }
    $resourceJson = & az resource show --subscription $SubscriptionId --resource-group $ResourceGroupName `
        --resource-type Microsoft.Web/sites --name $FunctionAppName `
        --query '{kind:kind,planId:properties.serverFarmId,runtime:properties.functionAppConfig.runtime}' -o json
    if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect target Function App.' }
    $resource = $resourceJson | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    if (-not $resource -or $resource.kind -notmatch 'functionapp' -or $resource.kind -notmatch 'linux' -or
        -not $resource.planId -or -not $resource.runtime -or
        $resource.runtime.name -ine 'powershell' -or $resource.runtime.version -ne '7.6') {
        throw 'Target must be a Linux Flex Consumption Function App configured for PowerShell 7.6.'
    }
    $tier = & az functionapp plan show --ids $resource.planId --query sku.tier -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $tier -or $tier.Trim() -ine 'FlexConsumption') {
        throw 'Unable to confirm a Flex Consumption plan. This helper supports Flex only (Functions runtime v4).'
    }
    Write-Output "Target: $FunctionAppName; resource group: $ResourceGroupName; subscription: $SubscriptionId; Flex Consumption, Functions v4, PowerShell 7.6."
    if ($PSCmdlet.ShouldProcess("$FunctionAppName ($ResourceGroupName)", 'Publish staged API using Core Tools')) {
        Push-Location $stage
        try {
            & func azure functionapp publish $FunctionAppName --powershell
            if ($LASTEXITCODE -ne 0) { throw "Core Tools publish failed with exit code $LASTEXITCODE. Do not relax network restrictions automatically." }
        }
        finally { Pop-Location }
        Write-Output 'Core Tools publish completed successfully. Function discovery and runtime verification have not been independently checked.'
        Write-Output 'Easy Auth, role enforcement, Python/jsonschema, child PowerShell and Azure OpenAI compatibility remain unverified.'
    }
}
finally {
    if ($deleteStage -and $stage -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
