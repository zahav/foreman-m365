# Architecture direction

Foreman-M365 is a local-first, AI-assisted change-assurance framework for Microsoft 365.

Its architecture separates review standards, AI-assisted assessment, deterministic validation and optional enterprise hosting.

The standalone PowerShell workflow remains the primary execution path. Azure Functions provides an experimental HTTP API over the same review workflow without becoming a prerequisite for local use.

## Architectural components

### 1. Review standards and AI instructions

Versioned review policies define how proposed Microsoft 365 changes are assessed across six dimensions:

- Security impact
- Scope and dependencies
- Implementation quality
- Rollback readiness
- Validation adequacy
- Operational readiness

AI-assisted assessment challenges incomplete submissions, identifies potential risks and recommends improvements.

The AI must distinguish submitted claims, supported findings and unknown configuration facts. It must not invent tenant configuration or represent unverified assumptions as evidence.

### 2. Local review and reporting

The PowerShell review workflow:

1. Accepts a submitted change request.
2. Validates the change against its JSON Schema.
3. Requests an assessment from a configured Azure OpenAI deployment.
4. Validates the assessment schema, change identity and evidence-integrity rules.
5. Produces deterministic Markdown reporting from the validated assessment.

Offline evaluation and reporting can operate on existing assessment artifacts without invoking Azure OpenAI.

The workflow does not approve, reject, implement or remediate Microsoft 365 changes.

### 3. Deterministic technical validation

Planned PowerShell analyzers will independently inspect supported Microsoft 365 configuration evidence.

Initial candidates include:

- Conditional Access exclusions.
- Microsoft Graph application and delegated permissions.
- Related identity and access dependencies.

Analyzers should be portable, read-only and independently executable.

Their outputs must distinguish observed configuration, inferred risk and unavailable evidence.

AI reasoning must not override verified deterministic findings.

### 4. HTTP API

The experimental Azure Functions v4 API exposes the existing review workflow through authenticated HTTP submissions.

The implementation includes:

- Request validation and size restrictions.
- Microsoft Entra Easy Auth identity and application-role authorization boundaries.
- Isolated review subprocess execution.
- Assessment and evidence-integrity validation.
- Structured HTTP responses and correlation identifiers.
- Safe failure classification and temporary-artifact cleanup.

Offline tests and local Azure Functions execution have been validated.

Deployed Easy Auth, ingress isolation and live Azure OpenAI compatibility remain unverified.

The API is not yet considered production-ready.

### 5. Optional orchestration and integration

Future hosted deployments may introduce:

- Azure API Management for API governance and access policies.
- Durable Functions for asynchronous or long-running reviews.
- Azure Automation for scheduled evidence collection.
- Azure Blob Storage for durable evidence snapshots and review artifacts.
- Application Insights and Log Analytics for operational telemetry.
- Microsoft Teams for advisory notifications.
- ServiceNow for external ITSM workflow integration.

Azure Logic Apps may support organization-specific orchestration where appropriate.

These services are optional extensions rather than dependencies of the standalone PowerShell workflow.

ServiceNow remains a separate ITSM system. Foreman does not assume change approval authority.

## Trust boundaries

### Submitted changes and AI output

Change requests and model-generated assessments are untrusted.

All inputs must be validated before processing. AI assessments must pass schema, change-identity and evidence-integrity validation before being accepted or reported.

Model-generated content must not be treated as independently verified tenant evidence.

### Authentication and authorization

The hosted API relies on a trusted authentication boundary and explicit application-role authorization.

Client-supplied identity headers must not establish authorization independently.

Authentication and authorization must be verified in the deployed Azure environment before production use.

### Review execution

Review execution must be isolated from HTTP request handling.

Temporary artifacts must use request-specific directories and be removed safely.

Failures must not expose credentials, internal filesystem paths, raw provider responses or confidential assessment content.

### Deterministic tools and evidence

Future technical analyzers must:

- Perform read-only operations.
- Accept validated, allowlisted operations.
- Use least-privilege permissions.
- Preserve evidence provenance.
- Record collection time, source, completeness and schema version.
- Avoid presenting missing or stale evidence as verified configuration.

A deterministic dispatcher should authorize which supported tools and evidence snapshots may be used.

### Human accountability

Foreman provides advisory assessments.

Human reviewers remain responsible for evaluating findings and making formal change-management decisions.

## Deployment and operational boundaries

The standalone CLI and hosted API have different operational requirements.

- The local PowerShell CLI does not require Azure Functions.
- AI-assisted review requires a configured, supported model provider.
- Offline evaluation and Markdown reporting do not require live model access.
- The Azure Functions API requires supported hosting, authentication, authorization and runtime dependencies.

The current Azure Functions development baseline is PowerShell 7.6 with .NET 10 locally.

Production deployment remains subject to the verification checklist in `docs/api-deployment.md`.

## Architecture principles

- **Local-first:** Preserve independent PowerShell execution.
- **Evidence-driven:** Separate verified observations from AI interpretation.
- **Read-only:** Do not modify Microsoft 365 tenant configuration.
- **Least privilege:** Minimize permissions and evidence collection.
- **Secure boundaries:** Validate inputs, isolate execution and protect sensitive data.
- **Incremental complexity:** Introduce orchestration and infrastructure only when justified.
- **Human accountability:** Keep approval and implementation decisions outside Foreman.

Architecture proposals are not implemented capabilities. Each component must be independently validated before production-readiness claims are made.