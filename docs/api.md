# HTTP API

The Azure Functions v4 PowerShell project provides a health endpoint and a review submission boundary. The submission endpoint validates a change but does not store it, queue it, invoke the review workflow, or generate an assessment. It is not production-ready until the deployed authentication boundary and packaging have been verified.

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

After authentication, authorization, and validation, the function returns HTTP 200:

```json
{
  "changeId": "CHG001",
  "status": "validated",
  "assessmentGenerated": false,
  "reviewQueued": false,
  "message": "No assessment has been generated or queued.",
  "correlationId": "82f97112-f195-42ef-9e48-223165c8011d"
}
```

This acknowledgement is not a durable submission or a promise of later processing. Resubmit when a future workflow supports processing.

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
| 500 | `internal_error` | Configuration, validator, or unexpected internal failure |

Error responses do not include validator diagnostics, submitted payloads, tokens, or internal paths. Easy Auth, the Functions host, or an upstream proxy may reject requests before the function and return their own status and body.

## Packaging and local tests

The submission validator requires Python 3 and the `jsonschema` package in the deployed runtime, in addition to PowerShell 7 and Functions runtime v4. Choose a hosting environment that supplies them. The Function App deployment root must include `schemas/change-request.schema.json` and `src/Evaluation/validate_schema.py` alongside `host.json`, the function directories, and `Modules`. Publishing only the repository's `api` directory without these files will fail closed with HTTP 500.

For example, from the repository root, stage only the required tracked files in a new temporary directory before publishing:

```powershell
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("foreman-api-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $stage, "$stage/schemas", "$stage/src/Evaluation" | Out-Null
Copy-Item ./api/Health, ./api/ReviewSubmission, ./api/Modules -Destination $stage -Recurse
Copy-Item ./api/host.json, ./api/profile.ps1, ./api/requirements.psd1 -Destination $stage
Copy-Item ./schemas/change-request.schema.json -Destination "$stage/schemas"
Copy-Item ./src/Evaluation/validate_schema.py -Destination "$stage/src/Evaluation"
```

Publish from the staged Function App root using the supported deployment mechanism for the chosen hosting plan. Provision Python and `jsonschema` in that runtime separately; staging does not install them. Do not include local settings, credentials, or synthetic test credentials in deployment artifacts.

For local host verification, install Azure Functions Core Tools v4, copy `api/local.settings.example.json` to the ignored `api/local.settings.json`, and run `func start` from `api`. The health route is `GET /api/health`. The PowerShell worker exposes the request's `RawBody` separately from the automatically deserialized `Body`; the function validates the raw representation. Easy Auth is not present locally: valid and malformed submissions fail closed with 401 before application body validation, including requests with forged identity headers. Never set the Easy Auth trust or platform variables to simulate authentication on a running host.

Run offline tests with `Invoke-Pester ./tests -Output Detailed`. Pester mocks the authentication boundary for request handling and uses synthetic principals for isolated parsing tests. These tests do **not** validate token cryptography, actual Easy Auth configuration, header stripping, Azure deployment, or live Entra role assignment.

## Future integration

A later workflow may connect validated submissions to assessment generation and reporting. That requires an explicit durable handoff and additional security and operational design; none exists in this endpoint today. Foreman remains advisory, and human reviewers retain approval responsibility.
