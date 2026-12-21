# FlareMail-Apple: Web parity roadmap

## Product goal

Make the iPhone app a convincing daily client for the same FlareMail workspace, not a copy of the Web settings menu. Users should be able to connect their own instance, find and read mail, reply from the right address, and see the same result on the Web. Start with one FlareMail Owner and multiple owned domains and addresses. An address is a mail identity, not another login. Native layout and interactions can differ; mail semantics cannot.

Baseline: [FlareMail Web c655e89](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076), [user-facing feature inventory](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/README.md) and [pinned API contract](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/API.md). Source evidence is not evidence that any specific deployment has the same capabilities.

## Current implementation

- Offline sample inbox, archive and sent views, plain-text reader, loading, empty and retry states. Sent rows show and search the synthetic recipient rather than the local sender. Inbox and Archive support an Unread filter. Opening a synthetic row marks it read for the current app session and keeps its reader open even when the row leaves Unread. No changes persist or touch a mailbox. The sample identity selector combines exact domain/address scope with folder, search and unread state, using inward delivery identity and outward sending identity rather than the counterpart. The plain-text reader can expand explicitly linked bundled messages from its sample identity, without guessing conversation membership from subject text.
- A sample row can be starred or unstarred in its context menu; the mark follows the row across compatible in-session searches only. This demonstrates the UI interaction, not the Web starred section, durable state, or live flag mutation.
- The [offline read contract](READ_ONLY_CONTRACT.md) gates fixture mailbox, inbound detail and sent body reads by session and capability. Exact payloads were checked against local Web `9e0dbaa`. Revalidate them against the target revision before live integration.
- No live authentication, mailbox traffic, mail write, or physical-device acceptance. The offline search increment is separate from live Web search.

## Delivery order

| Priority / batch | Build | Acceptance |
| --- | --- | --- |
| P0 / A. Find mail offline | Native search within the selected sample folder; query/clear/no results/retry; preserve outgoing request scope and reject stale responses. | Reproducible counterpart, subject and snippet search, including accented and full-width input. Clear the query from the no-results state without leaving the folder. Search uses the current folder by default; the optional all-folder scope shows each result’s originating folder, and a blank query always restores the selected folder. No claim of Web full-text or operator parity. |
| P0 / B. Connect and read one real mailbox | Agree on a narrow native session contract, starting with the owner's Cloudflare Access deployment. Add version/capability checks, session lifecycle, sign-out and a read-only `mailbox → detail` client. Do not make the demo contingent on network access. | On an authorized, isolated environment: sign in, read a fixture page and both inbound/sent text, handle expiry without retry loops, and clear account data on sign-out. On iPhone, no credential sharing with the Web browser and no production fallback. |
| P0 / C. Find and triage real mail | Add server-side search, query operators, unread counts, domain/address scope and core flags. Add star, read/unread and archive first; then trash/restore, categories/labels and bulk actions. | Side-by-side with Web using identical fixture data. Preserve Owner, address, folder, query and cursor scope; no mutations outside the explicit selection. Test stale requests and sign-in expiry. |
| P0 / D. Complete the reply loop | Send a plain-text reply from the correct owned identity, then add compose, forward, autosaved drafts, attachments and delivery states. Retain a Web escape hatch for unsupported actions. | Server chooses and validates sender permissions; retries do not send twice; draft changes are not lost on expiry/conflict. `submitted` is not `delivered`. Outbound testing starts with a fake provider and isolated fixtures, not real recipients. |
| P1 / E. Reading and power-user parity | Safe HTML with remote resources off by default; inbound attachments, delivery details, blocked senders and recoverable quarantine. Expand search operators and cross-folder views where not already complete. | Same semantics as Web. No scripts, forms or unsolicited remote loads. Owner-scoped attachment downloads and quarantine actions are tested. |
| P2 / F. Administration and optional productivity | Domain/address routing and catch-all controls, sender signatures, integration and provider diagnostics, AI summaries/translation, and notifications as supported by the server. | Prefer read-only status first. For writes, require server confirmation and explicit checks. Keep AI opt-in; do not bundle provider credentials client-side. Telegram and the native client's notification experience are separate. Gmail/Outlook and generic IMAP remain out of scope. |

Safe HTML and attachment reading can be developed alongside the reply work, but do not displace the plain-text daily-mail milestone.

## Product and test gates

- Product readiness is an end-to-end workflow, not a feature count: **connect → find → read → reply → confirm the result in Web**. Do not label any phase complete on mock results alone when its acceptance includes a real session.
- The [native read authorization proposal](NATIVE_READ_AUTH_PROPOSAL.md) records the upstream decision and acceptance gates.
- Web's current workspace routes depend on its existing session, and MCP is a separate read-only integration. Do not reuse a browser cookie, embed Cloudflare/Resend secrets, or broaden the MCP token. A native Cloudflare Access flow is a contract to validate, not an existing capability inferred from those routes.
- Keep verification levels separate: package fixtures, simulator/UI interactions, isolated integration, physical-device acceptance. Before the first live test, cover expired/revoked session, wrong Owner/instance, and logout cleanup; do not log mail bodies or secrets.
- Prefer native iPhone interactions, not a dashboard port: compact list/search and reader, explicit sending identity, system document picker/share sheet only where appropriate. Keep admin controls out of the daily mailbox path. Validate full Dynamic Type and accessibility on the shipping path.
- Start iPhone hardware acceptance with the offline inbox, folder switching, search, open/back and failure retry. Real account validation is a separate checkpoint after a native auth contract and isolated environment are available.
