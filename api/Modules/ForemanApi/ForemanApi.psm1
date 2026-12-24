#Requires -Version 7.0

function Get-ForemanAuthenticationContext {
    param([Parameter(Mandatory)]$Request)

    # Trust is explicitly enabled only after deployed Easy Auth verification.
    if ($env:FOREMAN_TRUST_EASY_AUTH -cne 'true') {
        return [pscustomobject]@{
            Authenticated = $false
            Roles = @()
        }
    }

    $header = $Request.Headers['x-ms-client-principal']
    if ($header -isnot [string] -or [string]::IsNullOrWhiteSpace($header)) {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    try {
        $decoded = [System.Text.UTF8Encoding]::new($false, $true).GetString([Convert]::FromBase64String($header))
        $principal = ConvertFrom-Json -InputObject $decoded -NoEnumerate -ErrorAction Stop
    }
    catch {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    if ($principal -isnot [pscustomobject] -or $principal.auth_typ -isnot [string] -or
        $principal.auth_typ -ine 'aad' -or $principal.claims -isnot [array]) {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    $roles = @()
    foreach ($claim in $principal.claims) {
        if ($claim -isnot [pscustomobject] -or $claim.typ -isnot [string] -or $claim.val -isnot [string]) {
            return [pscustomobject]@{ Authenticated = $false; Roles = @() }
        }
        if ($claim.typ -ceq 'roles' -or $claim.typ -ceq 'http://schemas.microsoft.com/ws/2008/06/identity/claims/role') {
            $roles += $claim.val
        }
    }
    return [pscustomobject]@{ Authenticated = $true; Roles = $roles }
}

function Invoke-ForemanValidatorProcess {
    param(
        [Parameter(Mandatory)][System.Diagnostics.Process]$Process,
        [Parameter(Mandatory)][string]$Json,
        [int]$TimeoutMilliseconds = 30000
    )

    $started = $false
    $inputClosed = $false
    try {
        $started = $Process.Start()
        if (-not $started) {
            throw 'Schema validator could not be started.'
        }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $output = $Process.StandardOutput.ReadToEndAsync()
        $errorOutput = $Process.StandardError.ReadToEndAsync()
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Json)
        $inputTask = $Process.StandardInput.BaseStream.WriteAsync($bytes, 0, $bytes.Length)
        if (-not $inputTask.Wait($TimeoutMilliseconds)) {
            throw 'Schema validator timed out.'
        }
        $Process.StandardInput.Close()
        $inputClosed = $true
        $remaining = [Math]::Max(0, $TimeoutMilliseconds - $clock.ElapsedMilliseconds)
        if (-not $Process.WaitForExit([int]$remaining)) {
            throw 'Schema validator timed out.'
        }
        foreach ($task in @($output, $errorOutput)) {
            $remaining = [Math]::Max(0, $TimeoutMilliseconds - $clock.ElapsedMilliseconds)
            if (-not $task.Wait([int]$remaining)) {
                throw 'Schema validator timed out.'
            }
        }
        if ($Process.ExitCode -notin @(0, 1)) {
            throw 'Schema validator failed.'
        }
        $result = ConvertFrom-Json -InputObject $output.Result -ErrorAction Stop
        if ($result.valid -isnot [bool] -or $result.valid -ne ($Process.ExitCode -eq 0)) {
            throw 'Schema validator returned an unexpected result.'
        }
        return $result.valid
    }
    finally {
        try {
            if ($started -and -not $Process.HasExited) {
                try {
                    $Process.Kill($true)
                }
                catch [System.InvalidOperationException] {
                    if (-not $Process.HasExited) {
                        throw
                    }
                }
                if (-not $Process.WaitForExit(5000)) {
                    throw 'Schema validator could not be stopped.'
                }
            }
        }
        finally {
            try {
                if ($started -and -not $inputClosed) {
                    try {
                        $Process.StandardInput.Close()
                    }
                    catch [System.IO.IOException] {
                        if (-not $Process.HasExited) {
                            throw
                        }
                    }
                }
            }
            finally {
                $Process.Dispose()
            }
        }
    }
}

function Test-ForemanChangeSchema {
    param(
        [Parameter(Mandatory)][string]$Json,
        [ValidateSet('change-request', 'change-assessment')][string]$SchemaName = 'change-request',
        [int]$TimeoutMilliseconds = 30000
    )

    $apiRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    $projectRoot = [System.IO.Path]::GetFullPath((Join-Path $apiRoot '..'))
    if (Test-Path -LiteralPath (Join-Path $apiRoot 'schemas/change-request.schema.json') -PathType Leaf) {
        $projectRoot = $apiRoot
    }
    $schema = Join-Path $projectRoot "schemas/$SchemaName.schema.json"
    $validator = Join-Path $projectRoot 'src/Evaluation/validate_schema.py'
    $python = Get-Command python3 -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $python) {
        $python = Get-Command python -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if (-not $python -or -not (Test-Path -LiteralPath $schema -PathType Leaf) -or
        -not (Test-Path -LiteralPath $validator -PathType Leaf)) {
        throw 'Schema validation dependencies are unavailable.'
    }

    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $python.Source
    $start.ArgumentList.Add('-B')
    $start.ArgumentList.Add($validator)
    $start.ArgumentList.Add($schema)
    $start.ArgumentList.Add('-')
    $start.ArgumentList.Add('--summary')
    $start.UseShellExecute = $false
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardInputEncoding = [System.Text.UTF8Encoding]::new($false)
    $start.Environment['PYTHONIOENCODING'] = 'utf-8'
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $start
    return Invoke-ForemanValidatorProcess -Process $process -Json $Json -TimeoutMilliseconds $TimeoutMilliseconds
}

function Get-ForemanReviewRoot {
    $apiRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    if (Test-Path -LiteralPath (Join-Path $apiRoot 'Invoke-Foreman.ps1') -PathType Leaf) {
        return $apiRoot
    }
    return [System.IO.Path]::GetFullPath((Join-Path $apiRoot '..'))
}

function New-ForemanReviewDirectory {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal request isolation must not be optional.')]
    param()

    return [System.IO.Directory]::CreateTempSubdirectory('foreman-review-').FullName
}

function Remove-ForemanReviewDirectory {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal request cleanup must not be optional.')]
    param([Parameter(Mandatory)][string]$Path)

    [System.IO.Directory]::Delete($Path, $true)
}

function Invoke-ForemanReviewProcess {
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$ChangeFile,
        [Parameter(Mandatory)][int]$ProviderTimeoutSeconds,
        [Parameter(Mandatory)][int]$TimeoutMilliseconds
    )

    $pwsh = Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $root = Get-ForemanReviewRoot
    $workflow = Join-Path $root 'Invoke-Foreman.ps1'
    $wrapper = Join-Path $PSScriptRoot '../../ReviewSubmission/Invoke-ReviewWorkflow.ps1'
    if (-not (Test-Path -LiteralPath $workflow -PathType Leaf) -or
        -not (Test-Path -LiteralPath $wrapper -PathType Leaf)) {
        throw 'Review workflow dependencies are unavailable.'
    }

    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $pwsh.Source
    foreach ($argument in @(
        '-NoLogo', '-NoProfile', '-NonInteractive', '-File', $wrapper,
        '-WorkflowPath', $workflow, '-ChangeFile', $ChangeFile,
        '-OutputDirectory', $Directory, '-TimeoutSeconds', [string]$ProviderTimeoutSeconds
    )) {
        $start.ArgumentList.Add($argument)
    }
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.Environment['TMPDIR'] = $Directory
    $start.Environment['TMP'] = $Directory
    $start.Environment['TEMP'] = $Directory
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $start
    $started = $false
    try {
        $started = $process.Start()
        if (-not $started) {
            throw 'Review workflow could not be started.'
        }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            throw [System.TimeoutException]::new('Review workflow timed out.')
        }
        foreach ($task in @($output, $errors)) {
            $remaining = [Math]::Max(0, $TimeoutMilliseconds - $clock.ElapsedMilliseconds)
            if (-not $task.Wait([int]$remaining)) {
                throw [System.TimeoutException]::new('Review workflow timed out.')
            }
        }
        switch ($process.ExitCode) {
            0 { }
            2 { throw [System.IO.InvalidDataException]::new('Review assessment is invalid.') }
            3 { throw [System.TimeoutException]::new('Review provider timed out.') }
            default { throw 'Review workflow failed.' }
        }
        return ConvertFrom-Json -InputObject $output.Result -ErrorAction Stop
    }
    finally {
        try {
            if ($started -and -not $process.HasExited) {
                try {
                    $process.Kill($true)
                }
                catch [System.InvalidOperationException] {
                    if (-not $process.HasExited) {
                        throw
                    }
                }
                if (-not $process.WaitForExit(5000)) {
                    throw 'Review workflow could not be stopped.'
                }
            }
        }
        finally {
            $process.Dispose()
        }
    }
}

function Invoke-ForemanApiReview {
    param(
        [Parameter(Mandatory)][string]$Json,
        [Parameter(Mandatory)][string]$ChangeId,
        [Parameter(Mandatory)][int]$ProviderTimeoutSeconds,
        [Parameter(Mandatory)][int]$TimeoutMilliseconds,
        [Parameter(Mandatory)][guid]$CorrelationId
    )

    $directory = $null
    $workflowFailed = $false
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $directory = New-ForemanReviewDirectory
        $changeFile = Join-Path $directory 'change.json'
        $stream = [System.IO.File]::Open($changeFile, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try {
            $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($Json)
            $stream.Write($bytes, 0, $bytes.Length)
        }
        finally {
            $stream.Dispose()
        }

        $remaining = $TimeoutMilliseconds - $clock.ElapsedMilliseconds
        if ($remaining -le 0) {
            throw [System.TimeoutException]::new('Review workflow timed out.')
        }
        $summary = Invoke-ForemanReviewProcess -Directory $directory -ChangeFile $changeFile `
            -ProviderTimeoutSeconds $ProviderTimeoutSeconds -TimeoutMilliseconds ([int]$remaining)
        $assessmentFile = Join-Path $directory "$ChangeId-assessment.json"
        $reportFile = Join-Path $directory "$ChangeId-review.md"
        if ($null -eq $summary -or $summary.workflowStatus -cne 'Completed' -or
            -not (Test-Path -LiteralPath $assessmentFile -PathType Leaf) -or
            -not (Test-Path -LiteralPath $reportFile -PathType Leaf)) {
            throw 'Review workflow did not produce the required artifacts.'
        }
        if ((Get-Item -LiteralPath $assessmentFile).Length -gt 10485760 -or
            (Get-Item -LiteralPath $reportFile).Length -eq 0) {
            throw 'Review workflow produced an invalid artifact.'
        }
        try {
            $assessmentJson = [System.IO.File]::ReadAllText($assessmentFile, [System.Text.UTF8Encoding]::new($false, $true))
            $assessmentDocument = [System.Text.Json.JsonDocument]::Parse($assessmentJson)
            $assessmentDocument.Dispose()
        }
        catch [System.Text.DecoderFallbackException] {
            throw [System.IO.InvalidDataException]::new('Review assessment is not valid UTF-8.')
        }
        catch [System.Text.Json.JsonException] {
            throw [System.IO.InvalidDataException]::new('Review assessment is not valid JSON.')
        }
        $remaining = $TimeoutMilliseconds - $clock.ElapsedMilliseconds
        if ($remaining -le 0) {
            throw [System.TimeoutException]::new('Review workflow timed out.')
        }
        try {
            $valid = Test-ForemanChangeSchema -Json $assessmentJson -SchemaName 'change-assessment' `
                -TimeoutMilliseconds ([int][Math]::Min(30000, $remaining))
        }
        catch {
            if ($clock.ElapsedMilliseconds -ge $TimeoutMilliseconds) {
                throw [System.TimeoutException]::new('Review workflow timed out.')
            }
            throw
        }
        if (-not $valid) {
            throw [System.IO.InvalidDataException]::new('Review assessment failed schema validation.')
        }
        $assessment = ConvertFrom-Json -InputObject $assessmentJson -ErrorAction Stop
        $change = ConvertFrom-Json -InputObject $Json -ErrorAction Stop
        if ($assessment.changeId -cne $ChangeId -or $summary.changeId -cne $ChangeId -or
            $summary.assessmentId -cne $assessment.assessmentId -or
            $summary.recommendation -cne $assessment.recommendation -or
            $summary.evidenceStatus -cne $assessment.evidenceStatus) {
            throw [System.IO.InvalidDataException]::new('Review assessment does not match the workflow result.')
        }
        . (Join-Path (Get-ForemanReviewRoot) 'src/Evaluation/Test-ForemanAssessment.ps1')
        $integrity = Test-ForemanAssessment -Assessment $assessment -Change $change
        if (-not $integrity.Valid) {
            throw [System.IO.InvalidDataException]::new('Review assessment failed evidence-integrity validation.')
        }
        $normalizedAssessment = ConvertTo-Json -InputObject $assessment -Depth 100 -Compress
        foreach ($sensitive in @($directory, (Get-ForemanReviewRoot), $env:AZURE_OPENAI_API_KEY, $env:AZURE_OPENAI_AUTH_TOKEN)) {
            $encoded = if ([string]::IsNullOrWhiteSpace($sensitive)) { '' } else {
                (ConvertTo-Json -InputObject $sensitive -Compress).Trim('"')
            }
            if ($encoded -and $normalizedAssessment.IndexOf($encoded, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                throw 'Review assessment contains sensitive runtime information.'
            }
        }
        if ($clock.ElapsedMilliseconds -ge $TimeoutMilliseconds) {
            throw [System.TimeoutException]::new('Review workflow timed out.')
        }
        return $assessment
    }
    catch {
        $workflowFailed = $true
        throw
    }
    finally {
        if ($directory) {
            try {
                Remove-ForemanReviewDirectory -Path $directory
            }
            catch {
                Write-Warning -Message "Review temporary cleanup failed. Correlation ID: $CorrelationId" -WarningAction Continue
                if (-not $workflowFailed) {
                    throw [System.InvalidOperationException]::new('Review temporary cleanup failed.')
                }
            }
        }
    }
}

function Get-ForemanApiResult {
    param([int]$StatusCode, [string]$Code, [string]$Message, [string]$CorrelationId)

    return [pscustomobject]@{
        StatusCode = $StatusCode
        Body = ([ordered]@{
            error = [ordered]@{
                code = $Code
                message = $Message
                correlationId = $CorrelationId
            }
        } | ConvertTo-Json -Compress)
    }
}

function Invoke-ForemanSubmission {
    param([Parameter(Mandatory)]$Request)

    $correlationId = [guid]::NewGuid().ToString()
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        if ($Request.Method -ine 'POST') {
            return Get-ForemanApiResult 405 'method_not_allowed' 'Only POST is supported.' $correlationId
        }

        $identity = Get-ForemanAuthenticationContext -Request $Request
        if (-not $identity.Authenticated) {
            return Get-ForemanApiResult 401 'unauthenticated' 'Authentication is required.' $correlationId
        }
        if (@($identity.Roles) -cnotcontains 'Foreman.Review.Submit') {
            return Get-ForemanApiResult 403 'forbidden' 'The required application role is missing.' $correlationId
        }

        $timeoutSeconds = 200
        if (-not [string]::IsNullOrWhiteSpace($env:FOREMAN_API_TIMEOUT_SECONDS) -and
            (-not [int]::TryParse($env:FOREMAN_API_TIMEOUT_SECONDS, [ref]$timeoutSeconds) -or
                $timeoutSeconds -lt 1 -or $timeoutSeconds -gt 200)) {
            throw 'Invalid API timeout configuration.'
        }
        $providerTimeout = 120
        if (-not [string]::IsNullOrWhiteSpace($env:FOREMAN_API_PROVIDER_TIMEOUT_SECONDS) -and
            (-not [int]::TryParse($env:FOREMAN_API_PROVIDER_TIMEOUT_SECONDS, [ref]$providerTimeout) -or
                $providerTimeout -lt 1 -or $providerTimeout -gt 200)) {
            throw 'Invalid provider timeout configuration.'
        }

        $mediaType = $null
        if (-not [System.Net.Http.Headers.MediaTypeHeaderValue]::TryParse(
            [string]$Request.Headers['content-type'], [ref]$mediaType
        ) -or $mediaType.MediaType -ine 'application/json' -or
            ($mediaType.CharSet -and $mediaType.CharSet.Trim('"') -ine 'utf-8')) {
            return Get-ForemanApiResult 415 'unsupported_media_type' 'Content-Type must be application/json with UTF-8 encoding.' $correlationId
        }

        $maxBytes = 1048576
        if (-not [string]::IsNullOrWhiteSpace($env:FOREMAN_API_MAX_REQUEST_BYTES)) {
            if (-not [int]::TryParse($env:FOREMAN_API_MAX_REQUEST_BYTES, [ref]$maxBytes) -or
                $maxBytes -lt 1 -or $maxBytes -gt 10485760) {
                throw 'Invalid request-size configuration.'
            }
        }

        $declaredLength = [long]0
        $lengthHeader = $Request.Headers['content-length']
        if ($null -ne $lengthHeader -and
            ([string]$lengthHeader -cnotmatch '\A[0-9]+\z' -or
                -not [long]::TryParse([string]$lengthHeader, [ref]$declaredLength))) {
            return Get-ForemanApiResult 400 'invalid_request' 'The request length is invalid.' $correlationId
        }
        if ($declaredLength -gt $maxBytes) {
            return Get-ForemanApiResult 413 'request_too_large' 'The request exceeds the configured size limit.' $correlationId
        }

        $rawBody = $Request.RawBody
        $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
        if ($null -eq $rawBody) {
            $json = ''
            $actualLength = 0
        }
        elseif ($rawBody -is [byte[]]) {
            $actualLength = $rawBody.Length
            if ($actualLength -gt $maxBytes) {
                return Get-ForemanApiResult 413 'request_too_large' 'The request exceeds the configured size limit.' $correlationId
            }
            try {
                $json = $utf8.GetString($rawBody)
            }
            catch {
                return Get-ForemanApiResult 400 'invalid_json' 'The request body must be valid JSON.' $correlationId
            }
        }
        elseif ($rawBody -is [string]) {
            $json = $rawBody
            try {
                $actualLength = $utf8.GetByteCount($json)
            }
            catch {
                return Get-ForemanApiResult 400 'invalid_json' 'The request body must be valid JSON.' $correlationId
            }
            if ($actualLength -gt $maxBytes) {
                return Get-ForemanApiResult 413 'request_too_large' 'The request exceeds the configured size limit.' $correlationId
            }
        }
        else {
            return Get-ForemanApiResult 400 'invalid_request' 'The request body has an unsupported type.' $correlationId
        }
        if ($null -ne $lengthHeader -and $declaredLength -ne $actualLength) {
            return Get-ForemanApiResult 400 'invalid_request' 'The request length is invalid.' $correlationId
        }

        try {
            $document = [System.Text.Json.JsonDocument]::Parse($json, [System.Text.Json.JsonDocumentOptions]::new())
        }
        catch {
            return Get-ForemanApiResult 400 'invalid_json' 'The request body must be valid JSON.' $correlationId
        }
        try {
            $remaining = ($timeoutSeconds * 1000) - $clock.ElapsedMilliseconds
            if ($remaining -le 0) {
                throw [System.TimeoutException]::new('Review workflow timed out.')
            }
            try {
                $valid = Test-ForemanChangeSchema -Json $json -TimeoutMilliseconds ([int][Math]::Min(30000, $remaining))
            }
            catch {
                if ($clock.ElapsedMilliseconds -ge ($timeoutSeconds * 1000)) {
                    throw [System.TimeoutException]::new('Review workflow timed out.')
                }
                throw
            }
            if (-not $valid) {
                return Get-ForemanApiResult 400 'invalid_change' 'The request does not match the change-request schema.' $correlationId
            }
            $changeId = $document.RootElement.GetProperty('changeId').GetString()
            if ($changeId.Length -gt 128 -or
                -not [regex]::IsMatch($changeId, '\A[A-Za-z0-9][A-Za-z0-9_-]*\z')) {
                return Get-ForemanApiResult 400 'unsafe_change_id' 'The change identifier is not safe.' $correlationId
            }
        }
        finally {
            $document.Dispose()
        }

        $remaining = ($timeoutSeconds * 1000) - $clock.ElapsedMilliseconds
        if ($remaining -le 0) {
            throw [System.TimeoutException]::new('Review workflow timed out.')
        }
        $providerTimeout = [Math]::Max(1, [Math]::Min($providerTimeout, [Math]::Floor($remaining / 1000)))
        $assessment = Invoke-ForemanApiReview -Json $json -ChangeId $changeId `
            -ProviderTimeoutSeconds ([int]$providerTimeout) -TimeoutMilliseconds ([int]$remaining) `
            -CorrelationId $correlationId

        $body = [ordered]@{
            changeId = $changeId
            assessmentId = $assessment.assessmentId
            recommendation = $assessment.recommendation
            evidenceStatus = $assessment.evidenceStatus
            assessment = $assessment
            workflowStatus = 'Completed'
            correlationId = $correlationId
        } | ConvertTo-Json -Depth 100 -Compress
        if ($clock.ElapsedMilliseconds -ge ($timeoutSeconds * 1000)) {
            throw [System.TimeoutException]::new('Review workflow timed out.')
        }
        return [pscustomobject]@{ StatusCode = 200; Body = $body }
    }
    catch [System.TimeoutException] {
        return Get-ForemanApiResult 504 'review_timeout' 'The review did not complete in time.' $correlationId
    }
    catch [System.IO.InvalidDataException] {
        return Get-ForemanApiResult 502 'invalid_assessment' 'The review returned an invalid assessment.' $correlationId
    }
    catch {
        Write-Warning "Review submission failed. Correlation ID: $correlationId"
        return Get-ForemanApiResult 500 'internal_error' 'The request could not be processed.' $correlationId
    }
}

Export-ModuleMember -Function Invoke-ForemanSubmission, Get-ForemanAuthenticationContext
