#Requires -Version 7.0
param($Request)

try {
    Import-Module (Join-Path $PSScriptRoot '../Modules/ForemanApi/ForemanApi.psm1') -ErrorAction Stop
    $result = Invoke-ForemanSubmission -Request $Request
}
catch {
    $correlationId = [guid]::NewGuid().ToString()
    Write-Warning "Review submission failed. Correlation ID: $correlationId"
    $result = @{
        StatusCode = 500
        Body = ([ordered]@{
            error = [ordered]@{
                code = 'internal_error'
                message = 'The request could not be processed.'
                correlationId = $correlationId
            }
        } | ConvertTo-Json -Compress)
    }
}

Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
    StatusCode = $result.StatusCode
    ContentType = 'application/json'
    Body = $result.Body
})
