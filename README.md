# Foreman-M365

**Open-source AI-assisted change assurance for Microsoft 365.**

*Independent review. Evidence before implementation.*

Foreman-M365 is an open-source framework for improving the quality and security of proposed Microsoft 365 changes. It combines structured review standards, AI-assisted reasoning, and reproducible evaluation to help administrators identify potential security risks, challenge incomplete submissions, and recommend improvements before implementation.

## Who it's for

- Microsoft 365 administrators
- Security engineers
- Enterprise architects
- Change reviewers
- Managed service providers

## Project status

**Experimental | v0.1.0 release candidate**

The current implementation provides a documentation-based change-review framework, not live tenant security analysis.

### Included

- Six standardized review dimensions
- Platform-independent AI reviewer instructions
- Ten synthetic Microsoft 365 change scenarios
- Expected findings and recommendations
- JSON Schema contracts for change requests and assessments
- Offline PowerShell evaluation framework and Pester tests

### Not yet supported

- Microsoft Graph collection or live tenant verification
- Deterministic configuration impact analysis
- Automated AI model invocation or deployed autonomous agents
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

### 1. Configure a reviewer

Use [`agent/instructions.md`](agent/instructions.md) as the AI review instructions and [`policies/change-review.md`](policies/change-review.md) as the review standard.

Do **not** provide the expected-results fixtures to the reviewer.

### 2. Review a synthetic change

Submit [`CHG001-ca-exclusion.json`](examples/changes/CHG001-ca-exclusion.json) and request an assessment conforming to [`change-assessment.schema.json`](schemas/change-assessment.schema.json).

Save the raw JSON response to `local/actual-results/CHG001-actual.json`. Create that directory if needed.

### 3. Evaluate the assessment

```powershell
./src/Evaluation/Invoke-ForemanEvaluation.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -ExpectedFile ./examples/expected-results/CHG001-expected.json `
    -ActualFile ./local/actual-results/CHG001-actual.json
```

The evaluator checks schema compliance, recommendation, required findings, severity, review dimensions, and evidence discipline. Matching finding IDs does not prove semantic correctness; review the actual findings manually.

### 4. Run tests

```powershell
Invoke-Pester ./tests/Evaluation.Tests.ps1 -Output Detailed
```

See [`docs/quickstart.md`](docs/quickstart.md) for more detail.

## Synthetic test scenarios

Foreman includes ten scenarios covering Conditional Access, Intune compliance and configuration, Microsoft Graph application permissions, Defender Antivirus exclusions, privileged access, SharePoint external sharing, certificate renewal, and emergency changes.

The dataset includes risky, well-designed, and emergency changes to test both issue detection and false-positive control. See [`docs/test-scenarios.md`](docs/test-scenarios.md).

## Design principles

- **Independent review:** Challenge unsupported assumptions and incomplete submissions.
- **Evidence first:** Distinguish verified facts, potential risks, and unknown outcomes.
- **Offline-first:** Future PowerShell analyzers should run without Azure dependencies.
- **Read-only:** Technical analysis must not modify production configuration.
- **Least privilege:** Collect only the evidence required for supported checks.
- **Reproducibility:** Deterministic checks should produce consistent results from identical inputs.
- **Human accountability:** Formal change approval remains with authorized people.

## Architecture and roadmap

Foreman separates review standards and AI instructions, planned deterministic technical validation, and optional enterprise orchestration.

See [`docs/architecture.md`](docs/architecture.md) and [`docs/roadmap.md`](docs/roadmap.md).

| Version | Focus |
|---|---|
| v0.1.0 | Review framework and evaluation |
| v0.2.0 | Offline PowerShell security analysis |
| v0.3.0 | Read-only Microsoft Graph collection |
| v0.4.0 | Extensible policy framework |
| v0.5.0 | Optional AI agent integration |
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