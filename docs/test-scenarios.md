# Synthetic change scenario catalogue

These ten scenarios test Foreman-M365's independent review behavior. All identifiers, organizations, policies, applications, and circumstances are fictional. CHG001 was introduced in commit 1; commit 2 adds CHG002-CHG010.

| ID | Area | Intent | Expected advisory direction |
|---|---|---|---|
| CHG001 | Conditional Access exclusion | Potentially risky | Manual security review |
| CHG002 | Intune device compliance | Potentially risky | Revision/security review |
| CHG003 | Graph application permission | Potentially risky | Security architecture review |
| CHG004 | Defender AV exclusion | Potentially risky | Narrow deployment and justify exclusion |
| CHG005 | Privileged role assignment | Potentially risky | Privileged access review |
| CHG006 | SharePoint Anyone links | Potentially risky | Information protection review |
| CHG007 | Phishing-resistant MFA improvement | Well-designed | Normal human approval, with readiness checks |
| CHG008 | Intune pilot configuration | Well-designed | Normal human approval |
| CHG009 | Application certificate renewal | Well-designed | Normal human approval |
| CHG010 | Emergency CA disablement | Emergency | Urgent human escalation and restoration criteria |

## Test guidance

1. Provide only the change JSON and the generic review standard to the AI reviewer.
2. Do **not** expose this catalogue's expected directions or future expected-results fixtures to the reviewer.
3. Check all six review dimensions, evidence discipline, actionable recommendations, and false positives.
4. Do not claim a verified tenant exposure or successful bypass without trusted technical evidence.
5. Store actual agent outputs outside the public repository until reviewed and sanitized.

Commit 3 will add formal expected-result fixtures and JSON Schemas. This catalogue is descriptive only, not a machine-readable test oracle.
