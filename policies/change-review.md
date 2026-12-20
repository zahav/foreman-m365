# Foreman change review standard

This is a generic, proposed review standard, not an organization's approved security policy.

Each dimension is classified as **Pass**, **Concern**, **InsufficientInformation**, or **NotApplicable**.

## CR-001 Security impact
Identify potential regressions in authentication, authorization, device trust, application privileges, or data protection. Separate configuration facts from hypothetical consequences.

## CR-002 Scope and dependencies
Require clear affected users, groups, devices, applications, services, assignments, and known dependencies.

## CR-003 Implementation quality
Check target objects, prerequisites, sequencing, pilot or rollout strategy, and reproducible steps.

## CR-004 Rollback readiness
Check rollback triggers, previous-state capture, reversal steps, responsible owner, and restoration tests. Consider effects that cannot be undone by reverting a setting.

## CR-005 Validation adequacy
Require measurable success criteria, functional tests, negative/security tests where relevant, and evidence retention.

## CR-006 Operational readiness
Check monitoring, communications, support ownership, and post-change follow-up.

## Evidence and authority
Every material finding should point to a submitted field or trusted tool result. Unknowns must remain unknown. All recommendations are advisory and require authorized human decision-making.
