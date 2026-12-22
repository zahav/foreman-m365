# Foreman-M365

**Open-source AI-assisted change assurance for Microsoft 365.**

*Challenge every M365 change.*

Foreman-M365 is an open-source framework for reviewing proposed Microsoft 365 changes before implementation. It combines structured review standards, AI-assisted analysis and reproducible evaluation to identify security and operational risks, challenge incomplete submissions and recommend improvements.

## Who it's for

- Microsoft 365 administrators
- Security engineers
- Enterprise architects
- Change reviewers
- Managed service providers

## Project status

**Experimental | v0.2.0 in development**

The current implementation provides a documentation-based change-review framework, not live tenant security analysis.

### Included

- Six standardized review dimensions
- Platform-independent AI reviewer instructions
- Ten synthetic Microsoft 365 change scenarios
- Expected findings and recommendations
- JSON Schema contracts for change requests and assessments
- Offline PowerShell evaluation framework and Pester tests
- Azure OpenAI review runner and single-command local workflow
- Deterministic Markdown reporting from validated assessments

### Not yet supported

- Microsoft Graph collection or live tenant verification
- Deterministic configuration impact analysis
- Deployed autonomous agents
- ServiceNow or Microsoft Teams integration
- Change approval, rejection, implementation, or remediation

Assessments are advisory and require human review.

## Review framework

| Dimension | Purpose |
|---|---|
| Security impact | Identify potential weakening of security controls |
| Scope and dependencies | Assess affected identities, resources, and services |
| Implementation quality | Evaluate technical steps and sequencing |
| Rollback readiness | Assess restoration procedures and triggers |
| Validation adequacy | Evaluate functional and security testing |
| Operational readiness | Evaluate monitoring, ownership, and support |

Each dimension is classified as `Pass`, `Concern`, `InsufficientInformation`, or `NotApplicable`.

## Quick start

### Prerequisites

- PowerShell 7+
- Python 3 with the `jsonschema` package
- Pester 5+ for unit tests

Install the Python dependency:

```powershell
python3 -m pip install jsonschema
```

### 1. Configure Azure OpenAI

Set the endpoint, deployment, and either an API key or bearer token in your local PowerShell session:

```powershell
$env:AZURE_OPENAI_ENDPOINT = 'https://resource.openai.azure.com'
$env:AZURE_OPENAI_DEPLOYMENT = 'deployment-name'
$env:AZURE_OPENAI_API_VERSION = '2024-10-21'
$env:AZURE_OPENAI_API_KEY = '<your-api-key>'
```

Alternatively set `AZURE_OPENAI_AUTH_TOKEN`; a bearer token takes precedence if both credentials are set. Keep credentials out of source control and use an endpoint and deployment approved for the submitted data.

### 2. Run a synthetic review

```powershell
./Invoke-Foreman.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -OutputDirectory (Join-Path $HOME 'foreman-reviews/CHG001')
```

The workflow requests an assessment, checks schemas, change identity, and evidence-integrity rules, then writes `CHG001-assessment.json` and `CHG001-review.md`. Existing outputs are not overwritten. If report generation fails, the assessment is retained and the command reports the partial failure.

The default `local/reviews/<changeId>/` directory is **not ignored by Git**. Store real submissions and outputs outside the repository and review files before sharing. The complete submitted change is sent to Azure OpenAI.

### 3. Evaluate against the synthetic fixture (optional)

```powershell
./src/Evaluation/Invoke-ForemanEvaluation.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -ExpectedFile ./examples/expected-results/CHG001-expected.json `
    -ActualFile (Join-Path $HOME 'foreman-reviews/CHG001/CHG001-assessment.json')
```

The evaluator checks schema compliance, recommendation, required findings, severity, review dimensions, and evidence discipline. Expected-result fixtures are for evaluation, not AI reviewer input. Matching finding IDs does not prove semantic correctness; review the actual findings manually.

### 4. Run tests

```powershell
Invoke-Pester ./tests -Output Detailed
```

Tests use synthetic data and mocked provider responses. See [`docs/local-workflow.md`](docs/local-workflow.md) for configuration, output handling, and limitations; [`docs/markdown-reporting.md`](docs/markdown-reporting.md) covers offline reporting.

## Synthetic test scenarios

Foreman includes ten scenarios covering Conditional Access, Intune compliance and configuration, Microsoft Graph application permissions, Defender Antivirus exclusions, privileged access, SharePoint external sharing, certificate renewal, and emergency changes.

The dataset includes risky, well-designed, and emergency changes to test both issue detection and false-positive control. See [`docs/test-scenarios.md`](docs/test-scenarios.md).

## Design principles

- **Independent review:** Challenge unsupported assumptions and incomplete submissions.
- **Evidence first:** Distinguish verified facts, potential risks, and unknown outcomes.
- **Offline-first:** Future PowerShell analyzers should run without Azure dependencies.
- **Read-only:** Foreman assesses proposed changes without modifying Microsoft 365 tenant configuration.
- **Least privilege:** Collect only the evidence required for supported checks.
- **Reproducibility:** Deterministic checks should produce consistent results from identical inputs.
- **Human accountability:** Formal change approval remains with authorized people.

## Architecture and roadmap

Foreman separates review standards and AI instructions, planned deterministic technical validation, and optional enterprise orchestration.

See [`docs/architecture.md`](docs/architecture.md) and [`docs/roadmap.md`](docs/roadmap.md).

| Version | Focus |
|---|---|
| v0.1.0 | Review framework and evaluation |
| v0.2.0 | Azure OpenAI-assisted local review and Markdown reporting |
| v0.3.0 | Azure Functions HTTP API for change-review submissions |
| v0.4.0 | Read-only Microsoft Graph collection |
| v0.5.0 | Optional agent integration |
| v0.6.0 | Before-and-after impact analysis |
| v0.7.0 | Reporting and integration contracts |
| v0.8.0 | Security and quality hardening |
| v0.9.0 | Release candidate validation |
| v1.0.0 | Stable public framework |

Optional future enterprise integrations may include Azure Logic Apps Agent Loops, Azure Automation, Azure Blob Storage, Log Analytics, Microsoft Teams, and ServiceNow. Organization-specific policies, configuration, credentials, and operational evidence belong in private deployments.

## Contributing

Contributions to scenarios, policies, analyzers, tests, and documentation are welcome. See [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Security

Do not publish secrets, internal change records, tenant configuration, or confidential findings. See [`SECURITY.md`](SECURITY.md).

Foreman-M365 is experimental and should not be the sole basis for consequential security decisions.

## License

Foreman-M365 is licensed under the **MIT License**.

Copyright © 2026 Ari Frankel.

See [`LICENCE`](LICENCE) for details.