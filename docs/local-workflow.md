# Local review workflow

## Prerequisites

- PowerShell 7+
- Python 3 with the existing `jsonschema` package
- Azure OpenAI configuration when running a live review

## Configuration

Set the existing runner variables before execution:

```powershell
$env:AZURE_OPENAI_ENDPOINT = 'https://resource.openai.azure.com'
$env:AZURE_OPENAI_DEPLOYMENT = 'deployment-name'
$env:AZURE_OPENAI_API_VERSION = '2024-10-21'
$env:AZURE_OPENAI_API_KEY = '...'
```

Bearer-token authentication can use `AZURE_OPENAI_AUTH_TOKEN` instead of the API key. Authentication precedence remains unchanged from the existing runner.

## Single-command execution

```powershell
./Invoke-Foreman.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -OutputDirectory ./local/reviews/CHG001
```

The command invokes the existing Azure OpenAI runner, validates the assessment, and generates the Markdown report. Optional `-Endpoint`, `-Deployment`, `-ApiVersion`, and `-TimeoutSeconds` values are passed to the runner.

## Output files

For CHG001, the output directory contains:

- `CHG001-assessment.json`
- `CHG001-review.md`

Existing files are never overwritten. The default output directory is `local/reviews/<changeId>` when `-OutputDirectory` is omitted.

## Execution summary

On success, the command returns a PowerShell object containing the change ID, assessment ID, recommendation, evidence status, both artifact paths, and `WorkflowStatus = Completed`.

## Common errors

The command rejects missing, empty, malformed, or unsafe change input; existing output files; missing Azure OpenAI configuration; provider authentication, timeout, refusal, and truncation failures; invalid assessments; evidence-integrity failures; and report/output failures. Errors identify whether assessment and report artifacts were created without exposing credentials.

## Offline tests

Run the complete local suite without Azure credentials or live Microsoft 365 access:

```powershell
Invoke-Pester ./tests -Output Detailed
```

## Limitations

The workflow is advisory and read-only. It does not independently verify tenant configuration, call Microsoft Graph, approve changes, or delete a valid assessment when report generation fails.
