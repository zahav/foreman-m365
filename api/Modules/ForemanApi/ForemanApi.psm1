#Requires -Version 7.0

function Get-ForemanAuthenticationContext {
    param([Parameter(Mandatory)]$Request)

    if ($env:FOREMAN_TRUST_EASY_AUTH -cne 'true' -or
        $env:WEBSITE_AUTH_ENABLED -ine 'true' -or
        [string]::IsNullOrWhiteSpace($env:WEBSITE_INSTANCE_ID)) {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    $header = $Request.Headers['x-ms-client-principal']
    if ([string]::IsNullOrWhiteSpace($header)) {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    try {
        $decoded = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($header))
        $principal = ConvertFrom-Json -InputObject $decoded -ErrorAction Stop
    }
    catch {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    if ($principal.auth_typ -ine 'aad' -or $null -eq $principal.claims) {
        return [pscustomobject]@{ Authenticated = $false; Roles = @() }
    }

    $roles = @(
        $principal.claims | Where-Object {
            $_.typ -ceq 'roles' -or
            $_.typ -ceq 'http://schemas.microsoft.com/ws/2008/06/identity/claims/role'
        } | ForEach-Object { $_.val }
    )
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
    param([Parameter(Mandatory)][string]$Json)

    $apiRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    $projectRoot = [System.IO.Path]::GetFullPath((Join-Path $apiRoot '..'))
    if (Test-Path -LiteralPath (Join-Path $apiRoot 'schemas/change-request.schema.json') -PathType Leaf) {
        $projectRoot = $apiRoot
    }
    $schema = Join-Path $projectRoot 'schemas/change-request.schema.json'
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
    return Invoke-ForemanValidatorProcess -Process $process -Json $Json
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
            if (-not (Test-ForemanChangeSchema -Json $json)) {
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

        return [pscustomobject]@{
            StatusCode = 200
            Body = ([ordered]@{
                changeId = $changeId
                status = 'validated'
                assessmentGenerated = $false
                reviewQueued = $false
                message = 'No assessment has been generated or queued.'
                correlationId = $correlationId
            } | ConvertTo-Json -Compress)
        }
    }
    catch {
        Write-Warning "Review submission failed. Correlation ID: $correlationId"
        return Get-ForemanApiResult 500 'internal_error' 'The request could not be processed.' $correlationId
    }
}

Export-ModuleMember -Function Invoke-ForemanSubmission, Get-ForemanAuthenticationContext
