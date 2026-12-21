# Assessment contracts (v0.1 draft)

- `change-request.schema.json`: synthetic change submissions.
- `change-assessment.schema.json`: output contract for future reviewers.
- `expected-result.schema.json`: evaluation fixtures, **never agent knowledge**.

The ten fixtures contain **minimum seeded findings**, not exhaustive security conclusions. `minimumSeverity` is a threshold for later evaluation, not an exact string match. Dimension statuses are provisional review expectations and may be refined after expert validation. `NormalApproval` is an advisory recommendation, never an actual approval.

Evidence status `SnapshotValidated` or `LiveValidated` is reserved for future integrations. Documentation-only v0.1 reviewers must use `DocumentationOnly` or `Incomplete`.

## Validation

Install a JSON Schema Draft 2020-12 validator such as Python `jsonschema`, then validate each fixture against its schema. Commit 5 will provide an offline automated evaluation runner.
