# Native navigation count contract

Source: Web/API main c655e89ef8be342c4e8fa49be99f45209bbc7076,
[API documentation](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/API.md#mailbox-counts-and-read-state),
[actual authenticated metrics route](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/src/routes/api/workspace/mailbox/metrics/+server.ts),
[database aggregate](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/src/lib/server/db/mailbox.ts).

The endpoint is GET /api/workspace/mailbox/metrics, with no query
parameters for Owner-wide counts. The route checks the existing workspace
mailbox session and explicitly verifies a requested identity if present.
Its success envelope is ok=true, data.metrics and
data.metricsScope.identityFilter. Owner-wide response scope is explicitly
null, not omitted. The count is independent of page, search, and category.
Inbox unreadCount is limited to non-archived, non-deleted received mail.

The typed parser requires a valid
HTTP 200, ok=true envelope with an explicit null identity scope and safe
nonnegative integers inboxCount, unreadCount, draftsCount is required.
Unread may not exceed Inbox. Ancillary metrics are ignored. Empty, malformed,
oversized and non-success responses do not represent zero.

## Native integration and constraints

- Grant no broad new read capability. Restrict a single read-only request to
  the exact reviewed origin and path, without identity, arbitrary query,
  redirects, or non-GET access. Use the existing ephemeral cookie and
  active authenticated session. An unauthenticated response retires the
  matching session; unsupported server versions omit the optional badge.
- Publish values only after checking current connection, generation and
  Owner scope. Retire pending state on logout, expiry, instance change or
  newer request. Do not carry totals learned from a different account.
- Refresh at a deliberate valid list/session or confirmed mailbox-write
  boundary. Opening, closing or resizing navigation never fetches mail.
  Handle transient errors by hiding unavailable counts instead of inventing
  zero or displaying an old scoped value as current.
- The first visual badge should be Inbox unreadCount (not local page row
  count). Showing a draftsCount is contingent on support for a real server
  draft list. No metric grants access to a new mailbox or write endpoint.
- Synthetic transport, stale-response and app fixture lifecycle tests exercise
  the integration. Production and account acceptance remain separate.

The native session's dedicated method now constructs only this exact GET; the
arbitrary URL reader remains unchanged. The optional count is volatile, and
visible only beside Inbox (positive count; confirmed zero has no visual badge
but an accessible zero value). The session verifies before and after every
await. The workspace list is already ready before a count is fetched. A fresh
list boundary, including search/filter/folder change, and confirmed scoped
mailbox actions refresh it; pagination, opening details, and drawer visibility
alone do not. Pending and uncertain writes clear the value. Unsupported or
invalid metrics never change mailbox availability; 401 retires the current
session. No server, schema, send authority, or draft listing is added.

The integration is validated with synthetic injected responses; no real
accounts or mailbox requests were used.

## Explicit identity counts in internal feature builds

The separate drawer sheet uses GET /api/workspace/mail-identities (workspace
session, Owner-scoped database lists) only after explicit entry. This API
also returns routing, provider and address configuration. Decode only domain
IDs/names and address IDs/domain references/emails. The 512 KiB catalog limit
and ASCII DNS/mailbox validation fail closed. Historical identities can have
counts even when sending is disabled.

The only additional metrics request is GET /api/workspace/mailbox/metrics
with a single identity query value domain:<id> or address:<id> from that
catalog. The mailbox session route checks ownership. Require the matching
metricsScope.identityFilter object, including kind and id. Show Inbox,
unread Inbox, Archive, Sent, Drafts, Starred and Trash totals as independent
server facts. Starred overlaps other folders. Totals have no relation to the
currently displayed search page. Never use them for the Owner-wide badge.
Errors clear the scoped result. A 401 retires the session. No retry or
prefetch, no persistent storage, and no new mutation or generic URL access.
