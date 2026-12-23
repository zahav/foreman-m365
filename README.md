# Foreman-M365

**Open-source AI-assisted change assurance for Microsoft 365.**

*Challenge every M365 change.*

Foreman-M365 is an open-source framework for reviewing proposed Microsoft 365 changes before implementation. It combines structured review standards, AI-assisted analysis, and reproducible evaluation to identify security and operational risks, challenge incomplete submissions, and recommend improvements.

## Who it's for

- Microsoft 365 administrators
- Security engineers
- Enterprise architects
- Change reviewers
- Managed service providers

## Project status

**Experimental | v0.2.0 release validation and v0.3.0 API development**

Foreman supports AI-assisted review of submitted Microsoft 365 changes through a local PowerShell workflow. An experimental Azure Functions HTTP API exposes the same review engine. Foreman does **not** collect live tenant configuration or independently verify deployed settings.

### Included

- Six standardized review dimensions
- Platform-independent AI reviewer instructions
- Ten synthetic Microsoft 365 change scenarios
- Expected findings and recommendations
- JSON Schema contracts for change requests and assessments
- Offline PowerShell evaluation framework and Pester tests
- Azure OpenAI review runner and single-command local workflow
- Schema and evidence-integrity validation
- Deterministic Markdown reporting from validated assessments
- Experimental Azure Functions HTTP API with request validation, authorization logic, and structured responses

The API has passed offline tests and local host checks. **Deployed Microsoft Entra authentication, ingress controls, and live Azure OpenAI integration have not yet been verified.**

### Not yet supported

- Microsoft Graph collection or live tenant verification
- Deterministic configuration impact analysis
- Production-validated hosted API deployment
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

- **PowerShell 7+** for the standalone local CLI
- **Python 3** with the `jsonschema` package
- **Azure OpenAI** endpoint, supported model deployment, and credentials for AI-assisted reviews
- **Pester 5+** to run tests

The optional Azure Functions API uses **Azure Functions runtime v4 with a PowerShell 7.6 worker** and **.NET 10 for local worker execution**. See `docs/api.md` and `docs/api-deployment.md`.

Install the Python dependency:

```powershell
python3 -m pip install jsonschema
```

### 1. Configure Azure OpenAI

Set the endpoint, deployment, API version, and either an API key or bearer token in your local PowerShell session:

```powershell
$env:AZURE_OPENAI_ENDPOINT = 'https://resource.openai.azure.com'
$env:AZURE_OPENAI_DEPLOYMENT = 'deployment-name'
$env:AZURE_OPENAI_API_VERSION = '2024-10-21'
$env:AZURE_OPENAI_API_KEY = 'your-api-key'
```

The API version above reflects the existing runner configuration, **not verified GPT-5.1 compatibility**. Choose an API version supported by your actual deployment and confirm compatibility before live use. Alternatively, set `AZURE_OPENAI_AUTH_TOKEN`; a bearer token takes precedence if both credentials are set. Keep credentials out of source control and use an endpoint and deployment approved for the submitted data.

### 2. Run a synthetic review

```powershell
./Invoke-Foreman.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -OutputDirectory (Join-Path $HOME 'foreman-reviews/CHG001')
```

The workflow requests an assessment, validates its schema, change identity, and evidence integrity, then writes `CHG001-assessment.json` and `CHG001-review.md`. Existing outputs are not overwritten. If report generation fails, the assessment is retained and the command reports the partial failure.

By default, outputs go to `local/reviews/<changeId>/`, which is **not currently ignored by Git**. For confidential submissions, use an output directory outside the repository. Review all files before sharing or committing them. **The complete submitted change is sent to Azure OpenAI.**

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

Automated tests use synthetic data and mocked provider responses; they do not establish live model quality. See `docs/local-workflow.md` for configuration, output handling, and limitations, and `docs/markdown-reporting.md` for offline reporting.

## Experimental HTTP API

The v0.3.0 Azure Functions API provides a programmatic interface to Foreman's existing review workflow. It includes a static health endpoint and a review-submission endpoint designed for Microsoft Entra authentication and explicit application-role authorization.

The API remains **experimental and not deployment-validated**. Local unauthenticated requests are rejected; this does not establish that deployed Easy Auth, token validation, role assignment, or ingress isolation are correctly configured. Refer to `docs/api.md` and `docs/api-deployment.md` before attempting an Azure deployment.

## Synthetic test scenarios

Foreman includes ten scenarios covering Conditional Access, Intune compliance and configuration, Microsoft Graph application permissions, Defender Antivirus exclusions, privileged access, SharePoint external sharing, certificate renewal, and emergency changes.

The dataset includes risky, well-designed, and emergency changes to test issue detection and false-positive control. See `docs/test-scenarios.md`.

## Design principles

- **Independent review:** Challenge unsupported assumptions and incomplete submissions.
- **Evidence first:** Distinguish verified facts, potential risks, and unknown outcomes.
- **Local-first:** Run Foreman directly through PowerShell without Azure Functions or enterprise orchestration. Offline evaluation and reporting remain available independently of Azure OpenAI.
- **Read-only:** Assess proposed changes without modifying Microsoft 365 tenant configuration.
- **Least privilege:** Collect only the evidence required for supported checks.
- **Reproducibility:** Deterministic checks should produce consistent results from identical inputs.
- **Human accountability:** Formal change approval remains with authorized people.

## Architecture and roadmap

Foreman separates review standards, AI-assisted analysis, deterministic validation, and optional hosted API orchestration. The PowerShell review engine remains independently executable.

See `docs/architecture.md` and `docs/roadmap.md` for detailed design. The table below reflects the **proposed direction for future versions**, not implemented capabilities or committed release dates.

| Version | Focus |
|---|---|
| v0.1.0 | Review framework and evaluation |
| v0.2.0 | Azure OpenAI-assisted local review and Markdown reporting |
| v0.3.0 | Azure Functions HTTP API for change-review submissions |
| v0.4.0 | Optional API Management and asynchronous orchestration |
| v0.5.0 | Read-only Microsoft Graph collectors and evidence snapshots |
| v0.6.0 | Evidence-aware assessment and impact analysis |
| v0.7.0 | Policy extensibility and integration contracts |
| v0.8.0 | Security and quality hardening |
| v0.9.0 | Release candidate validation |
| v1.0.0 | Stable public framework |

Future hosted deployments may use Azure API Management, Durable Functions, Azure Automation for scheduled collection, Azure Blob Storage for evidence, and Application Insights with Log Analytics for telemetry. ServiceNow remains an external change-management system of record; Teams and other integrations are optional. Logic Apps are not a prerequisite for Foreman.

Organization-specific policies, configuration, credentials, and operational evidence belong in private deployments.

## Contributing

Contributions to scenarios, policies, collectors, tests, and documentation are welcome. See `CONTRIBUTING.md`.

## Security

Do not publish secrets, internal change records, tenant configuration, or confidential findings. See `SECURITY.md`.

Foreman-M365 is experimental. Its AI-generated assessments are advisory and should not be the sole basis for consequential security decisions.

## License

Foreman-M365 is licensed under the **MIT License**.

Copyright © 2026 Ari Frankel.

See `LICENCE` for details.