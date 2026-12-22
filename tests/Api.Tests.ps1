#Requires -Version 7.0

BeforeAll {
    class HttpResponseContext {
        [System.Net.HttpStatusCode]$StatusCode
        [string]$ContentType
        [object]$Body
    }

    function Push-OutputBinding {
        param($Name, $Value)

        return [pscustomobject]@{
            Name = $Name
            Value = $Value
        }
    }

    $root = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $root 'api/Modules/ForemanApi/ForemanApi.psm1') -Force
    $script:validChange = Get-Content -LiteralPath (Join-Path $root 'examples/changes/CHG001-ca-exclusion.json') -Raw

    function Get-ApiRequest {
        param([string]$Body = $script:validChange)

        return @{
            Method  = 'POST'
            Headers = @{ 'content-type' = 'application/json' }
            RawBody = $Body
        }
    }

    function Get-ApiResponse {
        param($Request)

        $path = Join-Path (Split-Path -Parent $PSScriptRoot) 'api/ReviewSubmission/run.ps1'
        return (& $path -Request $Request).Value
    }
}

Describe 'Review submission API' {
    BeforeEach {
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $true; Roles = @('Foreman.Review.Submit') }
        }
        Mock Invoke-RestMethod { throw 'Unexpected network request.' }
        Mock Invoke-WebRequest { throw 'Unexpected network request.' }
        Mock Invoke-RestMethod -ModuleName ForemanApi { throw 'Unexpected network request.' }
        Mock Invoke-WebRequest -ModuleName ForemanApi { throw 'Unexpected network request.' }
        $script:previousLimit = $env:FOREMAN_API_MAX_REQUEST_BYTES
        $env:FOREMAN_API_MAX_REQUEST_BYTES = $null
    }

    AfterEach {
        $env:FOREMAN_API_MAX_REQUEST_BYTES = $script:previousLimit
    }

    It 'registers the versioned route without function keys or a host method filter' {
        $path = Join-Path (Split-Path -Parent $PSScriptRoot) 'api/ReviewSubmission/function.json'
        $config = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $trigger = @($config.bindings | Where-Object type -EQ 'httpTrigger')[0]
        $trigger.route | Should -BeExactly 'v1/reviews'
        $trigger.authLevel | Should -BeExactly 'anonymous'
        $trigger.methods | Should -BeNullOrEmpty
    }

    It 'rejects <condition> as reported by the trusted authentication boundary' -ForEach @(
        @{ condition = 'missing authentication' }
        @{ condition = 'an invalid token' }
        @{ condition = 'an expired token' }
        @{ condition = 'a token with the wrong audience' }
        @{ condition = 'a token with the wrong issuer' }
    ) {
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $false; Roles = @() }
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 401
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'unauthenticated'
    }

    It 'rejects an authenticated caller without the application role' {
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $true; Roles = @('foreman.review.submit') }
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 403
    }

    It 'does not authorize a role supplied only in the request body' {
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $true; Roles = @() }
        }
        $change = $script:validChange | ConvertFrom-Json
        $change | Add-Member -NotePropertyName roles -NotePropertyValue @('Foreman.Review.Submit')
        [int](Get-ApiResponse (Get-ApiRequest ($change | ConvertTo-Json -Depth 20))).StatusCode | Should -Be 403
    }

    It 'accepts a valid change with the application role without generating or invoking an assessment' {
        $response = Get-ApiResponse (Get-ApiRequest)
        $body = $response.Body | ConvertFrom-Json
        [int]$response.StatusCode | Should -Be 200
        $response.ContentType | Should -BeExactly 'application/json'
        $body.changeId | Should -BeExactly 'CHG001'
        $body.status | Should -BeExactly 'validated'
        $body.assessmentGenerated | Should -BeFalse
        $body.reviewQueued | Should -BeFalse
        $body.message | Should -Match 'No assessment'
        $body.correlationId | Should -Match '^[0-9a-f-]{36}$'
        Should -Invoke Invoke-RestMethod -Times 0 -Scope It
        Should -Invoke Invoke-WebRequest -Times 0 -Scope It
        Should -Invoke Invoke-RestMethod -ModuleName ForemanApi -Times 0 -Scope It
        Should -Invoke Invoke-WebRequest -ModuleName ForemanApi -Times 0 -Scope It
    }

    It 'rejects malformed JSON without echoing payloads or credentials' {
        $request = Get-ApiRequest '{"secret":"synthetic-sensitive-payload",'
        $request.Headers.Authorization = 'Bearer synthetic-token'
        $response = Get-ApiResponse $request
        $errorBody = $response.Body | ConvertFrom-Json
        [int]$response.StatusCode | Should -Be 400
        $errorBody.error.code | Should -BeExactly 'invalid_json'
        $errorBody.error.message | Should -Not -BeNullOrEmpty
        $errorBody.error.correlationId | Should -Match '^[0-9a-f-]{36}$'
        $response.Body | Should -Not -Match 'synthetic-sensitive-payload|synthetic-token'
        $response.Body.Contains($PSScriptRoot) | Should -BeFalse
    }

    It 'rejects a missing or empty request body' -ForEach @(
        @{ bodyCase = 'missing' }
        @{ bodyCase = 'null' }
        @{ bodyCase = 'empty' }
    ) {
        $request = Get-ApiRequest
        switch ($bodyCase) {
            'missing' { $request.Remove('RawBody') }
            'null' { $request.RawBody = $null }
            'empty' { $request.RawBody = '' }
        }
        $response = Get-ApiResponse $request
        [int]$response.StatusCode | Should -Be 400
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'invalid_json'
    }

    It 'rejects an unexpected request-body type instead of coercing it to a string' {
        $request = Get-ApiRequest
        $request.RawBody = @{ changeId = 'CHG001' }
        $response = Get-ApiResponse $request
        [int]$response.StatusCode | Should -Be 400
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'invalid_request'
    }

    It 'rejects schema-invalid changes without duplicating schema rules' {
        $response = Get-ApiResponse (Get-ApiRequest '{"changeId":"CHG001"}')
        [int]$response.StatusCode | Should -Be 400
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'invalid_change'
    }

    It 'rejects unsafe identifier <id>' -ForEach @(
        @{ id = '../outside' }
        @{ id = "CHG001`n" }
        @{ id = ('A' * 129) }
    ) {
        $change = $script:validChange | ConvertFrom-Json
        $change.changeId = $id
        $response = Get-ApiResponse (Get-ApiRequest ($change | ConvertTo-Json -Depth 20))
        [int]$response.StatusCode | Should -Be 400
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'unsafe_change_id'
    }

    It 'rejects unsupported content type and charset' -ForEach @(
        @{ contentType = 'text/plain' }
        @{ contentType = 'application/json; charset=utf-16' }
    ) {
        $request = Get-ApiRequest
        $request.Headers['content-type'] = $contentType
        [int](Get-ApiResponse $request).StatusCode | Should -Be 415
    }

    It 'enforces the actual UTF-8 byte limit without trusting Content-Length' {
        $request = Get-ApiRequest
        $request.Headers['content-length'] = '1'
        $env:FOREMAN_API_MAX_REQUEST_BYTES = '20'
        $response = Get-ApiResponse $request
        [int]$response.StatusCode | Should -Be 413
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'request_too_large'
    }

    It 'counts multibyte UTF-8 bytes and accepts a body exactly at the limit' {
        $change = $script:validChange | ConvertFrom-Json
        $change.description = "Synthetic cafe with a non-ASCII character: $([char]0xE9)"
        $json = $change | ConvertTo-Json -Depth 20
        $byteCount = [Text.Encoding]::UTF8.GetByteCount($json)
        $env:FOREMAN_API_MAX_REQUEST_BYTES = [string]$byteCount
        $request = Get-ApiRequest $json
        $request.Headers['content-length'] = [string]$byteCount
        [int](Get-ApiResponse $request).StatusCode | Should -Be 200
        $env:FOREMAN_API_MAX_REQUEST_BYTES = [string]($byteCount - 1)
        [int](Get-ApiResponse (Get-ApiRequest $json)).StatusCode | Should -Be 413
    }

    It 'accepts UTF-8 byte-array bodies and rejects invalid UTF-8' {
        $request = Get-ApiRequest
        $request.RawBody = [Text.Encoding]::UTF8.GetBytes($script:validChange)
        [int](Get-ApiResponse $request).StatusCode | Should -Be 200
        $request.RawBody = [byte[]](0xff, 0xfe)
        $response = Get-ApiResponse $request
        [int]$response.StatusCode | Should -Be 400
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'invalid_json'
    }

    It 'rejects invalid or mismatched Content-Length <length>' -ForEach @(
        @{ length = '-1' }
        @{ length = '+2' }
        @{ length = 'not-a-number' }
        @{ length = '1' }
        @{ length = '3' }
    ) {
        $request = Get-ApiRequest '{}'
        $request.Headers['content-length'] = $length
        $response = Get-ApiResponse $request
        [int]$response.StatusCode | Should -Be 400
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'invalid_request'
    }

    It 'rejects an oversized declared length before parsing the body' {
        $request = Get-ApiRequest '{}'
        $request.Headers['content-length'] = '21'
        $env:FOREMAN_API_MAX_REQUEST_BYTES = '20'
        [int](Get-ApiResponse $request).StatusCode | Should -Be 413
    }

    It 'rejects unsupported methods' {
        $request = Get-ApiRequest
        $request.Method = 'GET'
        $response = Get-ApiResponse $request
        [int]$response.StatusCode | Should -Be 405
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'method_not_allowed'
    }

    It 'returns a safe error when an internal dependency fails' {
        Mock Invoke-ForemanValidatorProcess -ModuleName ForemanApi { throw 'synthetic-sensitive-payload /internal/path' }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'internal_error'
        $response.Body | Should -Not -Match 'synthetic-sensitive-payload|/internal/path'
    }

    It 'returns a safe error when the validator times out' {
        Mock Invoke-ForemanValidatorProcess -ModuleName ForemanApi { throw 'Schema validator timed out. /internal/path' }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'internal_error'
        $response.Body | Should -Not -Match '/internal/path'
    }

    It 'fails closed for invalid request-size configuration' {
        $env:FOREMAN_API_MAX_REQUEST_BYTES = 'invalid'
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'internal_error'
    }

    It 'returns a safe error when function initialization fails' {
        Mock Import-Module { throw 'synthetic-internal-path' }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'internal_error'
        $response.Body | Should -Not -Match 'synthetic-internal-path'
    }
}

Describe 'Schema validator process lifecycle' {
    BeforeAll {
        function Get-ApiValidatorTestProcess {
            param([string]$Code, [string]$Argument)

            $python = Get-Command python3 -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $python) {
                $python = Get-Command python -CommandType Application -ErrorAction Stop | Select-Object -First 1
            }
            $start = [System.Diagnostics.ProcessStartInfo]::new()
            $start.FileName = $python.Source
            $start.ArgumentList.Add('-c')
            $start.ArgumentList.Add($Code)
            if ($Argument) {
                $start.ArgumentList.Add($Argument)
            }
            $start.UseShellExecute = $false
            $start.RedirectStandardInput = $true
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $process = [System.Diagnostics.Process]::new()
            $process.StartInfo = $start
            return $process
        }
    }

    It 'rejects a real failing validator without returning its stderr' {
        $process = Get-ApiValidatorTestProcess 'import sys; sys.stderr.write("synthetic-secret /internal/path"); sys.exit(2)'
        $module = Get-Module ForemanApi
        { & $module { param($p) Invoke-ForemanValidatorProcess -Process $p -Json '{}' -TimeoutMilliseconds 5000 } $process } |
            Should -Throw '*Schema validator failed*'
    }

    It 'terminates a real validator that stalls <phase>' -ForEach @(
        @{ phase = 'while reading input'; readInput = $false }
        @{ phase = 'after reading input'; readInput = $true }
    ) {
        $pidFile = Join-Path $TestDrive "validator-$readInput.pid"
        $code = 'import os,sys,time; open(sys.argv[1],"w").write(str(os.getpid())); '
        if ($readInput) {
            $code += 'sys.stdin.read(); '
        }
        $code += 'time.sleep(10)'
        $process = Get-ApiValidatorTestProcess -Code $code -Argument $pidFile
        $module = Get-Module ForemanApi
        $clock = [Diagnostics.Stopwatch]::StartNew()
        { & $module { param($p) Invoke-ForemanValidatorProcess -Process $p -Json ('x' * 1048576) -TimeoutMilliseconds 1000 } $process } |
            Should -Throw '*Schema validator timed out*'
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 8
        Test-Path -LiteralPath $pidFile | Should -BeTrue
        $childId = [int](Get-Content -LiteralPath $pidFile -Raw)
        Get-Process -Id $childId -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'Easy Auth context boundary' {
    BeforeAll {
        $script:authVariables = @('FOREMAN_TRUST_EASY_AUTH', 'WEBSITE_AUTH_ENABLED', 'WEBSITE_INSTANCE_ID')
        $script:savedAuthVariables = @{}
        foreach ($name in $script:authVariables) {
            $script:savedAuthVariables[$name] = [Environment]::GetEnvironmentVariable($name)
        }
        $principal = @{
            auth_typ = 'aad'
            claims   = @(@{ typ = 'http://schemas.microsoft.com/ws/2008/06/identity/claims/role'; val = 'Foreman.Review.Submit' })
        } | ConvertTo-Json -Depth 5 -Compress
        $script:principalHeader = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($principal))
    }

    BeforeEach {
        $env:FOREMAN_TRUST_EASY_AUTH = $null
        $env:WEBSITE_AUTH_ENABLED = $null
        $env:WEBSITE_INSTANCE_ID = $null
    }

    AfterAll {
        foreach ($name in $script:authVariables) {
            [Environment]::SetEnvironmentVariable($name, $script:savedAuthVariables[$name])
        }
    }

    It 'does not trust caller-supplied identity headers without the hosting boundary' {
        $request = Get-ApiRequest
        $request.Headers['x-ms-client-principal'] = $script:principalHeader
        (Get-ForemanAuthenticationContext $request).Authenticated | Should -BeFalse
    }

    It 'requires all hosting trust configuration before reading principal claims' -ForEach @(
        @{ missing = 'FOREMAN_TRUST_EASY_AUTH' }
        @{ missing = 'WEBSITE_AUTH_ENABLED' }
        @{ missing = 'WEBSITE_INSTANCE_ID' }
    ) {
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $env:WEBSITE_AUTH_ENABLED = 'true'
        $env:WEBSITE_INSTANCE_ID = 'synthetic-instance'
        [Environment]::SetEnvironmentVariable($missing, $null)
        $request = Get-ApiRequest
        $request.Headers['x-ms-client-principal'] = $script:principalHeader
        (Get-ForemanAuthenticationContext $request).Authenticated | Should -BeFalse
    }

    It 'extracts a mapped role from an Easy Auth principal when the hosting boundary is configured' {
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $env:WEBSITE_AUTH_ENABLED = 'true'
        $env:WEBSITE_INSTANCE_ID = 'synthetic-instance'
        $request = Get-ApiRequest
        $request.Headers['x-ms-client-principal'] = $script:principalHeader
        $identity = Get-ForemanAuthenticationContext $request
        $identity.Authenticated | Should -BeTrue
        $identity.Roles | Should -Contain 'Foreman.Review.Submit'
    }

    It 'rejects a malformed principal' {
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $env:WEBSITE_AUTH_ENABLED = 'true'
        $env:WEBSITE_INSTANCE_ID = 'synthetic-instance'
        $request = Get-ApiRequest
        $request.Headers['x-ms-client-principal'] = 'not-base64'
        (Get-ForemanAuthenticationContext $request).Authenticated | Should -BeFalse
    }
}

Describe 'Health API' {
    It 'returns HTTP 200 and a JSON health response without sensitive data or network calls' {
        Mock Invoke-RestMethod { throw 'Unexpected network request.' }
        Mock Invoke-WebRequest { throw 'Unexpected network request.' }
        $request = @{
            Method = 'GET'
            Headers = @{ Authorization = 'synthetic-credential' }
            Query = @{ secret = 'synthetic-credential' }
        }
        $functionPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'api/Health/run.ps1'
        $previousSecret = [Environment]::GetEnvironmentVariable('FOREMAN_API_TEST_SECRET')
        try {
            [Environment]::SetEnvironmentVariable('FOREMAN_API_TEST_SECRET', 'synthetic-environment-secret')
            $binding = & $functionPath -Request $request
        }
        finally {
            [Environment]::SetEnvironmentVariable('FOREMAN_API_TEST_SECRET', $previousSecret)
        }

        $response = $binding.Value
        $body = $response.Body | ConvertFrom-Json -ErrorAction Stop

        $binding.Name | Should -BeExactly 'Response'
        [int]$response.StatusCode | Should -Be 200
        $response.ContentType | Should -BeExactly 'application/json'
        $body.service | Should -BeExactly 'Foreman-M365'
        $body.apiVersion | Should -BeExactly 'v1'
        $body.status | Should -BeExactly 'healthy'
        @($body.PSObject.Properties.Name | Sort-Object) | Should -Be @('apiVersion', 'service', 'status')
        $response.Body | Should -Not -Match 'synthetic-credential'
        $response.Body | Should -Not -Match 'synthetic-environment-secret'
        $response.Body.Contains($functionPath) | Should -BeFalse
        Should -Invoke Invoke-RestMethod -Times 0 -Scope It
        Should -Invoke Invoke-WebRequest -Times 0 -Scope It
    }

    It 'registers only GET for the health route' {
        $bindingPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'api/Health/function.json'
        $configuration = Get-Content -LiteralPath $bindingPath -Raw | ConvertFrom-Json -ErrorAction Stop
        $trigger = @($configuration.bindings | Where-Object type -eq 'httpTrigger')
        $output = @($configuration.bindings | Where-Object type -eq 'http')

        $trigger.Count | Should -Be 1
        $trigger[0].name | Should -BeExactly 'Request'
        $trigger[0].direction | Should -BeExactly 'in'
        $trigger[0].route | Should -BeExactly 'health'
        @($trigger[0].methods) | Should -HaveCount 1
        $trigger[0].methods[0] | Should -BeExactly 'get'
        $output.Count | Should -Be 1
        $output[0].name | Should -BeExactly 'Response'
        $output[0].direction | Should -BeExactly 'out'
    }
}
