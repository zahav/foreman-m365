# Quick start: Foreman-M365 v0.1

1. Read `policies/change-review.md` and `agent/instructions.md`.
2. Configure an AI assistant with those instructions and the assessment contract in `schemas/change-assessment.schema.json`.
3. Submit `examples/changes/CHG001-ca-exclusion.json`. Do **not** provide the expected-result fixture to the assistant.
4. Save the raw JSON assessment locally as `local/actual-results/CHG001-actual.json`.
5. Install PowerShell 7, Pester 5, Python 3, and Python's `jsonschema` package.
6. From the repository root, run:

```powershell
Invoke-Pester ./tests/Evaluation.Tests.ps1 -Output Detailed
./src/Evaluation/Invoke-ForemanEvaluation.ps1 `
  -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
  -ExpectedFile ./examples/expected-results/CHG001-expected.json `
  -ActualFile ./local/actual-results/CHG001-actual.json
```

A schema-valid response is not necessarily factually correct. Review findings manually, particularly unsupported verification claims and false positives.
