# Roadmap

Foreman-M365 is being developed incrementally as an open-source, AI-assisted change-assurance framework for Microsoft 365.

The core review workflow remains independently executable through PowerShell. Azure hosting, Microsoft Graph collection, orchestration and enterprise integrations are optional extensions.

## Development milestones

| Version | Focus | Scope |
|---|---|---|
| v0.1.0 | Review foundation | Standardized review dimensions, AI reviewer instructions, synthetic scenarios and evaluation contracts. |
| v0.2.0 | AI-assisted local review | Azure OpenAI integration, validated assessments, offline evaluation and deterministic Markdown reporting. |
| v0.3.0 | HTTP API | Azure Functions API, authenticated submissions, request validation, workflow integration and deployment guidance. |
| v0.4.0 | API orchestration | Optional Azure API Management, asynchronous review execution and Durable Functions where justified. |
| v0.5.0 | Evidence collection | Read-only Microsoft Graph collectors, portable PowerShell analyzers and reproducible evidence snapshots. |
| v0.6.0 | Impact analysis | Evidence-aware assessment, configuration dependencies and before-and-after change analysis. |
| v0.7.0 | Integration contracts | Reporting interfaces, structured exports and optional enterprise workflow integration. |
| v0.8.0 | Security and quality | Security hardening, reliability, expanded regression coverage and operational safeguards. |
| v0.9.0 | Release candidate | Deployment verification, compatibility testing, documentation and release readiness. |
| v1.0.0 | Stable framework | Validated public interfaces, supported workflows and documented operational requirements. |

## Current priorities

### v0.3.0: Azure Functions HTTP API

The initial API implementation and offline integration tests are complete.

Before deployment readiness can be claimed, the following require verification in Azure:

- Azure Functions runtime and dependencies.
- Microsoft Entra Easy Auth authentication and application-role authorization.
- Ingress isolation and protection against authentication bypass.
- Azure OpenAI connectivity and structured-output compatibility.
- Temporary storage permissions and cleanup.
- End-to-end assessment validation and reporting.
- Operational logging and protection of sensitive information.

Passing offline tests does not establish production deployment readiness.

### v0.4.0: API orchestration

Explore asynchronous execution when synchronous HTTP processing becomes insufficient.

Potential components include:

- Azure Durable Functions for long-running review workflows.
- Azure API Management for API governance, access policies and rate limiting.
- Azure Blob Storage for durable review artifacts where required.

These components are optional and should be introduced only when justified by operational requirements.

### v0.5.0: Read-only evidence collection

Introduce independently executable PowerShell analyzers for selected Microsoft 365 configuration areas.

Initial candidates include:

- Conditional Access exclusions.
- Microsoft Graph application and delegated permissions.
- Related identity and access dependencies.

Collectors should use least-privilege permissions, distinguish observed configuration from inferred risk, and produce reproducible evidence suitable for independent review.

Azure Automation and managed identities may support scheduled collection without becoming prerequisites for local execution.

## Optional enterprise integrations

Future integrations may include:

- Microsoft Teams advisory notifications.
- ServiceNow change-record integration.
- Azure Logic Apps workflow orchestration.
- Application Insights and Log Analytics for hosted operational telemetry.

ServiceNow remains an external ITSM system. Foreman does not replace change management or perform change approval, implementation or remediation.

## Development principles

- **Local-first:** Preserve the standalone PowerShell review workflow.
- **Evidence-driven:** Separate verified observations, AI analysis and unknown outcomes.
- **Read-only:** Do not modify Microsoft 365 tenant configuration.
- **Incremental:** Introduce infrastructure only when justified by a demonstrated requirement.
- **Secure by default:** Validate inputs, protect credentials and prevent sensitive-data disclosure.
- **Human accountability:** Assessments remain advisory and require human review.

## Status and validation

Roadmap milestones describe intended development direction, not guaranteed delivery dates.

Implementation, offline validation, Azure deployment verification and production readiness are separate milestones.

No planned capability should be represented as delivered until it has been implemented and appropriately validated.