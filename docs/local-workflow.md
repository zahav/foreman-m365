# Local review workflow

## Prerequisites

- PowerShell 7+
- Python 3 with the `jsonschema` package
- An Azure OpenAI deployment supporting the runner's chat-completions structured-output request
- Pester 5+ to run the test suite

The review sends the complete change submission to the configured Azure OpenAI resource. Use only data approved for that service.

## Configuration

Set the existing runner variables before execution:

```powershell
$env:AZURE_OPENAI_ENDPOINT = 'https://resource.openai.azure.com'
$env:AZURE_OPENAI_DEPLOYMENT = 'deployment-name'
$env:AZURE_OPENAI_API_VERSION = '2024-10-21'
$env:AZURE_OPENAI_API_KEY = '...'
```

Bearer-token authentication can use `AZURE_OPENAI_AUTH_TOKEN` instead of the API key. If both are set, the bearer token takes precedence. The API version defaults to `2024-10-21` when not configured. The runner accepts commercial `*.openai.azure.com` resource endpoints; sovereign-cloud endpoints are not currently supported.

Set credentials securely in your local session, not in source files or committed configuration. The API version and deployment must support the runner's request format; live GPT-5.1 compatibility has not been verified.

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

**Security:** `local/reviews/` is not currently ignored by Git. For submissions or assessments containing sensitive information, specify an output directory outside the repository, such as `(Join-Path $HOME 'foreman-reviews/CHG001')`, and handle the files according to your organization's requirements. Do not commit generated outputs.

## Execution summary

On success, the command returns a PowerShell object containing the change ID, assessment ID, recommendation, evidence status, both artifact paths, and `WorkflowStatus = Completed`.

## Common errors

The runner validates change and assessment JSON against the schemas, checks exact change-ID matching and evidence-integrity rules, and rejects incomplete or refused provider responses. The report generator validates again before rendering. These checks do not prove that AI-generated findings are complete or semantically correct.

The command also rejects missing, empty, malformed, or unsafe input; existing output files; missing configuration; provider errors; and report/output failures. On failure it reports which artifacts exist. Review error messages for sensitive information before sharing them.

## Offline tests

Run the complete local suite without Azure credentials or live Microsoft 365 access:

```powershell
Invoke-Pester ./tests -Output Detailed
```

## Limitations

The workflow is advisory and read-only. It does not independently verify tenant configuration, call Microsoft Graph, approve changes, or delete a valid assessment when report generation fails.
