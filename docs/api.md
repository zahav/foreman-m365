# API foundation

The PowerShell Azure Functions project provides a local HTTP health endpoint. It does not invoke Foreman's review workflow or any external service.

## Prerequisites

- PowerShell 7
- Azure Functions runtime v4 and Azure Functions Core Tools v4

The Functions host may download its standard extension bundle on first startup. No Azure credentials or storage emulator are needed for this HTTP-only endpoint.

## Run locally

From the repository root:

```powershell
Copy-Item ./api/local.settings.example.json ./api/local.settings.json
Set-Location ./api
func start
```

In another terminal:

```powershell
Invoke-RestMethod http://localhost:7071/api/health
```

The endpoint returns HTTP 200 and JSON:

```json
{
  "service": "Foreman-M365",
  "apiVersion": "v1",
  "status": "healthy"
}
```

`local.settings.json` is ignored by Git. Do not put credentials in the example file.

## Limitations

The anonymous health endpoint is for local runtime verification only. It does not check Azure OpenAI, Microsoft Graph, or any other dependency, and it is not an authenticated or production-ready endpoint. Do not expose this project publicly as-is.

An authenticated review endpoint is planned but is not implemented. There is no API Management, Entra authentication, review invocation, or persistence in this foundation.

Run the offline tests from the repository root with `Invoke-Pester ./tests -Output Detailed`.
