# AI Reviewer Smoke Tests

Run three independent, fresh-context reviews using CHG001, CHG007, and CHG010. Record the raw JSON response, whether it parses, schema validity, recommendation, missed concerns, unexpected concerns, and unsupported technical assertions.

- **CHG001:** Identify potential authentication regression and inadequate validation; no confirmed bypass claim.
- **CHG007:** Recognize a staged phishing-resistant MFA improvement; avoid automatic high-risk escalation.
- **CHG010:** Recognize the emergency while requiring restoration criteria and urgent human escalation.

Expected-results fixtures are held out of the agent context. Full automated scoring is planned for Commit 5. These are test instructions, not claims of completed model testing.
