#Requires -Version 7.0
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Pester module mocks and test scopes share explicitly cleaned test state.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseUsingScopeModifierInNewRunspaces', '', Justification = 'Thread jobs receive their inputs through explicit ArgumentList parameters.')]
param()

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

    function Get-ApiAssessment {
        return [pscustomobject]@{
            assessmentId = 'assessment-synthetic-001'
            changeId = 'CHG001'
            recommendation = 'ManualReviewRequired'
            evidenceStatus = 'DocumentationOnly'
            reviewDimensions = @{
                SecurityImpact = 'Concern'
                Scope = 'InsufficientInformation'
                Implementation = 'InsufficientInformation'
                Rollback = 'Concern'
                Validation = 'Concern'
                OperationalReadiness = 'InsufficientInformation'
            }
            findings = @(@{
                id = 'CA-001'
                category = 'SecurityImpact'
                severity = 'High'
                confidence = 'Potential'
                sourceType = 'SubmittedEvidence'
                description = 'Synthetic potential risk.'
                requiredAction = 'Review the proposed change.'
                evidenceRefs = @('change.description')
            })
            requiredActions = @('Review the proposed change.')
            limitations = @('No tenant validation was performed.')
        }
    }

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
        Mock Invoke-ForemanApiReview -ModuleName ForemanApi { Get-ApiAssessment }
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
        Should -Invoke Invoke-ForemanApiReview -ModuleName ForemanApi -Times 0 -Scope It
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

    It 'returns the validated assessment from the review workflow' {
        $response = Get-ApiResponse (Get-ApiRequest)
        $body = $response.Body | ConvertFrom-Json
        [int]$response.StatusCode | Should -Be 200
        $response.ContentType | Should -BeExactly 'application/json'
        $body.changeId | Should -BeExactly 'CHG001'
        $body.assessmentId | Should -BeExactly 'assessment-synthetic-001'
        $body.recommendation | Should -BeExactly 'ManualReviewRequired'
        $body.evidenceStatus | Should -BeExactly 'DocumentationOnly'
        $body.assessment.changeId | Should -BeExactly 'CHG001'
        $body.workflowStatus | Should -BeExactly 'Completed'
        $body.correlationId | Should -Match '^[0-9a-f-]{36}$'
        Should -Invoke Invoke-ForemanApiReview -ModuleName ForemanApi -Times 1 -Scope It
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
        Should -Invoke Invoke-ForemanApiReview -ModuleName ForemanApi -Times 0 -Scope It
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

    It 'applies the overall deadline to change validation' {
        $previousTimeout = $env:FOREMAN_API_TIMEOUT_SECONDS
        $env:FOREMAN_API_TIMEOUT_SECONDS = '1'
        try {
            Mock Test-ForemanChangeSchema -ModuleName ForemanApi {
                Start-Sleep -Milliseconds 1100
                throw 'Synthetic validator timeout'
            }
            $response = Get-ApiResponse (Get-ApiRequest)
            [int]$response.StatusCode | Should -Be 504
            Should -Invoke Test-ForemanChangeSchema -ModuleName ForemanApi -Times 1 -Scope It `
                -ParameterFilter { $TimeoutMilliseconds -le 1000 }
            Should -Invoke Invoke-ForemanApiReview -ModuleName ForemanApi -Times 0 -Scope It
        }
        finally {
            $env:FOREMAN_API_TIMEOUT_SECONDS = $previousTimeout
        }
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

Describe 'API review workflow integration' {
    BeforeAll {
        function Write-ApiWorkflowArtifact {
            param(
                [string]$Directory,
                $Assessment,
                [bool]$WriteAssessment = $true,
                [bool]$WriteReport = $true
            )

            if ($WriteAssessment) {
                $Assessment | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $Directory 'CHG001-assessment.json') -Encoding utf8
            }
            if ($WriteReport) {
                Set-Content -LiteralPath (Join-Path $Directory 'CHG001-review.md') -Value '# Synthetic report' -Encoding utf8
            }
            return [pscustomobject]@{
                workflowStatus = 'Completed'
                changeId = $Assessment.changeId
                assessmentId = $Assessment.assessmentId
                recommendation = $Assessment.recommendation
                evidenceStatus = $Assessment.evidenceStatus
            }
        }

        function Assert-ApiReviewCleaned {
            $global:ForemanApiTestDirectories | Should -HaveCount 1
            [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeFalse
        }

        function Assert-ApiCleanupWarning {
            param($Response)

            $correlationId = ($Response.Body | ConvertFrom-Json).error.correlationId
            @($global:ForemanApiTestWarnings | Where-Object {
                $_ -ceq "Review temporary cleanup failed. Correlation ID: $correlationId"
            }) | Should -HaveCount 1
            $global:ForemanApiTestWarnings -join "`n" | Should -Not -Match 'synthetic-api-secret|/internal/path'
            ($global:ForemanApiTestWarnings -join "`n").Contains($global:ForemanApiTestDirectories[0]) | Should -BeFalse
        }
    }

    BeforeEach {
        $global:ForemanApiTestDirectories = [System.Collections.Generic.List[string]]::new()
        $global:ForemanApiTestWarnings = [System.Collections.Generic.List[string]]::new()
        $script:previousApiKey = $env:AZURE_OPENAI_API_KEY
        $env:AZURE_OPENAI_API_KEY = 'synthetic-api-secret'
        Mock Write-Warning -ModuleName ForemanApi {
            param([string]$Message)
            $global:ForemanApiTestWarnings.Add($Message)
        }
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $true; Roles = @('Foreman.Review.Submit') }
        }
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment (Get-ApiAssessment)
        }
    }

    AfterEach {
        $env:AZURE_OPENAI_API_KEY = $script:previousApiKey
        foreach ($directory in $global:ForemanApiTestDirectories) {
            if ([System.IO.Directory]::Exists($directory)) {
                [System.IO.Directory]::Delete($directory, $true)
            }
        }
        Remove-Variable -Name ForemanApiTestDirectories, ForemanApiTestWarnings, ForemanApiTestFailure `
            -Scope Global -ErrorAction SilentlyContinue
    }

    It 'validates artifacts, returns the assessment, and cleans up after success' {
        $response = Get-ApiResponse (Get-ApiRequest)
        $body = $response.Body | ConvertFrom-Json
        [int]$response.StatusCode | Should -Be 200
        $body.workflowStatus | Should -BeExactly 'Completed'
        $body.assessment.assessmentId | Should -BeExactly 'assessment-synthetic-001'
        $body.assessment.findings[0].evidenceRefs[0] | Should -BeExactly 'change.description'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        Assert-ApiReviewCleaned
        $response.Body | Should -Not -Match 'synthetic-api-secret'
        $response.Body.Contains($global:ForemanApiTestDirectories[0]) | Should -BeFalse
    }

    It 'rejects a mismatched assessment identity and removes temporary files' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $assessment = Get-ApiAssessment
            $assessment.changeId = 'CHG002'
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment $assessment
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 502
        Assert-ApiReviewCleaned
    }

    It 'rejects a missing <artifact> artifact and cleans up' -ForEach @(
        @{ artifact = 'assessment'; writeAssessment = $false; writeReport = $true }
        @{ artifact = 'report'; writeAssessment = $true; writeReport = $false }
    ) {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment (Get-ApiAssessment) `
                -WriteAssessment $writeAssessment -WriteReport $writeReport
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 500
        Assert-ApiReviewCleaned
    }

    It 'rejects an empty Markdown report and cleans up' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $summary = Write-ApiWorkflowArtifact -Directory $Directory -Assessment (Get-ApiAssessment)
            [System.IO.File]::WriteAllText((Join-Path $Directory 'CHG001-review.md'), '')
            return $summary
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 500
        Assert-ApiReviewCleaned
    }

    It 'rejects a schema-invalid assessment and cleans up' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $assessment = Get-ApiAssessment
            $assessment.PSObject.Properties.Remove('reviewDimensions')
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment $assessment
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 502
        Assert-ApiReviewCleaned
    }

    It 'rejects a malformed assessment and cleans up' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $summary = Write-ApiWorkflowArtifact -Directory $Directory -Assessment (Get-ApiAssessment)
            Set-Content -LiteralPath (Join-Path $Directory 'CHG001-assessment.json') -Value '{invalid' -Encoding utf8
            return $summary
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 502
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'invalid_assessment'
        Assert-ApiReviewCleaned
    }

    It 'rejects an evidence-integrity failure and cleans up' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $assessment = Get-ApiAssessment
            $assessment.findings[0].evidenceRefs = @()
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment $assessment
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 502
        Assert-ApiReviewCleaned
    }

    It 'returns a safe error for workflow or reporting failure and cleans up' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            throw 'Synthetic reporting failure with synthetic-api-secret and /internal/path'
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        $response.Body | Should -Not -Match 'synthetic-api-secret|/internal/path'
        Assert-ApiReviewCleaned
    }

    It 'returns 504 for a reliably identified workflow timeout and cleans up' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            throw [TimeoutException]::new('Synthetic timeout')
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 504
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'review_timeout'
        Assert-ApiReviewCleaned
    }

    It 'does not classify untrusted error text as provider throttling' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            throw 'Synthetic provider text: HTTP 429'
        }
        [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 500
        Assert-ApiReviewCleaned
    }

    It 'rejects assessment text containing a configured credential' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $assessment = Get-ApiAssessment
            $assessment.limitations = @('synthetic-api-secret')
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment $assessment
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        $response.Body | Should -Not -Match 'synthetic-api-secret'
        Assert-ApiReviewCleaned
    }

    It 'rejects assessment text containing a case-variant temporary path' {
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            $assessment = Get-ApiAssessment
            $assessment.limitations = @($Directory.ToUpperInvariant())
            Write-ApiWorkflowArtifact -Directory $Directory -Assessment $assessment
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        $response.Body.ToUpperInvariant().Contains($global:ForemanApiTestDirectories[0].ToUpperInvariant()) | Should -BeFalse
        Assert-ApiReviewCleaned
    }

    It 'returns a safe error when temporary directory creation fails' {
        Mock New-ForemanReviewDirectory -ModuleName ForemanApi { throw 'Synthetic failure /internal/path' }
        Mock Remove-ForemanReviewDirectory -ModuleName ForemanApi { throw 'Cleanup must not run.' }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        $response.Body | Should -Not -Match '/internal/path'
        Should -Invoke Invoke-ForemanReviewProcess -ModuleName ForemanApi -Times 0 -Scope It
        Should -Invoke Remove-ForemanReviewDirectory -ModuleName ForemanApi -Times 0 -Scope It
    }

    It 'reports cleanup failure instead of returning success' {
        Mock Remove-ForemanReviewDirectory -ModuleName ForemanApi {
            throw [TimeoutException]::new('Synthetic cleanup error /internal/path synthetic-api-secret')
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'internal_error'
        $response.Body | Should -Not -Match '/internal/path|synthetic-api-secret'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeTrue
        Assert-ApiCleanupWarning $response
    }

    It 'preserves <kind> classification when cleanup also fails' -ForEach @(
        @{ kind = 'workflow failure'; exceptionType = 'workflow'; status = 500; code = 'internal_error' }
        @{ kind = 'invalid assessment'; exceptionType = 'assessment'; status = 502; code = 'invalid_assessment' }
        @{ kind = 'workflow timeout'; exceptionType = 'timeout'; status = 504; code = 'review_timeout' }
    ) {
        $global:ForemanApiTestFailure = switch ($exceptionType) {
            'workflow' { [System.InvalidOperationException]::new('Synthetic workflow error') }
            'assessment' { [System.IO.InvalidDataException]::new('Synthetic assessment error') }
            'timeout' { [System.TimeoutException]::new('Synthetic workflow timeout') }
        }
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            throw $global:ForemanApiTestFailure
        }
        Mock Remove-ForemanReviewDirectory -ModuleName ForemanApi {
            throw 'Synthetic cleanup error /internal/path synthetic-api-secret'
        }
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be $status
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly $code
        $response.Body | Should -Not -Match '/internal/path|synthetic-api-secret|Synthetic workflow'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        Assert-ApiCleanupWarning $response
    }

    It 'rethrows the original exception when cleanup also fails' {
        $global:ForemanApiTestFailure = [System.TimeoutException]::new('Synthetic original timeout')
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            throw $global:ForemanApiTestFailure
        }
        Mock Remove-ForemanReviewDirectory -ModuleName ForemanApi { throw 'Synthetic cleanup error' }
        $caught = $null
        try {
            & (Get-Module ForemanApi) {
                param($json)
                Invoke-ForemanApiReview -Json $json -ChangeId 'CHG001' -ProviderTimeoutSeconds 10 `
                    -TimeoutMilliseconds 10000 -CorrelationId ([guid]::NewGuid())
            } $script:validChange
        }
        catch {
            $caught = $_
        }
        $caught.Exception | Should -BeOfType ([System.TimeoutException])
        [object]::ReferenceEquals($caught.Exception, $global:ForemanApiTestFailure) | Should -BeTrue
        $global:ForemanApiTestWarnings | Should -HaveCount 1
    }

    It 'does not delete an unrelated sibling directory' {
        $sentinel = [System.IO.Directory]::CreateTempSubdirectory('foreman-unrelated-test-').FullName
        try {
            $marker = Join-Path $sentinel 'marker'
            [System.IO.File]::WriteAllText($marker, 'synthetic')
            [int](Get-ApiResponse (Get-ApiRequest)).StatusCode | Should -Be 200
            Assert-ApiReviewCleaned
            [System.IO.File]::ReadAllText($marker) | Should -BeExactly 'synthetic'
        }
        finally {
            [System.IO.Directory]::Delete($sentinel, $true)
        }
    }

    It 'creates unique private directories for concurrent requests' {
        $modulePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'api/Modules/ForemanApi/ForemanApi.psm1'
        $gate = [System.Threading.ManualResetEventSlim]::new($false)
        $jobs = @(
            1..4 | ForEach-Object {
                Start-ThreadJob -ArgumentList $modulePath, $gate -ScriptBlock {
                    param($path, $startGate)
                    Import-Module $path
                    $startGate.Wait()
                    & (Get-Module ForemanApi) { New-ForemanReviewDirectory }
                }
            }
        )
        $directories = @()
        try {
            $gate.Set()
            $directories = @($jobs | Receive-Job -Wait -ErrorAction Stop)
            $directories | Should -HaveCount 4
            @($directories | Sort-Object -Unique) | Should -HaveCount 4
            if (-not $IsWindows) {
                foreach ($directory in $directories) {
                    [int][System.IO.File]::GetUnixFileMode($directory) | Should -Be 448
                }
            }
        }
        finally {
            foreach ($directory in $directories) {
                if ([System.IO.Directory]::Exists($directory)) {
                    [System.IO.Directory]::Delete($directory, $true)
                }
            }
            $jobs | Remove-Job -Force
            $gate.Dispose()
        }
    }
}

Describe 'Cleanup warning stream' {
    It 'logs the cleanup failure without masking a timeout when warnings are configured to stop' {
        $global:ForemanApiTestDirectories = [System.Collections.Generic.List[string]]::new()
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $true; Roles = @('Foreman.Review.Submit') }
        }
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi {
            param($Directory)
            $global:ForemanApiTestDirectories.Add($Directory)
            throw [System.TimeoutException]::new('Synthetic timeout')
        }
        Mock Remove-ForemanReviewDirectory -ModuleName ForemanApi { throw 'Synthetic cleanup error /internal/path' }
        $previousWarningPreference = $WarningPreference
        try {
            $WarningPreference = 'Stop'
            $records = @(Get-ApiResponse (Get-ApiRequest) 3>&1)
            $warnings = @($records | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $response = @($records | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] })
            $warnings | Should -HaveCount 1
            $response | Should -HaveCount 1
            [int]$response[0].StatusCode | Should -Be 504
            $correlationId = ($response[0].Body | ConvertFrom-Json).error.correlationId
            $warnings[0].Message | Should -BeExactly "Review temporary cleanup failed. Correlation ID: $correlationId"
            $warnings[0].Message | Should -Not -Match '/internal/path'
        }
        finally {
            $WarningPreference = $previousWarningPreference
            foreach ($directory in $global:ForemanApiTestDirectories) {
                if ([System.IO.Directory]::Exists($directory)) {
                    [System.IO.Directory]::Delete($directory, $true)
                }
            }
            Remove-Variable -Name ForemanApiTestDirectories -Scope Global -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Isolated workflow subprocess' {
    BeforeAll {
        function New-ApiOfflineWorkflow {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'The test fixture must be created unconditionally.')]
            param([string]$Destination)

            $root = Split-Path -Parent $PSScriptRoot
            New-Item -ItemType Directory -Path $Destination | Out-Null
            Copy-Item -Path (Join-Path $root 'src'), (Join-Path $root 'schemas'), `
                (Join-Path $root 'agent'), (Join-Path $root 'policies') -Destination $Destination -Recurse
            $env:FOREMAN_TEST_ASSESSMENT = Join-Path $Destination 'synthetic-assessment.json'
            Get-ApiAssessment | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $env:FOREMAN_TEST_ASSESSMENT -Encoding utf8
            $env:FOREMAN_TEST_RECORDS = Join-Path $Destination 'provider-records'
            New-Item -ItemType Directory -Path $env:FOREMAN_TEST_RECORDS | Out-Null
            $provider = @'
function Invoke-RestMethod {
    [CmdletBinding()]
    param($Method, $Uri, $Headers, $Body, $TimeoutSec)
    $record = @{
        directory = $env:TEMP
        request = $Body
    } | ConvertTo-Json -Compress
    $recordPath = Join-Path $env:FOREMAN_TEST_RECORDS ("$([guid]::NewGuid().ToString('N')).json")
    [System.IO.File]::WriteAllText($recordPath, $record)
    if ($env:FOREMAN_TEST_GATE -eq 'true') {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (@(Get-ChildItem -LiteralPath $env:FOREMAN_TEST_RECORDS -Filter '*.json').Count -lt 2) {
            if ($clock.Elapsed.TotalSeconds -gt 25) {
                throw 'Synthetic concurrency gate timed out.'
            }
            Start-Sleep -Milliseconds 100
        }
    }
    switch ($env:FOREMAN_TEST_PROVIDER_MODE) {
        'timeout' { throw [TimeoutException]::new('Synthetic cancellation and timeout synthetic-key /internal/path') }
        'nested-timeout' {
            throw [System.Threading.Tasks.TaskCanceledException]::new(
                'Synthetic cancellation', [TimeoutException]::new('Synthetic provider timeout')
            )
        }
        'timeout-text' { throw [InvalidOperationException]::new('Synthetic timeout synthetic-key /internal/path') }
        'cancelled' { throw [System.Threading.Tasks.TaskCanceledException]::new('Synthetic timeout') }
        'error' { throw [InvalidOperationException]::new('Synthetic failure synthetic-key /internal/path') }
        'invaliddata' { throw [System.IO.InvalidDataException]::new('Synthetic provider failure synthetic-key /internal/path') }
        'malformed' {
            return [pscustomobject]@{
                choices = @([pscustomobject]@{
                    finish_reason = 'stop'
                    message = [pscustomobject]@{ content = '{not-json' }
                })
            }
        }
    }
    return [pscustomobject]@{
        choices = @([pscustomobject]@{
            finish_reason = 'stop'
            message = [pscustomobject]@{ content = (Get-Content -LiteralPath $env:FOREMAN_TEST_ASSESSMENT -Raw) }
        })
    }
}
'@
            $workflow = Get-Content -LiteralPath (Join-Path $root 'Invoke-Foreman.ps1') -Raw
            $workflow = $workflow.Replace("`$ErrorActionPreference = 'Stop'", "$provider`n`$ErrorActionPreference = 'Stop'")
            Set-Content -LiteralPath (Join-Path $Destination 'Invoke-Foreman.ps1') -Value $workflow -Encoding utf8
        }

        function Invoke-ApiWorkflowWrapper {
            param([string]$WorkflowRoot, [string]$OutputDirectory)

            $root = Split-Path -Parent $PSScriptRoot
            $start = [System.Diagnostics.ProcessStartInfo]::new()
            $start.FileName = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
            foreach ($argument in @(
                '-NoLogo', '-NoProfile', '-NonInteractive', '-File',
                (Join-Path $root 'api/ReviewSubmission/Invoke-ReviewWorkflow.ps1'),
                '-WorkflowPath', (Join-Path $WorkflowRoot 'Invoke-Foreman.ps1'),
                '-ChangeFile', (Join-Path $root 'examples/changes/CHG001-ca-exclusion.json'),
                '-OutputDirectory', $OutputDirectory, '-TimeoutSeconds', '30'
            )) {
                $start.ArgumentList.Add($argument)
            }
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $process = [System.Diagnostics.Process]::new()
            $process.StartInfo = $start
            try {
                if (-not $process.Start()) {
                    throw 'Could not start workflow wrapper.'
                }
                $stdout = $process.StandardOutput.ReadToEndAsync()
                $stderr = $process.StandardError.ReadToEndAsync()
                if (-not $process.WaitForExit(30000)) {
                    $process.Kill($true)
                    throw 'Workflow wrapper test timed out.'
                }
                return [pscustomobject]@{
                    ExitCode = $process.ExitCode
                    Stdout = $stdout.GetAwaiter().GetResult()
                    Stderr = $stderr.GetAwaiter().GetResult()
                }
            }
            finally {
                $process.Dispose()
            }
        }
    }

    BeforeEach {
        $script:savedWorkflowEnvironment = @{}
        foreach ($name in @(
            'AZURE_OPENAI_ENDPOINT', 'AZURE_OPENAI_DEPLOYMENT', 'AZURE_OPENAI_API_VERSION',
            'AZURE_OPENAI_API_KEY', 'AZURE_OPENAI_AUTH_TOKEN', 'FOREMAN_TEST_ASSESSMENT',
            'FOREMAN_TEST_RECORDS', 'FOREMAN_TEST_GATE', 'FOREMAN_TEST_PROVIDER_MODE',
            'FOREMAN_TRUST_EASY_AUTH', 'WEBSITE_AUTH_ENABLED', 'WEBSITE_INSTANCE_ID',
            'FOREMAN_API_TIMEOUT_SECONDS', 'FOREMAN_API_PROVIDER_TIMEOUT_SECONDS'
        )) {
            $script:savedWorkflowEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
        }
        $env:AZURE_OPENAI_ENDPOINT = 'https://synthetic.openai.azure.com'
        $env:AZURE_OPENAI_DEPLOYMENT = 'synthetic'
        $env:AZURE_OPENAI_API_KEY = 'synthetic-key'
        $env:AZURE_OPENAI_AUTH_TOKEN = $null
        $env:FOREMAN_API_TIMEOUT_SECONDS = $null
        $env:FOREMAN_API_PROVIDER_TIMEOUT_SECONDS = $null
        $env:FOREMAN_TEST_GATE = $null
        $env:FOREMAN_TEST_PROVIDER_MODE = $null
        $global:ForemanApiTestDirectories = [System.Collections.Generic.List[string]]::new()
        Mock Get-ForemanAuthenticationContext -ModuleName ForemanApi {
            [pscustomobject]@{ Authenticated = $true; Roles = @('Foreman.Review.Submit') }
        }
        Mock Get-ForemanReviewRoot -ModuleName ForemanApi { $global:ForemanApiTestRoot }
        Mock New-ForemanReviewDirectory -ModuleName ForemanApi {
            $directory = [System.IO.Directory]::CreateTempSubdirectory('foreman-review-test-').FullName
            $global:ForemanApiTestDirectories.Add($directory)
            return $directory
        }
    }

    AfterEach {
        foreach ($name in $script:savedWorkflowEnvironment.Keys) {
            [Environment]::SetEnvironmentVariable($name, $script:savedWorkflowEnvironment[$name])
        }
        foreach ($directory in $global:ForemanApiTestDirectories) {
            if ([System.IO.Directory]::Exists($directory)) {
                [System.IO.Directory]::Delete($directory, $true)
            }
        }
        Remove-Variable -Name ForemanApiTestDirectories, ForemanApiTestRoot -Scope Global -ErrorAction SilentlyContinue
    }

    It 'executes the real CLI and reporting in a child with a synthetic offline provider' {
        $global:ForemanApiTestRoot = Join-Path $TestDrive 'workflow'
        New-ApiOfflineWorkflow -Destination $global:ForemanApiTestRoot

        $wrapper = Invoke-ApiWorkflowWrapper -WorkflowRoot $global:ForemanApiTestRoot `
            -OutputDirectory (Join-Path $TestDrive 'wrapper-success')
        $wrapper.ExitCode | Should -Be 0
        ($wrapper.Stdout | ConvertFrom-Json).changeId | Should -BeExactly 'CHG001'
        $wrapper.Stderr | Should -BeNullOrEmpty
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 200
        $body = $response.Body | ConvertFrom-Json
        $body.assessment.assessmentId | Should -BeExactly 'assessment-synthetic-001'
        $body.assessment.changeId | Should -BeExactly 'CHG001'
        $body.correlationId | Should -Match '^[0-9a-f-]{36}$'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeFalse
        $response.Body | Should -Not -Match 'synthetic-key'
        $response.Body | Should -Not -Match '"choices"|finish_reason'
        $response.Body.Contains($global:ForemanApiTestDirectories[0]) | Should -BeFalse
        $response.Body.Contains($global:ForemanApiTestRoot) | Should -BeFalse
        $records = @(Get-ChildItem -LiteralPath $env:FOREMAN_TEST_RECORDS -Filter '*.json')
        $records | Should -HaveCount 2
        $providerRequest = (Get-Content -LiteralPath $records[0].FullName -Raw | ConvertFrom-Json).request | ConvertFrom-Json
        $providerRequest.messages[1].content | Should -Match '"changeId":"CHG001"'
    }

    It 'fails safely when the actual workflow receives <kind> from the provider' -ForEach @(
        @{ kind = 'a schema-invalid assessment'; failure = 'schema'; exitCode = 2; status = 502; code = 'invalid_assessment' }
        @{ kind = 'an evidence-integrity failure'; failure = 'evidence'; exitCode = 2; status = 502; code = 'invalid_assessment' }
        @{ kind = 'an assessment for another change'; failure = 'identity'; exitCode = 2; status = 502; code = 'invalid_assessment' }
        @{ kind = 'malformed assessment JSON'; failure = 'malformed'; exitCode = 2; status = 502; code = 'invalid_assessment' }
        @{ kind = 'a provider timeout'; failure = 'timeout'; exitCode = 3; status = 504; code = 'review_timeout' }
        @{ kind = 'a timeout wrapped in cancellation'; failure = 'nested-timeout'; exitCode = 3; status = 504; code = 'review_timeout' }
        @{ kind = 'an untyped timeout message'; failure = 'timeout-text'; exitCode = 1; status = 500; code = 'internal_error' }
        @{ kind = 'a cancellation'; failure = 'cancelled'; exitCode = 1; status = 500; code = 'internal_error' }
        @{ kind = 'an unclassified provider failure'; failure = 'error'; exitCode = 1; status = 500; code = 'internal_error' }
        @{ kind = 'a provider InvalidDataException'; failure = 'invaliddata'; exitCode = 1; status = 500; code = 'internal_error' }
    ) {
        $global:ForemanApiTestRoot = Join-Path $TestDrive "workflow-$failure"
        New-ApiOfflineWorkflow -Destination $global:ForemanApiTestRoot
        $assessment = Get-ApiAssessment
        switch ($failure) {
            'schema' { $assessment.PSObject.Properties.Remove('reviewDimensions') }
            'evidence' { $assessment.findings[0].evidenceRefs = @() }
            'identity' { $assessment.changeId = 'CHG002' }
            'timeout' { $env:FOREMAN_TEST_PROVIDER_MODE = 'timeout' }
            'nested-timeout' { $env:FOREMAN_TEST_PROVIDER_MODE = 'nested-timeout' }
            'timeout-text' { $env:FOREMAN_TEST_PROVIDER_MODE = 'timeout-text' }
            'cancelled' { $env:FOREMAN_TEST_PROVIDER_MODE = 'cancelled' }
            'error' { $env:FOREMAN_TEST_PROVIDER_MODE = 'error' }
            'invaliddata' { $env:FOREMAN_TEST_PROVIDER_MODE = 'invaliddata' }
            'malformed' { $env:FOREMAN_TEST_PROVIDER_MODE = 'malformed' }
        }
        $assessment | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $env:FOREMAN_TEST_ASSESSMENT -Encoding utf8
        $wrapper = Invoke-ApiWorkflowWrapper -WorkflowRoot $global:ForemanApiTestRoot `
            -OutputDirectory (Join-Path $TestDrive "wrapper-$failure")
        $wrapper.ExitCode | Should -Be $exitCode
        $wrapper.Stdout | Should -BeNullOrEmpty
        $wrapper.Stderr | Should -BeExactly 'Review workflow failed.'
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be $status
        $body = $response.Body | ConvertFrom-Json
        $body.error.code | Should -BeExactly $code
        $body.PSObject.Properties['assessment'] | Should -BeNullOrEmpty
        $response.Body | Should -Not -Match 'synthetic-key|/internal/path|finish_reason|choices'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        $response.Body.Contains($global:ForemanApiTestDirectories[0]) | Should -BeFalse
        [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeFalse
        @(Get-ChildItem -LiteralPath $env:FOREMAN_TEST_RECORDS -Filter '*.json') | Should -HaveCount 2
    }

    It 'maps an unknown child exit code to a safe HTTP 500' {
        $global:ForemanApiTestRoot = Join-Path $TestDrive 'unknown-exit'
        New-Item -ItemType Directory -Path $global:ForemanApiTestRoot | Out-Null
        @'
param($ChangeFile, $OutputDirectory, $TimeoutSeconds)
[System.Environment]::Exit(17)
'@ | Set-Content -LiteralPath (Join-Path $global:ForemanApiTestRoot 'Invoke-Foreman.ps1') -Encoding utf8
        $wrapper = Invoke-ApiWorkflowWrapper -WorkflowRoot $global:ForemanApiTestRoot `
            -OutputDirectory (Join-Path $TestDrive 'wrapper-unknown')
        $wrapper.ExitCode | Should -Be 17
        $wrapper.Stdout | Should -BeNullOrEmpty
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        ($response.Body | ConvertFrom-Json).error.code | Should -BeExactly 'internal_error'
        $response.Body | Should -Not -Match 'synthetic-key|unknown-exit'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeFalse
    }

    It 'isolates overlapping authorized submissions with the same change ID' {
        $root = Split-Path -Parent $PSScriptRoot
        $global:ForemanApiTestRoot = Join-Path $TestDrive 'concurrent-workflow'
        New-ApiOfflineWorkflow -Destination $global:ForemanApiTestRoot
        $stagedApi = Join-Path $global:ForemanApiTestRoot 'api'
        New-Item -ItemType Directory -Path $stagedApi | Out-Null
        Copy-Item -Path (Join-Path $root 'api/Modules'), (Join-Path $root 'api/ReviewSubmission') -Destination $stagedApi -Recurse
        $module = Join-Path $stagedApi 'Modules/ForemanApi/ForemanApi.psm1'
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $env:FOREMAN_TEST_GATE = 'true'
        $principal = @{ auth_typ = 'aad'; claims = @(@{ typ = 'roles'; val = 'Foreman.Review.Submit' }) } |
            ConvertTo-Json -Depth 5 -Compress
        $header = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($principal))
        $jobs = @(
            1..2 | ForEach-Object {
                Start-ThreadJob -ArgumentList $module, $script:validChange, $header -ScriptBlock {
                    param($modulePath, $json, $identityHeader)
                    Import-Module $modulePath -Force
                    Invoke-ForemanSubmission -Request @{
                        Method = 'POST'
                        Headers = @{ 'content-type' = 'application/json'; 'x-ms-client-principal' = $identityHeader }
                        RawBody = $json
                    }
                }
            }
        )
        try {
            $responses = @($jobs | Receive-Job -Wait -ErrorAction Stop)
            $responses | Should -HaveCount 2
            @($responses | Where-Object StatusCode -EQ 200) | Should -HaveCount 2
            foreach ($response in $responses) {
                ($response.Body | ConvertFrom-Json).assessment.changeId | Should -BeExactly 'CHG001'
            }
            $records = @(Get-ChildItem -LiteralPath $env:FOREMAN_TEST_RECORDS -Filter '*.json' |
                ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json })
            $records | Should -HaveCount 2
            @($records.directory | Sort-Object -Unique) | Should -HaveCount 2
            foreach ($directory in $records.directory) {
                [System.IO.Directory]::Exists($directory) | Should -BeFalse
                foreach ($response in $responses) {
                    $response.Body.Contains($directory) | Should -BeFalse
                }
            }
        }
        finally {
            $jobs | Remove-Job -Force
        }
    }

    It 'returns a safe error and removes artifacts when real workflow configuration is missing' {
        $global:ForemanApiTestRoot = Split-Path -Parent $PSScriptRoot
        $env:AZURE_OPENAI_ENDPOINT = $null
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 500
        $response.Body | Should -Not -Match 'synthetic-key|AZURE_OPENAI|/internal/path'
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeFalse
    }

    It 'terminates a real child workflow on timeout and removes its directory' {
        $global:ForemanApiTestRoot = Join-Path $TestDrive 'slow-workflow'
        New-Item -ItemType Directory -Path $global:ForemanApiTestRoot | Out-Null
        $marker = Join-Path $global:ForemanApiTestRoot 'child-pid'
        $env:FOREMAN_TEST_ASSESSMENT = $marker
        @'
param($ChangeFile, $OutputDirectory, $TimeoutSeconds)
[System.IO.File]::WriteAllText($env:FOREMAN_TEST_ASSESSMENT, [string]$PID)
Start-Sleep -Seconds 60
'@ | Set-Content -LiteralPath (Join-Path $global:ForemanApiTestRoot 'Invoke-Foreman.ps1') -Encoding utf8
        $env:FOREMAN_API_TIMEOUT_SECONDS = '4'
        $response = Get-ApiResponse (Get-ApiRequest)
        [int]$response.StatusCode | Should -Be 504
        $childId = [int](Get-Content -LiteralPath $marker -Raw -ErrorAction Stop)
        Get-Process -Id $childId -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        $global:ForemanApiTestDirectories | Should -HaveCount 1
        [System.IO.Directory]::Exists($global:ForemanApiTestDirectories[0]) | Should -BeFalse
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

Describe 'Synthetic Easy Auth principal interpretation' {
    BeforeAll {
        $script:authVariables = @('FOREMAN_TRUST_EASY_AUTH', 'WEBSITE_AUTH_ENABLED', 'WEBSITE_INSTANCE_ID')
        $script:savedAuthVariables = @{}
        foreach ($name in $script:authVariables) {
            $script:savedAuthVariables[$name] = [Environment]::GetEnvironmentVariable($name)
        }
        function ConvertTo-PrincipalHeader {
            param([string]$Json)

            return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Json))
        }
    }

    BeforeEach {
        $env:FOREMAN_TRUST_EASY_AUTH = $null
        $env:WEBSITE_AUTH_ENABLED = $null
        $env:WEBSITE_INSTANCE_ID = $null
        Mock Invoke-ForemanReviewProcess -ModuleName ForemanApi { throw 'Review must not run.' }
        Mock Test-ForemanChangeSchema -ModuleName ForemanApi { throw 'Schema validation must not run.' }
    }

    AfterAll {
        foreach ($name in $script:authVariables) {
            [Environment]::SetEnvironmentVariable($name, $script:savedAuthVariables[$name])
        }
    }

    It 'rejects trust flag <flag> with an otherwise valid synthetic principal' -ForEach @(
        @{ flag = 'missing'; trust = $null }
        @{ flag = 'false'; trust = 'false' }
        @{ flag = 'case mismatch'; trust = 'True' }
    ) {
        $env:FOREMAN_TRUST_EASY_AUTH = $trust
        $request = Get-ApiRequest
        $request.Headers['x-ms-client-principal'] = ConvertTo-PrincipalHeader '{"auth_typ":"aad","claims":[{"typ":"roles","val":"Foreman.Review.Submit"}]}'
        (Get-ForemanAuthenticationContext $request).Authenticated | Should -BeFalse
        [int](Get-ApiResponse $request).StatusCode | Should -Be 401
        Should -Invoke Test-ForemanChangeSchema -ModuleName ForemanApi -Times 0 -Scope It
        Should -Invoke Invoke-ForemanReviewProcess -ModuleName ForemanApi -Times 0 -Scope It
    }

    It 'rejects <condition> before validation or review' -ForEach @(
        @{ condition = 'missing principal header'; header = $null; raw = $true }
        @{ condition = 'invalid Base64'; header = 'not-base64'; raw = $true }
        @{ condition = 'invalid JSON'; header = '{invalid'; raw = $false }
        @{ condition = 'unsupported authentication type'; header = '{"auth_typ":"other","claims":[]}'; raw = $false }
        @{ condition = 'missing claims'; header = '{"auth_typ":"aad"}'; raw = $false }
        @{ condition = 'claims as an object'; header = '{"auth_typ":"aad","claims":{"typ":"roles","val":"Foreman.Review.Submit"}}'; raw = $false }
        @{ condition = 'claims as a string'; header = '{"auth_typ":"aad","claims":"roles"}'; raw = $false }
        @{ condition = 'a claim with an array value'; header = '{"auth_typ":"aad","claims":[{"typ":"roles","val":["Foreman.Review.Submit"]}]}'; raw = $false }
        @{ condition = 'a claim missing a value'; header = '{"auth_typ":"aad","claims":[{"typ":"roles"}]}'; raw = $false }
        @{ condition = 'a malformed claim beside a valid role'; header = '{"auth_typ":"aad","claims":[{"typ":"roles","val":"Foreman.Review.Submit"},{"typ":"roles","val":42}]}'; raw = $false }
        @{ condition = 'a non-object claim'; header = '{"auth_typ":"aad","claims":["roles"]}'; raw = $false }
    ) {
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $request = Get-ApiRequest
        if ($null -ne $header) {
            $request.Headers['x-ms-client-principal'] = if ($raw) { $header } else { ConvertTo-PrincipalHeader $header }
        }
        (Get-ForemanAuthenticationContext $request).Authenticated | Should -BeFalse
        [int](Get-ApiResponse $request).StatusCode | Should -Be 401
        Should -Invoke Test-ForemanChangeSchema -ModuleName ForemanApi -Times 0 -Scope It
        Should -Invoke Invoke-ForemanReviewProcess -ModuleName ForemanApi -Times 0 -Scope It
    }

    It 'rejects <condition> with 403 before validation or review' -ForEach @(
        @{ condition = 'no role'; claims = '[]' }
        @{ condition = 'an incorrect role'; claims = '[{"typ":"roles","val":"Other.Role"}]' }
        @{ condition = 'a role case mismatch'; claims = '[{"typ":"roles","val":"foreman.review.submit"}]' }
        @{ condition = 'a role claim type case mismatch'; claims = '[{"typ":"Roles","val":"Foreman.Review.Submit"}]' }
    ) {
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $request = Get-ApiRequest
        $request.Headers['x-ms-client-principal'] = ConvertTo-PrincipalHeader "{`"auth_typ`":`"aad`",`"claims`":$claims}"
        (Get-ForemanAuthenticationContext $request).Authenticated | Should -BeTrue
        [int](Get-ApiResponse $request).StatusCode | Should -Be 403
        Should -Invoke Test-ForemanChangeSchema -ModuleName ForemanApi -Times 0 -Scope It
        Should -Invoke Invoke-ForemanReviewProcess -ModuleName ForemanApi -Times 0 -Scope It
    }

    It 'passes supported role claim <type> to request validation without Azure hosting variables' -ForEach @(
        @{ type = 'roles' }
        @{ type = 'http://schemas.microsoft.com/ws/2008/06/identity/claims/role' }
    ) {
        $env:FOREMAN_TRUST_EASY_AUTH = 'true'
        $request = Get-ApiRequest '{malformed'
        $principal = @{ auth_typ = 'aad'; claims = @(
            @{ typ = 'roles'; val = 'Other.Role' }
            @{ typ = $type; val = 'Foreman.Review.Submit' }
        ) } | ConvertTo-Json -Depth 5 -Compress
        $request.Headers['x-ms-client-principal'] = ConvertTo-PrincipalHeader $principal
        $identity = Get-ForemanAuthenticationContext $request
        $identity.Authenticated | Should -BeTrue
        $identity.Roles | Should -HaveCount 2
        [int](Get-ApiResponse $request).StatusCode | Should -Be 400
        Should -Invoke Test-ForemanChangeSchema -ModuleName ForemanApi -Times 0 -Scope It
        Should -Invoke Invoke-ForemanReviewProcess -ModuleName ForemanApi -Times 0 -Scope It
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
