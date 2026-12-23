# Azure Functions API deployment

This guide describes a proposed deployment of the existing synchronous API. **No Azure deployment, Easy Auth configuration, or live Azure OpenAI integration has been verified.** Foreman is advisory; it neither approves changes nor modifies a tenant. Keep the application inaccessible to untrusted callers until the acceptance checklist passes.

The [API reference](api.md) describes the request and response contracts, error codes, local tests, and a staging script. This guide does not provision infrastructure.

## Runtime and hosting prerequisites

- Use Azure Functions runtime v4 with a [supported PowerShell worker](https://learn.microsoft.com/en-us/azure/azure-functions/functions-versions). As of December 2026, Microsoft lists PowerShell 7.6 as GA; select it through the hosting plan's runtime configuration and verify the actual worker. PowerShell 7.4 is out of support, and 7.6 is not supported on the legacy Linux Consumption plan. The 7.4 example in `api.md` is for local host testing, not a deployment recommendation.
- The worker needs .NET 7 or later for APIs used by Foreman. Separately, an executable `pwsh` must be on the Function App process PATH: the API launches the workflow in a child PowerShell process. Verify both the worker and child executable in the deployed environment; one does not prove the other is available.
- Provide Python 3 and a compatible `jsonschema` package supporting Draft 2020-12 to **every instance**. Both the API and child workflow invoke `python3`, falling back to `python`, and must be able to import `jsonschema`. Pin and test a compatible package version in the deployment environment. `requirements.psd1` is empty, managed PowerShell dependencies are disabled in `host.json`, and neither file installs Python packages.
- Configure the Functions host storage connection and permissions appropriate for the plan, plus access to its deployment storage. Protect storage and restrict its network access. Follow Microsoft's [Functions storage guidance](https://learn.microsoft.com/en-us/azure/azure-functions/storage-considerations); a Function App managed identity used for storage does not automatically authenticate the Azure OpenAI runner.
- The chosen plan must support the worker, outbound access to the configured Azure OpenAI resource and identity services, required DNS, subprocesses, private writable temporary storage, and sufficient memory and disk for concurrent requests. Verify these on the actual plan and OS; a local macOS result does not establish Azure compatibility.

Code-package deployment does not itself guarantee that `pwsh`, Python, or `jsonschema` exist in a PowerShell worker image. If the selected code-only environment cannot supply them, an appropriately maintained Functions custom container on a supported plan is one possible approach. This repository does **not** provide or verify such an image. Check Microsoft's [hosting comparison](https://learn.microsoft.com/en-us/azure/azure-functions/functions-scale) and [deployment technologies](https://learn.microsoft.com/en-us/azure/azure-functions/functions-deployment-technologies) for current plan, OS, networking, and container support. Do not select a plan solely because it can run a basic PowerShell function.

### Application settings

Configure these on the Function App or through the plan's documented runtime configuration, not in source control:

| Setting | Requirement |
| --- | --- |
| Functions runtime and PowerShell stack | Select Functions v4 and supported PowerShell 7.6. For plans using app settings, `FUNCTIONS_EXTENSION_VERSION=~4` and `FUNCTIONS_WORKER_RUNTIME=powershell` are typical. Flex Consumption configures its runtime differently; do not blindly add unsupported settings. |
| `AZURE_OPENAI_ENDPOINT` | Required root endpoint such as `https://resource.openai.azure.com`. |
| `AZURE_OPENAI_DEPLOYMENT` | Required Azure OpenAI model deployment name, not merely a model family name. |
| `AZURE_OPENAI_API_VERSION` | Optional; defaults to `2024-10-21`. Verify compatibility with the deployed model and request format. |
| `AZURE_OPENAI_API_KEY` or `AZURE_OPENAI_AUTH_TOKEN` | One is required. If both are present, the bearer token takes precedence. Store and deliver credentials securely. |
| `FOREMAN_TRUST_EASY_AUTH` | Set to the exact, case-sensitive value `true` **only after** the trusted Easy Auth boundary and all ingress paths are configured. |
| `FOREMAN_API_MAX_REQUEST_BYTES` | Optional; 1-10485760 bytes, default 1048576. Also configure an ingress/host limit. |
| `FOREMAN_API_TIMEOUT_SECONDS` | Optional; 1-200 seconds, default 200 for the overall request. |
| `FOREMAN_API_PROVIDER_TIMEOUT_SECONDS` | Optional; 1-200 seconds, default 120, capped by remaining request time. |
| `FUNCTIONS_REQUEST_BODY_SIZE_LIMIT` | Set a suitable Functions host limit in addition to the application limit; account for earlier gateway limits. |
| Application Insights connection | Configure `APPLICATIONINSIGHTS_CONNECTION_STRING` or the supported plan-specific equivalent when monitoring is enabled. Protect telemetry access. |

The code additionally requires the platform-provided `WEBSITE_AUTH_ENABLED=true` and a nonempty `WEBSITE_INSTANCE_ID`. **Do not manually set or spoof these platform variables.** Some hosting configurations may not expose them; if so, the API fails closed and that deployment is blocked. These checks are prerequisites, not proof that Easy Auth or ingress is secure.

### Azure OpenAI and managed identity

The runner accepts only an HTTPS root URL whose hostname matches `<resource>.openai.azure.com`; paths, user information, query strings, fragments, non-default ports, IP addresses, and other host patterns are rejected. Verify private DNS and egress for that accepted hostname if using private networking.

The deployment must support the runner's Chat Completions request, including `response_format` with strict `json_schema`, and have sufficient request and token quota for expected concurrency. Model, region, API version, structured-output support, latency, throttling, and quota must be verified for the actual deployment. A model being listed as supporting structured output does not establish compatibility with Foreman's exact request. GPT-5.1 integration has **not** been live tested.

**Compatibility risk:** the runner's provider schema includes `minLength` constraints. Microsoft lists string length constraints among [unsupported structured-output keywords](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/structured-outputs#unsupported-type-specific-keywords). Acceptance of Foreman's exact schema by the chosen API and model is not verified; treat this as a deployment blocker until resolved or demonstrated compatible in a protected staging environment. Do not change the public assessment schema merely to make the provider request work.

The runner sends either an API key or the supplied bearer token. It does **not** acquire, cache, or refresh managed-identity tokens. Enabling managed identity alone therefore does not enable Azure OpenAI authentication. If a bearer token is supplied, an independently operated secure process must provide a valid token for the intended resource and handle expiration and rotation; that process is not implemented here. If using a key, use approved secret storage, access controls, and rotation. A Function App managed identity may be useful for supported platform services such as Key Vault references or host storage, subject to least-privilege roles and network access, but does not change the runner's behavior.

## Configure Entra ID and Easy Auth

1. Register an API application in the intended Entra tenant. Set an application ID URI and configure the intended token audience. Use separate registrations and permissions for separate environments where practical.
2. Define and enable an application role with value exactly `Foreman.Review.Submit` and allowed member type **Applications**. Register the client application, grant it this application permission, and obtain administrator consent. The client requests an app-only access token for the API's `/.default` scope.
3. Configure [App Service Authentication](https://learn.microsoft.com/en-us/azure/app-service/configure-authentication-provider-aad) for Microsoft Entra ID on the Function App. Restrict issuer to the intended tenant and configure the intended allowed audience or audiences for the token version used. Require token signature, issuer, audience, and expiration validation. Configure claim mapping/token store as needed, and verify that the role reaches the application as either `roles` or the mapped role claim.
4. Require authentication and select **HTTP 401** for unauthenticated API requests, not a sign-in redirect. Enforce HTTPS. Protect the Function App's public, private, deployment, and other ingress paths so that every request reaching the worker passes through the trusted boundary. Restrict direct worker and administrative access; validate header stripping on every path.
5. Only after those controls are in place, set `FOREMAN_TRUST_EASY_AUTH=true`. Confirm the platform variables described above are present without setting them manually. The function accepts only an `aad` principal and checks the exact role in the injected `X-MS-CLIENT-PRINCIPAL`; it does not independently validate JWTs.
6. In a protected staging environment, test missing, expired, wrong-issuer, wrong-audience, and invalid-signature tokens; each must be rejected before review execution. Try forged `X-MS-CLIENT-PRINCIPAL` and related headers without a valid token and through every reachable ingress. A valid authenticated client without the role must receive 403; an authorized client must proceed to request validation.

The review trigger uses `authLevel: anonymous` so it does not require a function key; this does **not** permit anonymous review submissions when the required Easy Auth boundary is correctly configured. Never expose a worker that trusts caller-supplied identity headers. Local Pester tests use synthetic principals or mocked authentication and do not verify token validation, actual claims mapping, or deployed header stripping. Never spoof platform variables on a running local host to simulate Easy Auth.

`GET /api/health` is an anonymous function binding returning only static service, API-version, and health metadata; it does not test the provider or dependencies. Global Easy Auth or network policy may also protect it. Do not weaken review ingress to make a health probe anonymous.

## Request security and temporary data

- Enforce HTTPS end to end and reject oversized requests at ingress as well as in the host and application. The host can buffer a request before the function checks its size. Upstream rejections can have different response bodies.
- The function accepts `application/json`, optionally with UTF-8 charset, and checks malformed JSON, schema, filename-safe IDs, and supplied `Content-Length`. It returns 415 for unsupported content types and 413 when its size limit is exceeded. Authentication and authorization run first, so unauthenticated malformed or oversized submissions can return 401 instead.
- Require strict UTF-8 at ingress if invalid original bytes must be rejected: the worker can decode bytes before providing `RawBody`, and replacement characters cannot be reversed. Clients should send a correct `Content-Length`; the worker may not provide bodies for some chunked requests. Verify actual ingress framing before relying on requests without that header.
- Each review creates a unique request-scoped temporary directory, redirects the child process's temp variables into it, and attempts cleanup before responding. Submitted changes, assessments, and the generated Markdown report can be present there. Use a private, trusted, writable temp root; on Unix .NET creates the subdirectory with owner-only permissions, while on Windows it inherits the temp root ACL. Verify actual instance permissions and isolation, disk capacity, and operational handling of abandoned directories. Cleanup failures are reported; abrupt termination can leave files behind.
- Treat requests, assessments, logs, backups, and provider interactions as sensitive. The entire submitted change is sent to Azure OpenAI. Do not log request/response bodies, authorization headers, keys, tokens, raw provider output, or internal paths. Configure platform and proxy diagnostics to prevent their capture; the API's safe error messages alone cannot control upstream logging.

## Deploy and roll back

1. Obtain an approved, immutable application revision and record the currently running package/image, runtime, configuration, identity, network rules, and rollback owner. Prepare the required Functions host storage, Azure OpenAI deployment, secret access, and network connectivity using the organization's approved process.
2. Stage a clean Function App root using the copy steps in the [API packaging section](api.md#packaging-and-local-tests). It must contain `host.json`, `profile.ps1`, `requirements.psd1`, `Health/`, `ReviewSubmission/`, `Modules/`, `Invoke-Foreman.ps1`, `src/Review/`, `src/Reporting/`, `src/Evaluation/`, `schemas/`, `agent/instructions.md`, and `policies/change-review.md` as described there. Do not publish only `api/`, and do not include local settings, credentials, real submissions, or test output.
3. Build or provision the worker environment and dependencies for the **target** OS and architecture. Verify the supported worker, child `pwsh`, Python and `jsonschema`, writable isolated temp root, and all packaged paths in that environment. Keep application files read-only where supported; writable temp storage must be separate.
4. Configure the settings and Entra/Easy Auth boundary above. Keep ingress restricted while deploying and testing. For code packages, use the [supported deployment method for the selected plan](https://learn.microsoft.com/en-us/azure/azure-functions/functions-deployment-technologies): for example, Functions Core Tools can publish from the staged root using `func azure functionapp publish <function-app-name>`. Flex Consumption uses managed package deployment rather than ordinary ZIP push; Premium and Dedicated support ZIP deployment. For a custom container, build, scan, publish, and deploy an image using the plan's supported container process. Core Tools publishing the code does not install the missing OS or Python dependencies by itself.
5. Confirm deployment and trigger synchronization using the selected deployment method. Run the acceptance checklist in a restricted staging environment, then promote only after review. A successful health response alone is insufficient. Securely dispose of staging artifacts according to local policy.

**Rollback:** Restrict ingress if a release is unsafe; restore the previously approved immutable package or image and its compatible runtime and configuration using the same supported deployment mechanism. Restore only authorized, environment-appropriate settings and secret references, not expired token values. Where deployment slots are supported and configured, an approved reverse swap may be used; check slot-specific identity, authentication, and network settings before and after the swap. Sync triggers or restart when the deployment method requires it. Re-run health, authentication, role, ingress, and synthetic-review checks, then restore traffic only when they pass. Review cleanup warnings and handle abandoned temporary data safely.

## Timeouts and observability

The overall API deadline defaults to 200 seconds and the provider deadline to 120 seconds. The provider timeout is capped by remaining overall time; an identifiable provider timeout or outer deadline produces 504. Other provider failures, including timeouts without a trusted typed cause, may produce 500. Cleanup and process termination can take additional time. Azure Functions HTTP responses have an approximately 230-second front-end limit, and clients or proxies may have shorter limits. A client timeout does not prove processing stopped; there is no queue or asynchronous continuation.

Use [Application Insights and Log Analytics](https://learn.microsoft.com/en-us/azure/azure-functions/functions-monitoring) with appropriate retention, access control, sampling, and redaction. Monitor function request count, duration and failure rates; distinguish 400/401/403/413/415 validation or access failures from 500, 502, and 504 operational failures. Use platform request duration as an end-to-end approximation, not a separate provider-duration metric.

Function-generated responses contain a server-generated correlation ID. Generic failure and cleanup warnings include that ID without exception details. Platform invocation IDs and `operation_Id` are separate; the application does not automatically attach its correlation ID to all Application Insights telemetry or log successful responses. Have clients retain the ID securely when troubleshooting. Easy Auth, the host, or a proxy may reject requests before the function and return no Foreman correlation ID. Inspect telemetry configuration to ensure secrets, submitted changes, and assessment contents are not collected.

## Future API Management compatibility

Azure API Management (APIM) is **optional and not deployed by Foreman**. A future gateway could validate JWT signatures, issuer, audience and lifetime, enforce rate limits, and route versioned APIs. Keep Easy Auth and the application role check as the backend trust boundary unless the application is deliberately changed and revalidated. Restrict direct Function App access to prevent gateway bypass, and verify that APIM cannot forward forged identity headers. APIM does not replace backend isolation, request validation, or deployed authentication tests.

## Deployment acceptance checklist

Record evidence, environment, date, and reviewer for each row. **PASS** requires the stated evidence; **FAIL** means a test or requirement is demonstrably not met; **NOT VERIFIED** means evidence is absent or inconclusive. Offline mocks alone cannot make a deployed control PASS. All deployment statuses below are initially **NOT VERIFIED**.

| Control | PASS criteria | FAIL criteria | Status |
| --- | --- | --- | --- |
| Functions runtime | Supported v4 and selected PowerShell worker run the packaged app on the target plan. | Unsupported runtime, startup failure, or required executable missing. | NOT VERIFIED |
| Python dependencies | Target instances and child processes find Python and import compatible `jsonschema`; validation runs. | Python, package, or validator unavailable. | NOT VERIFIED |
| Temporary-directory permissions | Synthetic concurrent requests use isolated private writable directories and clean up; OS permissions and abandoned-file handling are verified. | Shared/unprotected storage, interference, or unhandled cleanup failure. | NOT VERIFIED |
| Entra authentication | Intended tenant and audience authenticate through configured Easy Auth; missing identity is rejected. | Missing or invalid authentication reaches a review. | NOT VERIFIED |
| Application-role authorization | Authorized app-only caller proceeds; valid caller without `Foreman.Review.Submit` receives 403 without review execution. | Missing or incorrect role can execute a review. | NOT VERIFIED |
| Invalid token rejection | Missing, expired, wrong-issuer, wrong-audience, and invalid-signature tokens are rejected. | Any such token is accepted. | NOT VERIFIED |
| Ingress isolation | Every reachable ingress passes through Easy Auth and forged identity headers cannot impersonate a caller. | Direct worker access or identity-header spoofing succeeds. | NOT VERIFIED |
| Request validation | An authorized caller gets expected 400/413/415 outcomes for malformed, schema-invalid, unsafe-ID, oversized, and unsupported-content requests; UTF-8 and framing are verified. | Invalid inputs are accepted or limits are bypassed. | NOT VERIFIED |
| Azure OpenAI connectivity | An approved synthetic request succeeds with the exact deployed endpoint, model, API version, schema, authentication, quota, and network path. | Configuration, compatibility, authentication, quota, or connectivity prevents the review. | NOT VERIFIED |
| Assessment validation | Successful synthetic output has the submitted change ID and passes the assessment schema; invalid assessments are rejected in controlled tests of the deployed artifact. | An invalid or mismatched assessment is returned as success. | NOT VERIFIED |
| Evidence integrity | Controlled tests of the deployed artifact reject unsupported evidence claims and missing references. | Evidence-integrity failures produce a successful assessment. | NOT VERIFIED |
| Markdown reporting | A synthetic review generates a nonempty report before success; the report is not retained or returned by the API. | Missing or empty report permits success, or retention differs from the stated contract. | NOT VERIFIED |
| HTTP error mapping | Controlled tests confirm safe 500, invalid-assessment 502, and identifiable timeout 504; no error exposes secrets or paths. | A tested failure is misclassified, returns success, or leaks details. | NOT VERIFIED |
| Logging and credential protection | Request duration and failure telemetry are available; logs, diagnostics, and storage exclude credentials and sensitive payloads, with restricted access. | Secrets or sensitive payloads appear in telemetry, or required monitoring is unavailable. | NOT VERIFIED |

Use offline Pester tests for controlled invalid provider outputs and cleanup faults; for deployed-artifact checks, use an isolated staging process with synthetic inputs and controlled substitutes. Do not add a test endpoint, bypass Easy Auth, or spoof hosting trust variables. Test identity-header rejection only against an authorized, protected staging environment. A real synthetic Azure OpenAI acceptance request may incur charges and must be explicitly authorized.
