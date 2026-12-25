# Native mail workflow parity

Baseline: native main `f051971`; upstream Web/API
[`c655e89`](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076).
The [Gmail iOS guide](https://support.google.com/mail/answer/18522?co=GENIE.Platform%3DiOS)
places folders and labels in a leading menu; the
[Apple split view HIG](https://developer.apple.com/design/human-interface-guidelines/split-views)
favors adaptable content panes and an optional way to show hidden navigation.
We adopt a temporary on-demand drawer of the supported folders without
adding a permanent pane or changing the existing contextual reader.
A separate Workspaces group offers shortcuts to the existing Drafts and Settings tabs,
not extra folder routes. Drafts does not yet offer a server-backed draft list. Filters (Unread/Starred/Needs attention) are not pseudo-folders.

## Inbox automatic read

In the internal feature profile, the Settings session write gate is still
off initially. After enabling mailbox changes, automatic read defaults to
on, and can be turned off for that connection. The app waits two seconds
after the exact active Inbox reader body becomes available. Opening the
drawer or closing the reader, leaving the active workspace or scene, or changing the
selection/session before dispatch cancels the dwell; no Sent or Archive
auto-writes are enabled. The existing single-row mutation and receipt check
authorizes the delta; the active reader is not reloaded. An unread-filter row
is hidden after its confirmed read while the open reader remains available.
Manual mutation controls are disabled during an in-flight write and are
enabled again on completion; explicit unread can then be selected after a confirmed read. If the read
receipt is uncertain, the current row requires a successful mailbox refresh
before any new explicit mutation; the UI warns that the prior request may
still finish. This does not guarantee server ordering. The app never retries an unconfirmed automatic read during the same connection,
including a reopen of that row. This is not server-wide ordering across
different clients or devices.

## Further acceptance gates

1. Delayed automatic read, initially only a positively verified inbound Inbox
   detail with the existing server mutation opt-in, active scene and stable
   message/session/query/filter scope. Two seconds after successfully displayed
   body is a product choice (not a documented Gmail timeout). Cancel before
   dispatch when leaving the reader, changing origin, tab or mailbox, expiry,
   logout, selection loss, background or failed read. Provide an off preference.
2. Use only the current explicit selected-row mutation API (one owned inbound
   ID; no expanded thread/identity scope). Existing API has no expected
   read-revision field. Do not silently retry ambiguous responses, claim
   confirmation, or overwrite a manual unread action. Serialize local writes
   per scope and keep the active reader/anchor while a confirmed summary updates.
   A pending or uncertain read requires deliberate status feedback; cross-device
   read/write ordering is not guaranteed by the current contract.
3. Prioritize ordinary read/search/triage UX, per-folder unread counts from
   authoritative scoped metrics (not local page counts), explicit single-row
   unarchive from Archive (implemented with the pinned scoped contract); starred navigation remains a follow-up.
4. The [internal browser](WEB_PARITY_PHASES.md) adds active draft list and text. Separate work includes existing-draft restoration, definitive owned Sent body
   (existing fallback must stay closed), safe local attachment download,
   attachment draft optimistic revisions, explicit delete/trash/bulk selection,
   label/identity filtering and management. Each must follow real route and
   response semantics and independent privacy/security review. Do not add live
   endpoints from documentation alone.
5. Keep compose/reply limited to existing explicit reviewed send authorization.
   Never test with live mail; use synthetic fixture or isolated fake delivery.
   No new outbound, external provider, production or public distribution scope.


## Authoritative navigation badge contract (separate future batch)

The pinned upstream [API](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/API.md#mailbox-counts-and-read-state)
documents an authenticated read-only GET /api/workspace/mailbox/metrics
with metrics and metricsScope.identityFilter; the route explicitly verifies
Owner session and any identity filter. With no identity selected, only a
response with explicit null identity scope is admissible. Inbox unreadCount
counts non-archived, non-deleted received mail irrespective of current search
or pagination. Drafts count belongs to the server-backed draft list, which
the native app does not yet have. Do not display locally counted rows as totals;
an unsupported, invalid or stale response must omit a badge rather than show zero.
Reconcile a future count only on the exact current connection and GET scope;
refresh on deliberate mailbox changes rather than infer server totals from one
page. No new endpoint or count appears in this shortcut batch.

### Explicit Archive restoration

The existing Web `POST /api/workspace/mailbox/mutate` endpoint accepts a
single selected inbound Archive row: `action: unarchive`, `ids: [one]`,
`scope: {section: archive, identityFilter: null, threadScope: selected}`.
Pinned Web `c655e89` documents and enforces Owner/section scope, with a stale
or absent selected row rejected. The native selection must originate from
this client and Archive list, carry its known read and star state, and match
current query, filter and page epoch. The confirmed result must contain the
exact ID, inbound/inbox underlying source, explicitly present null archivedAt,
unchanged flags, and one Archive-to-Inbox movement. No optimistic move or
automatic retry occurs. An unconfirmed result clears the unread count and
requires a fresh authoritative list before another explicit attempt.
The current session must first grant the already-existing mailbox edit opt-in;
Archive exposes only Move to Inbox and never automatic read, star, reply,
trash, bulk operations or new send permissions. Testing uses synthetic
mail only; hosted mailbox acceptance is separate.

### Native field search

The existing mailbox `q` parameter remains the only search state sent to the
server. The native Search field menu offers All fields (raw Web query), From,
To and Subject. A field value is encoded as one `field:"literal"` token with
backslash and double-quote escaping; Web c655e89's `search-query.ts` handles
quotes/escapes and field operators. The completed query, including delimiters,
must fit the outer 200 UTF-16 code-unit limit. It uses the existing same-origin
list path and literal plus encoding. Changing the selector or typing does
not execute a request; the applied query is visible independently, and folder,
filter and cursor continue to use the active server query. Clear resets the
menu and the active query. A server rejection is shown; it never falls back
to an unfiltered or broader request. This is not a client-side search index.
Advanced Web syntax remains available in All fields, subject to native folder
and existing server support; attachment bytes, BCC, and unavailable folders
are not advertised as searchable native features.

### Recipient metadata in the accepted inbound reader

The pinned owned inbound detail route already returns `toAddresses` and
`ccAddresses` as canonical address arrays, alongside the separate
`envelopeRecipient` (`record.to`). Web c655e89 returns stored MIME To addresses
when present and falls back to parsing its envelope recipient when the stored
To list is empty; the native reader does not claim that its To list is a raw
MIME header. The reader labels To and Cc separately from Delivered to. A
missing legacy or malformed To list displays the existing summary as
“Recipient summary,” not as an asserted original To list.

Recipient metadata is display-only and accepted with the same owned detail
and current request token as the body. Each list accepts at most 32 addresses,
with bounded display names and safe intact address strings. Untrusted control,
format/bidi and line/paragraph separator characters cannot be shown as an
address; unsafe or oversized entries are omitted. Malformed optional fields
never prevent valid plain text from displaying. The UI surfaces omissions,
clears all metadata when leaving the accepted body/session, and never displays
BCC, raw headers, unsubscribe links, or Reply-To as a sender/recipient authority.
No new route, permissions, attachment fetch, sending, or persisted metadata is
introduced.
