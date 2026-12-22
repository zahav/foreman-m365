# Markdown reporting

## Purpose

Foreman-M365 converts a validated change request and assessment into a deterministic Markdown change assurance report. Reporting is offline and does not invoke Azure OpenAI or modify Microsoft 365.

## Prerequisites

- PowerShell 7+
- Python 3 with the existing `jsonschema` package
- A change request and assessment that conform to the repository schemas

## Command syntax

```powershell
pwsh -File ./src/Reporting/ConvertTo-ForemanReport.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -AssessmentFile ./path/to/CHG001-actual.json `
    -OutputFile ./local/reports/CHG001-review.md
```

To return Markdown without writing a file, omit `-OutputFile`:

```powershell
pwsh -File ./src/Reporting/ConvertTo-ForemanReport.ps1 `
    -ChangeFile ./examples/changes/CHG001-ca-exclusion.json `
    -AssessmentFile ./path/to/CHG001-actual.json
```

## Report structure

Reports contain the advisory recommendation, evidence status, executive assessment, six review dimensions, findings, required actions, evidence references, limitations, human decision guidance, and technical metadata.

Assessment values are preserved. Change and assessment text is escaped before it is placed in Markdown so submitted content cannot add headings, links, tables, or HTML.

## Validation and output handling

The command rejects missing, empty, malformed, or schema-invalid JSON. It requires an exact case-sensitive change-ID match and runs the existing evidence-integrity validation before generating a report.

When `-OutputFile` is supplied, parent directories are created as needed, UTF-8 Markdown is written, and an existing file is never overwritten. Failed writes are cleaned up where possible. Without `-OutputFile`, the Markdown is returned to the caller.

## Known limitations

Reporting is advisory and deterministic; it does not independently verify tenant configuration, call Microsoft Graph, or perform another AI review. The current assessment integrity rules allow documentation-based or incomplete evidence only.
