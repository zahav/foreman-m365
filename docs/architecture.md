# Architecture direction

Foreman-M365 is designed around three independent concerns:

1. **Review policies and AI instructions:** Interpret submitted plans and identify documentation, security, and operational concerns.
2. **Deterministic technical validation:** Future offline PowerShell analyzers compare proposed changes with versioned configuration snapshots and return evidence-backed findings.
3. **Optional orchestration and integration:** Enterprise hosts may invoke the same analyzers through Azure Automation and Logic Apps, with Teams or ServiceNow as presentation and workflow systems.

The AI must not invent configuration facts or override deterministic findings. Technical tools must be read-only and accept validated, allowlisted operations. The core should not require Azure or an AI subscription.

## Trust boundaries

- Change text and AI outputs are untrusted inputs.
- A deterministic dispatcher authorizes which tool and snapshot may be used.
- Snapshots include source, collection time, completeness, and schema version.
- Human reviewers retain change approval authority.

All cloud components are future plans, not part of this commit.
