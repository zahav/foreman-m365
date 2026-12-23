# Azure OpenAI review runner

`src/Review/Invoke-ForemanReview.ps1` sends a validated Microsoft 365 change request to Azure OpenAI and produces a structured Foreman assessment.

The runner is used by the local PowerShell workflow and the experimental Azure Functions API. For normal use, start with [the local workflow](local-workflow.md).

## Configuration

Set the Azure OpenAI environment variables in your PowerShell session:

```powershell
$env:AZURE_OPENAI_ENDPOINT = 'https://resource.openai.azure.com'
$env:AZURE_OPENAI_DEPLOYMENT = 'deployment-name'
$env:AZURE_OPENAI_API_VERSION = '2024-10-21'
$env:AZURE_OPENAI_API_KEY = 'your-api-key'
```

Alternatively, use a pre-obtained Microsoft Entra bearer token:

```powershell
$env:AZURE_OPENAI_AUTH_TOKEN = 'your-access-token'
```

The bearer token takes precedence when both credentials are configured.

The runner does not acquire or refresh tokens. Managed identity authentication is not implemented. Keep credentials out of source control and use approved secret management for hosted deployments.

## Direct execution

From the repository root:

```powershell
./src/Review/Invoke-ForemanReview.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -OutputFile ./local/actual-results/CHG001-actual.json `
    -TimeoutSeconds 120
```

The runner loads the review policy and AI instructions, submits the change and saves the validated assessment.

Expected-result fixtures are never included in model requests.

For assessment validation, Markdown reporting and output handling, use the [complete local workflow](local-workflow.md).

## Structured outputs and validation

The runner uses Azure OpenAI Chat Completions with `response_format` and strict `json_schema` output.

Returned assessments must pass:

- JSON parsing and assessment schema validation.
- Submitted change identity verification.
- Evidence-integrity and traceability checks.
- Rejection of unsupported verified-configuration claims.

Model output is not independently verified tenant evidence. Passing validation does not establish semantic correctness.

## Model compatibility

The default API version is `2024-10-21`. Compatibility with newer models is not guaranteed.

The provider schema currently includes constraints such as `minLength`, which may be unsupported by Azure OpenAI structured outputs.

**Compatibility of the exact provider request remains unverified.**

Before adopting a model, test the complete request using synthetic data and verify structured-output acceptance, assessment validation, latency and quota.

Do not weaken Foreman's local assessment schema to accommodate provider limitations.

See [API deployment](api-deployment.md) for the deployment compatibility requirements.

## Tests and limitations

Run offline tests:

```powershell
Invoke-Pester ./tests -Output Detailed
```

The tests use synthetic changes and controlled provider responses. They do not establish live Azure OpenAI compatibility.

Current limitations:

- API-key or pre-obtained bearer-token authentication only.
- No automatic token refresh, retries, response caching or token accounting.
- No independent tenant configuration verification.
- No automated semantic verification of AI findings.
- Assessments are advisory and require human review.

See [HTTP API](api.md) for hosted execution and error handling.