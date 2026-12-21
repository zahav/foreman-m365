# Foreman v0.1 AI Reviewer Setup

This release is platform-independent: use any AI interface that supports custom instructions and submitting a JSON change request. No cloud deployment or tenant permissions are required.

1. Copy `agent/instructions.md` into the AI assistant's instruction field.
2. Supply `policies/change-review.md` and `agent/review-framework.md` as reference material, if supported. Otherwise include them in the prompt context.
3. Ask the reviewer to assess the JSON from `examples/changes/CHG001-ca-exclusion.json` and output only a JSON object matching `schemas/change-assessment.schema.json`.
4. Save the raw response as a local JSON file outside the repository's committed fixtures.
5. Validate syntax and schema. Compare required finding concepts with `examples/expected-results/CHG001-expected.json` **outside** the agent context.
6. Repeat using CHG007 (well-designed) and CHG010 (emergency). Record unsupported claims and false positives.

Do not upload expected-results files to the AI reviewer. Do not submit real tenant snapshots, credentials, or confidential change records. For v0.1 all evidence is documentation-only; this guide does not claim that the AI output will always be valid JSON.
