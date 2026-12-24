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

This batch adds an offline typed parser and synthetic tests only. A valid
HTTP 200, ok=true envelope with an explicit null identity scope and safe
nonnegative integers inboxCount, unreadCount, draftsCount is required.
Unread may not exceed Inbox. Ancillary metrics are ignored. Empty, malformed,
oversized and non-success responses do not represent zero.

## Future integration requirements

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
- Add independent synthetic transport, stale-response and real fixture
  lifecycle tests before wiring counts to UI. Keep production and account
  acceptance separate.

There is no network/API allowlist modification, runtime fetch, UI badge,
session-state change, or real mailbox access in this parser batch.
