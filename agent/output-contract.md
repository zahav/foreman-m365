# Assessment Output Contract

The authoritative contract is `schemas/change-assessment.schema.json` from Commit 3. Use JSON Schema Draft 2020-12 validation outside the model; instructions do not guarantee schema compliance.

- `assessmentId`: nonempty identifier for the review (for local tests, a unique generated identifier is acceptable).
- `changeId`: copy exactly from submitted change.
- `recommendation`: NormalApproval, RevisionRequired, ManualReviewRequired, or EmergencyEscalation.
- `evidenceStatus`: DocumentationOnly or Incomplete for v0.1.
- `reviewDimensions`: exactly six named statuses.
- `findings`: each has id, category, severity, confidence, sourceType, description, requiredAction, evidenceRefs.
- `requiredActions`: concise actionable strings; may be empty for sound changes.
- `limitations`: describe absent tenant evidence and unresolved technical questions.

Do not treat the expected-result fixtures as the agent's source of truth. The test harness evaluates the response after generation.
