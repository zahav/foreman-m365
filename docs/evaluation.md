# Offline AI review evaluation

Commit 5 evaluates saved Foreman AI responses; it does **not** invoke an AI model or access Azure/Microsoft Graph.

## Requirements
- PowerShell 7+
- Python 3 with `jsonschema` (`python3 -m pip install jsonschema`)
- Pester 5+ for tests

## Run

```powershell
./src/Evaluation/Invoke-ForemanEvaluation.ps1 -ChangeFile ./examples/changes/CHG001-ca-exclusion.json -ExpectedFile ./examples/expected-results/CHG001-expected.json -ActualFile ./local/actual-results/CHG001-actual.json -OutputFile ./local/results/CHG001-evaluation.json
Invoke-Pester ./tests/Evaluation.Tests.ps1
```

Create the local output directory first. Do not feed expected-results fixtures to the reviewer.

## Checks
- JSON Schema Draft 2020-12 compliance (using Python jsonschema)
- Expected recommendation and all six review dimensions
- Required finding ID/category/minimum severity
- Unexpected and missing findings
- Documentation-only evidence status, source type, field references, and duplicate IDs

## Limitations
- `forbiddenClaims` is a semantic review checklist, **not** an exact phrase blocklist. Unsupported claims in prose need human review.
- Finding-ID matches do not prove semantic correctness. Unexpected findings are marked for review, not automatically false positives.
- `Pass` means deterministic checks passed; semantic evidence review is still required.
- No actual model evaluation results are included.
