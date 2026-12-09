# Roadmap

All milestones below are planned, not released. This document does not authorize deployments or upstream mutations.

| Milestone | Scope and acceptance |
| --- | --- |
| Repository bootstrap | License, bilingual README, development and design policy, roadmap; inspect and review the initialization PR. |
| Native foundation | Standard Xcode project, native navigation, local demo, String Catalog, test targets and macOS CI; unsigned simulator build and tests pass. |
| v0.1.0 client foundation | Coordinate upstream native authentication and capability/API contracts; safely connect a user-configured instance, list/search/read mail, select domains and addresses, handle expiry and failures; verify on iPhone against an isolated service. |
| Daily mail workflows | Compose/reply/forward, attachments, draft conflicts, flags, labels, archive, trash, quarantine and delivery status; preserve From and send idempotency; verify cross-client state. |
| FlareMail parity | Domain/address lifecycle, AI summaries/translation, provider status, Telegram and integration management as supported by upstream; documented Web parity matrix with unsupported features explicitly marked. |
| Native enhancements | APNs, Face ID app lock, sharing, privacy-aware offline sync, adaptive iPad layout, TestFlight and App Store readiness; verify privacy and real device behavior. |
| Future expansion | Independent Outlook/Gmail adapters and macOS support; assess provider authorization and distribution requirements before starting. |

## First implementation task

1. Create a real Xcode project and demo shell with localized native screens, unit/UI test targets and no production secrets.
2. Validate unsigned simulator build and tests on macOS; configure reproducible CI.
3. Inspect pinned upstream routes, authentication and CSRF; document the native API/authorization gap and coordinate a separate server PR before claiming live access.

Do not implement third-party providers, remote push infrastructure or a new backend merely to satisfy the first milestone.
