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
