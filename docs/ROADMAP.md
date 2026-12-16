# Roadmap

The offline native demo and portable unit tests are implemented. The milestones below describe remaining acceptance and release work. This document does not authorize deployments or upstream mutations.

| Milestone | Scope and acceptance |
| --- | --- |
| Repository bootstrap | License, bilingual README, development and design policy, roadmap; inspect and review the initialization PR. |
| Native foundation | Standard Xcode project, native navigation, local demo, String Catalog, test targets and macOS CI; unsigned simulator build and tests pass. |
| v0.1.0 client foundation | Coordinate upstream native authentication and capability/API contracts; safely connect a user-configured instance, list/search/read mail, select domains and addresses, handle expiry and failures; verify on iPhone against an isolated service. |
| Daily mail workflows | Compose/reply/forward, attachments, draft conflicts, flags, labels, archive, trash, quarantine and delivery status; preserve From and send idempotency; verify cross-client state. |
| FlareMail parity | Domain/address lifecycle, AI summaries/translation, provider status, Telegram and integration management as supported by upstream; documented Web parity matrix with unsupported features explicitly marked. |
| Native enhancements | APNs, Face ID app lock, sharing, privacy-aware offline sync, adaptive iPad layout, TestFlight and App Store readiness; verify privacy and real device behavior. |
| Future expansion | Independent Outlook/Gmail adapters and macOS support; assess provider authorization and distribution requirements before starting. |

## Native foundation follow-up

1. Verify the inbox-to-reader flow and Simplified Chinese presentation on an iPhone simulator.
2. Add UI tests and reproducible CI.
3. For the live client milestone, inspect pinned upstream routes, authentication and CSRF. Document the native API and authorization gaps and coordinate any server changes upstream.

Do not implement third-party providers, remote push infrastructure or a new backend merely to satisfy the first milestone.
