# HTTP API

The Azure Functions v4 PowerShell project provides a health endpoint and a synchronous review endpoint. After authentication and validation, the endpoint invokes the existing review workflow, validates its assessment, and generates a Markdown report before returning the assessment. Nothing is queued or durably stored. This integration is not production-ready until deployment, authentication, and provider access have been verified.

See the [deployment and operations guide](api-deployment.md) for runtime configuration, security requirements, and deployment acceptance checks.

## Review submission

`POST /api/v1/reviews` accepts a UTF-8 `application/json` body conforming to [`change-request.schema.json`](../schemas/change-request.schema.json). The schema is unchanged. The `changeId` must additionally be 1-128 ASCII letters, numbers, underscores, or hyphens, beginning with a letter or number. Submitted properties are data, not filesystem paths or instructions to execute.

`FOREMAN_API_MAX_REQUEST_BYTES` controls the maximum request size in bytes, from 1 to 10485760; the default is 1048576. The function checks the actual UTF-8 body size and rejects an invalid or mismatched `Content-Length` when supplied. It also limits JSON nesting to 64 levels. Set the Functions host's `FUNCTIONS_REQUEST_BODY_SIZE_LIMIT` to an appropriate value as well: the host buffers requests before this function runs, so the function limit alone is not an ingress memory limit. Host-level rejections may have different response bodies.

The PowerShell worker can decode incoming bytes to a string before handing `RawBody` to the function. If decoding has already replaced invalid bytes, the original byte sequence is unavailable to the function; enforce strict UTF-8 at ingress if required.

Example request (replace the bearer token with an Entra access token acquired for the API):

```http
POST /api/v1/reviews HTTP/1.1
Content-Type: application/json
Authorization: Bearer <access-token>

{
  "changeId": "CHG001",
  "workload": "Microsoft Entra ID",
  "changeType": "ConditionalAccess",
  "operation": "AddGroupExclusion",
  "description": "Review a proposed exclusion.",
  "justification": "Synthetic example.",
  "implementationPlan": ["Review the proposed change."],
  "rollbackPlan": ["Restore the prior configuration."],
  "validationPlan": ["Verify the outcome."]
}
```

After authentication, authorization, validation, and successful review and report generation, the function returns HTTP 200. This abbreviated example omits the assessment's required review dimensions and other fields; the actual `assessment` conforms to [`change-assessment.schema.json`](../schemas/change-assessment.schema.json):

```json
{
  "changeId": "CHG001",
  "assessmentId": "assessment-synthetic-001",
  "recommendation": "ManualReviewRequired",
  "evidenceStatus": "DocumentationOnly",
  "assessment": { "...": "validated assessment fields" },
  "workflowStatus": "Completed",
  "correlationId": "82f97112-f195-42ef-9e48-223165c8011d"
}
```

The Markdown report is generated and checked but is not returned or retained. The assessment is advisory, may contain submitted information, and is not an approval. Clients must protect the response. No future processing is implied.

The function writes the submitted change into a unique request-scoped directory created with .NET `CreateTempSubdirectory`, invokes `Invoke-Foreman.ps1` in a separate PowerShell process, and redirects the child process's temporary directory there. It verifies the assessment and nonempty report, rechecks the assessment schema, identity, and existing evidence-integrity rules, and attempts to remove only that directory before responding. If cleanup alone fails, the response is HTTP 500. If review and cleanup both fail, the original review error remains the response; a separate warning records the cleanup failure with the correlation ID but without paths or exception details.

Temporary data can remain if the host terminates abruptly or cleanup fails. Monitor cleanup warnings and arrange safe operational cleanup of abandoned directories. On Unix, .NET creates the directory with owner-only permissions; on Windows, it inherits the temp root's ACL, which must restrict access to the Function App identity. The Azure Functions temp root must be private, trusted, and writable by that identity; random names alone are not access control. Prevent untrusted local users from modifying the temp root or application files. The deployed filesystem permissions and isolation have not been verified by offline tests.

`FOREMAN_API_TIMEOUT_SECONDS` bounds synchronous request processing to 1-200 seconds (default 200). `FOREMAN_API_PROVIDER_TIMEOUT_SECONDS` sets the existing provider timeout to 1-200 seconds (default 120), capped by the remaining request time. The workflow process is terminated on the outer deadline. Cleanup and process termination can take additional time and cannot be guaranteed after host termination. Azure's HTTP front end may time out around 230 seconds; proxies can impose shorter limits. Set limits appropriate to the deployment and do not assume a timed-out client means processing completed. There is no queue or asynchronous continuation.

## Authentication and authorization

Deploy only behind [App Service Authentication (Easy Auth)](https://learn.microsoft.com/azure/app-service/overview-authentication-authorization) with Microsoft Entra ID enabled and unauthenticated requests rejected with HTTP 401, not redirected. Configure a tenant-specific issuer and the intended API audience in Easy Auth. Easy Auth must validate the token signature, issuer, audience, and expiration before forwarding requests. Require HTTPS, restrict administrative access to the app and its configuration, and ensure **every** ingress path goes through Easy Auth. Do not expose the Functions worker directly.

1. Register an Entra API application with an application ID URI and define an enabled app role with value `Foreman.Review.Submit` and allowed member type `Application`.
2. Register the calling application, grant it the API's application permission for that role, and grant tenant administrator consent. Obtain an app-only access token for the API's `/.default` scope.
3. Configure the Function App's Easy Auth provider for the API registration and tenant, its allowed audience(s), and the 401 unauthenticated action. Enable token-store/claims mapping as required by the hosting configuration.
4. Only after configuring the boundary, set `FOREMAN_TRUST_EASY_AUTH` to the exact value `true` in the Function App. The function also requires the platform-provided `WEBSITE_AUTH_ENABLED=true` and a nonempty `WEBSITE_INSTANCE_ID`. Never manually set or spoof these platform variables to make an unsupported host work.
5. Before exposing the app, verify that an authorized app-only token succeeds, that missing, expired, invalid-signature, wrong-issuer and wrong-audience tokens fail, and that a valid token without the role is forbidden. Verify that externally supplied `X-MS-CLIENT-PRINCIPAL` and related headers cannot impersonate a caller on **every** ingress path. Recheck after authentication or ingress changes.

The function trusts the `X-MS-CLIENT-PRINCIPAL` injected by Easy Auth, not claims in a request body or a caller-provided token. It accepts only an `aad` principal and checks the exact role in either the `roles` or mapped role claim type. The [App Service documentation](https://learn.microsoft.com/azure/app-service/configure-authentication-user-identities) states that external requests cannot set these headers when its authentication module is enabled. The environment checks and explicit trust setting are fail-closed prerequisites, **not proof** that Easy Auth, issuer/audience restrictions, or ingress isolation are correctly configured. Some hosting configurations may not expose `WEBSITE_AUTH_ENABLED`; those configurations fail closed and must not be worked around by setting it manually.

Authentication may reject a request before the function executes. In that case Easy Auth controls the 401 response and its format; the function cannot add its own correlation ID. Global Easy Auth settings may also protect the health route.

## Errors

Function-generated errors use this JSON shape, with a new server-generated correlation ID on each request:

```json
{
  "error": {
    "code": "invalid_change",
    "message": "The request does not match the change-request schema.",
    "correlationId": "82f97112-f195-42ef-9e48-223165c8011d"
  }
}
```

| HTTP | Codes | Meaning |
| --- | --- | --- |
| 400 | `invalid_json`, `invalid_change`, `unsafe_change_id`, `invalid_request` | Malformed JSON, schema failure, unsafe ID, or invalid length header |
| 401 | `unauthenticated` | Missing trusted authentication context or authentication configuration |
| 403 | `forbidden` | Required application role missing |
| 405 | `method_not_allowed` | Method is not POST |
| 413 | `request_too_large` | Request exceeds the configured limit |
| 415 | `unsupported_media_type` | Content type is not JSON with UTF-8 encoding |
| 500 | `internal_error` | Configuration, workflow, provider, validator, cleanup, or unexpected internal failure |
| 502 | `invalid_assessment` | Assessment identified as invalid or inconsistent |
| 504 | `review_timeout` | An identifiable provider timeout or the function's overall deadline was reached |

The workflow classifies explicit assessment validation failures and provider `TimeoutException`s, including those directly wrapped in an `OperationCanceledException`. Other provider failures, including cancellations without a typed timeout cause or timeouts identifiable only from their messages, return generic 500 rather than guessing from error text. Error responses do not include validator diagnostics, submitted payloads, tokens, or internal paths. Easy Auth, the Functions host, or an upstream proxy may reject requests before the function and return their own status and body.

## Packaging and local tests

The API baseline is Azure Functions runtime v4 with the PowerShell 7.6 worker, which requires .NET 10 for local worker execution. The API also requires an executable `pwsh` on PATH, Python 3, and the `jsonschema` package. The standalone local CLI continues to support PowerShell 7+. Choose a supported hosting environment that supplies these dependencies. Configure `AZURE_OPENAI_ENDPOINT`, `AZURE_OPENAI_DEPLOYMENT`, and either `AZURE_OPENAI_AUTH_TOKEN` or `AZURE_OPENAI_API_KEY`; `AZURE_OPENAI_API_VERSION` is optional. Manage credentials securely outside source control. The existing runner restricts the endpoint to approved Azure OpenAI hostnames.

The Function App deployment root must include `Invoke-Foreman.ps1`, `src/Review`, `src/Reporting`, `src/Evaluation`, `schemas`, `agent/instructions.md`, and `policies/change-review.md` alongside `host.json`, the function directories, and `Modules`. Publishing only the repository's `api` directory will fail closed with HTTP 500.

For example, from the repository root, stage only the required tracked files in a new temporary directory before publishing:

```powershell
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("foreman-api-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $stage, "$stage/src/Review", "$stage/src/Reporting", `
    "$stage/src/Evaluation", "$stage/schemas", "$stage/agent", "$stage/policies" | Out-Null
Copy-Item ./api/Health, ./api/ReviewSubmission, ./api/Modules -Destination $stage -Recurse
Copy-Item ./api/host.json, ./api/profile.ps1, ./api/requirements.psd1 -Destination $stage
Copy-Item ./Invoke-Foreman.ps1 -Destination $stage
Copy-Item ./src/Review/Invoke-ForemanReview.ps1 -Destination "$stage/src/Review"
Copy-Item ./src/Reporting/ConvertTo-ForemanReport.ps1 -Destination "$stage/src/Reporting"
Copy-Item ./src/Evaluation/Test-ForemanAssessment.ps1, ./src/Evaluation/validate_schema.py -Destination "$stage/src/Evaluation"
Copy-Item ./schemas/change-request.schema.json, ./schemas/change-assessment.schema.json -Destination "$stage/schemas"
Copy-Item ./agent/instructions.md -Destination "$stage/agent"
Copy-Item ./policies/change-review.md -Destination "$stage/policies"
```

Publish from the staged Function App root using the supported deployment mechanism for the chosen hosting plan. Provision Python and `jsonschema` in that runtime separately; staging does not install them. Do not include local settings, credentials, or synthetic test credentials in deployment artifacts.

For local host verification, install Azure Functions Core Tools v4 with PowerShell 7.6 worker support and .NET 10. On macOS, one option is Homebrew:

```bash
brew tap azure/functions
brew install azure-functions-core-tools@4 dotnet@10
export DOTNET_ROOT="$(brew --prefix dotnet@10)/libexec"
export PATH="$DOTNET_ROOT:$PATH"
dotnet --list-runtimes
func --version
```

In the same shell, copy `api/local.settings.example.json` to the ignored `api/local.settings.json` if it does not already exist. In its `Values` object, set `FUNCTIONS_WORKER_RUNTIME` to `powershell` and the required `FUNCTIONS_WORKER_RUNTIME_VERSION` to `7.6`; the example already contains both. The generic `~7` does not select 7.6. Run `func start` from `api`, and check `GET /api/health`. For Azure, select the worker through the hosting plan's runtime configuration rather than relying on this local setting.

The PowerShell worker exposes the request's `RawBody` separately from the automatically deserialized `Body`; the function validates the raw representation. Easy Auth is not present locally: valid and malformed submissions fail closed with 401 before application body validation, including requests with forged identity headers. Never set the Easy Auth trust or platform variables to simulate authentication on a running host.

Run offline tests with `Invoke-Pester ./tests -Output Detailed`. Pester mocks the authentication boundary for request handling and uses synthetic principals for isolated parsing tests. These tests do **not** validate token cryptography, actual Easy Auth configuration, header stripping, Azure deployment, or live Entra role assignment.

## Limitations

The Functions PowerShell worker may not provide bodies for some requests without `Content-Length`, such as chunked requests; verify the deployed ingress and use a supported request framing. The API does not independently verify tenant configuration, persist results, or implement an asynchronous workflow. Deployed Easy Auth and live Azure OpenAI integration have not been verified by the offline tests. Foreman remains advisory, and human reviewers retain approval responsibility.
