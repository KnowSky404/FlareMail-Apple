# Spec-driven collaboration

Adopted from [Manifest 7a08e93](https://github.com/KnowSky404/Manifest/tree/7a08e933a59b5ef65061a83779473468bebb269a)
under the base and native-apple profiles. The lead owns scope, dependencies,
integration, evidence and delivery. Define scope/non-goals, risk and
acceptance IDs before material implementation. A role is a responsibility,
not a requirement to start a separate agent.

| Responsibility | FlareMail-Apple scope |
| --- | --- |
| Product | Define observable mobile behavior, scope and Web parity. |
| Architecture/contract | Pin the upstream API revision, state compatibility and define ownership of shared contracts. |
| Native UI | Own SwiftUI, VoiceOver, navigation and appearance work in assigned files. |
| Client core | Own session, isolated request execution, security and model contracts. Changes to the separate server need separate authorization. |
| QA/review | Design synthetic cases from the spec; record simulator and device evidence separately. Review the exact diff independently. |

Record task ID, owner, dependencies, allowed files, spec revision, acceptance
IDs, output and verification. Start only ready tasks; use separate worktrees
and serialize overlapping writes even when worktrees differ. Shared schemas,
project files, workflows and lockfiles have one concurrent writer. If a
shared contract changes, pause affected work, update the spec and revalidate.
Workers hand off revision/diff, commands, results and blockers. Lead checks the
combined result on its actual base and maps every acceptance ID to pass, fail,
or pending evidence. No actual mail, credentials or private logs enter specs,
PRs or fixtures.

## Adoption scenarios (procedural simulations)

| Scenario | Expected application |
| --- | --- |
| C0/R0 wording edit | Lead alone, check link/fact, review diff; no required delegation. |
| C2/R2 server-scoped mailbox query UI | Contract owner pins query/filter/cursor behavior before assigning separate UI/core files. QA owns synthetic cases and lead checks integrated results. |
| C3 architecture redesign without workers | Record fallback, serialize contract/core/UI milestones and retain independent review and device gates as pending if unavailable. |
| C0/R3 single-line auth change with only author review | A second pass by the author is not independent. Integration remains blocked. |

These are not executed release, mailbox or device acceptance tests.
