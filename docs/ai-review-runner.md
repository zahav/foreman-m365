# Azure OpenAI review runner

`src/Review/Invoke-ForemanReview.ps1` sends one synthetic or local change JSON file to
Azure OpenAI Chat Completions and saves a structured Foreman assessment locally.

## Configuration

Set environment variables for the MVP:

```powershell
$env:AZURE_OPENAI_ENDPOINT = 'https://YOUR-RESOURCE.openai.azure.com'
$env:AZURE_OPENAI_DEPLOYMENT = 'YOUR-DEPLOYMENT'
$env:AZURE_OPENAI_API_VERSION = '2024-10-21'
$env:AZURE_OPENAI_AUTH_TOKEN = 'YOUR-BEARER-TOKEN'
```

For API-key authentication:

```powershell
$env:AZURE_OPENAI_API_KEY = 'YOUR-API-KEY'
```

The runner prefers `AZURE_OPENAI_AUTH_TOKEN` and falls back to
`AZURE_OPENAI_API_KEY`. A bearer token must already contain the final Microsoft Entra
access token. The runner does not acquire or refresh Entra credentials.

Never add credentials to source control or prompt text. The runner never writes
authentication headers or secret values to output.

## Run CHG001

```powershell
./src/Review/Invoke-ForemanReview.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -OutputFile ./local/actual-results/CHG001-actual.json `
    -TimeoutSeconds 120
```

The runner validates the change, loads the Foreman instructions and review policy,
and sends no expected-result fixture. Azure OpenAI is instructed to return JSON
matching the existing change-assessment contract with `strict: true`.

The returned JSON is parsed, schema-validated, checked for the submitted change ID,
limited to documentation/incomplete evidence for this v0.1 workflow, and checked for
traceable finding evidence. Unsupported AI-generated verified claims are rejected.

## Tests

```powershell
Invoke-Pester ./tests -Output Detailed
```

The Pester suite mocks `Invoke-RestMethod`; it does not require Azure access or paid
model calls.

## Known limitations

- API-key and pre-obtained bearer-token authentication are the only MVP methods.
- The runner does not obtain or refresh Microsoft Entra tokens.
- Azure OpenAI deployment/model support for `response_format/json_schema` can vary.
- Provider responses are never treated as tenant facts.
- The runner has no retry, response caching, token accounting, or semantic review.
- Output is advisory and requires human review.
