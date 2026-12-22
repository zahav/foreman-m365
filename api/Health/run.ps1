param($Request)

$body = [ordered]@{
    service = 'Foreman-M365'
    apiVersion = 'v1'
    status = 'healthy'
} | ConvertTo-Json -Compress

Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
    StatusCode = [System.Net.HttpStatusCode]::OK
    ContentType = 'application/json'
    Body = $body
})
