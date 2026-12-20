# Foreman-M365

**Open-source change assurance framework for Microsoft 365.**

*Independent review. Evidence before implementation.*

Foreman-M365 explores how structured review standards, AI-assisted reasoning, and read-only technical evidence can improve peer reviews of proposed Microsoft 365 changes.

## Who it's for

Microsoft 365 administrators, security engineers, enterprise architects, and change reviewers who want to challenge change submissions before implementation.

## Project status

**Experimental foundation only.** This initial commit contains a review standard, agent instructions, one synthetic change, and a roadmap. There is **no deployed agent, working analyzer, live tenant integration, or automated evaluation** yet.

## Intended review

Foreman assesses proposed changes across six dimensions:

1. Security impact
2. Scope and dependencies
3. Implementation quality
4. Rollback readiness
5. Validation adequacy
6. Operational readiness

Reviews are advisory. Foreman does not approve, reject, or implement changes.

## Start here

- [Change review standard](policies/change-review.md)
- [AI reviewer instructions](agent/instructions.md)
- [Synthetic CA exclusion example](examples/changes/CHG001-ca-exclusion.json)
- [Architecture](docs/architecture.md)
- [Roadmap](docs/roadmap.md)

## Design principles

- **Offline-first core:** Future PowerShell checks must work with local JSON snapshots without Azure.
- **AI-assisted, evidence-grounded:** AI interprets change plans; deterministic tools establish technical facts.
- **Read-only:** Collectors and analysis must not change production configuration.
- **Least privilege:** Request only the permissions necessary for the evidence being collected.
- **Explicit uncertainty:** A potential exposure is not a confirmed bypass; missing data is not a clean bill of health.
- **Human accountability:** Formal change approval remains with authorized people.

## Future enterprise integration

A future enterprise implementation may use Azure Logic Apps agent loops, Azure Automation, Microsoft Graph, Azure Blob Storage, Log Analytics, Teams, and ServiceNow. These are planned integrations, not dependencies of this foundation.

## Public and private boundaries

The public project will contain generic rules, schemas, PowerShell analyzers, collectors, synthetic fixtures, and reusable integration contracts. Tenant snapshots, internal standards, ServiceNow configuration, and credentials belong in private enterprise deployments.

## Security and licensing

Do not publish secrets, internal change records, tenant configuration, or confidential findings. See [SECURITY.md](SECURITY.md).

**License pending:** No open-source license is granted until ownership and publication rights are confirmed and a LICENSE file is added. Do not describe this repository as licensed open source until then.

Note: The name Foreman-M365 is a working name and is not affiliated with the existing Foreman infrastructure management project.
