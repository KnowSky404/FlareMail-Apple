# Web parity v1 · native feature profile

Apple base f218ebf23427f659757ed630e0133fb40544650fbd79218dbee40e57ae707da9.
[Web source](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076)
and [prior acceptance](MAIL_WORKFLOW_ACCEPTANCE.md) are source baselines.
X marks a supported step and 0 a missing step. Rows describe the base unless
marked candidate. No row implies physical acceptance or full workflow parity.
Web paths below are relative to src/routes/api/workspace. Check docs/API.md,
src/hooks.server.ts, server/workspace-api and each handler before expansion.

| Order / requirement | Native X | Gap 0 and contract or design dependency |
|---|---|---|
| P0 session | Reviewed HTTPS origin, local password, ephemeral Owner session, expiry and logout | Access browser handoff, capability negotiation and revocation across devices. Preserve session checks and CSRF origin on writes. Never copy cookies or use MCP credentials |
| P0 authority | Offline Release, separate self-hosted reads, internal session edit gate and separately authorized outbound profile | Never infer write or send authority from a read. No hidden retries after uncertain writes |
| P1 navigation | Mail drawer, Inbox/Archive/Sent, cursor, one Owner-wide unread metric, scoped filters, appearance, P1-S cross-folder Starred and Label summaries with P2-R inbound and active draft text, P1-I per-domain and per-address folder counts, P1-B scoped summaries, P1-C identity Inbox categories and P2-I verified identity text | typed Sent text outside the main list. Reset cursors on scope changes |
| P1 search | Current folder q, From/To/Subject, unread/star/attention subsets, P1-Q combined Cc, label, attachment and UTC dates, P1-S2 selected label and Starred search with filters, P1-L message labels and reader navigation, P1-SF Sent delivery status and P1-IC Owner-wide Inbox categories | global hits and source preservation |
| P1 drafts | Internal explicit plain text save, narrow conflict handling. Active list and selected text, P1-D2 structured search and Starred drafts, P1-D3 explicit recipient review, P0-DT confirmed text update on compatible servers | No full replacement, rich content, delete, restoration, attachments or send from list |
| P1 Sent | Summary, attention filter and explicit active Sent recipients and status (P1-Sent), P0-ST explicit plain text and P4-S metadata and P4-V verified text attachments on typed unsearched pages | Legacy generic body lookup can resolve a draft. Keep it disabled. Search, identity and collection Sent text remain separate |
| P2 inbound | Selected detail, literal text, bounded To/Cc and envelope, attachment metadata, Inbox dwell, explicit read and star in Inbox and Archive (P2-F), single inbound label membership (P2-L), archive/restore | P2-T adds an explicit Trash summary browser. P2-Q adds read-only blocked addresses and quarantine pages. P2-H adds selected technical fields and reported authentication results. Remaining gaps include complete headers, raw, unsubscribe-frame, mailbox/mutate remaining single actions, trash/restore, rule changes, quarantine release and reader, notices and bulk labels. Confirm target and verify receipt |
| P3 writing | P3-M plain-text new compose with explicit To/Cc/Bcc and single-recipient reply under outbound gate | drafts/:id revisions, autosave/conflict recovery, Reply All, forward, signatures, attachment upload/removal. Preserve envelope, From authorization, private Bcc, exact review and idempotency without replay |
| P4 content | P4-H native formatted text and declared attachment metadata, no external loads | Full visual fidelity, intentional image policy, explicit owned attachment export with integrity, size and retention limits |
| P5 operations | Selected-row state, send acceptance, P5-A issue list and count, P5-B single acknowledgement and reopening, P5-D Owner-wide delivery statistics and P5-E typed Sent timeline | bulk acknowledgement, reconciliation, retry, full threads and bulk selection, permanent trash removal. Require server scope, explicit confirmation and ambiguity recovery |
| P6 management | Local appearance and connection settings, P6-L confirmed label creation, P6-R saved routing status and local filters, P6-S saved sender details | profile, mail-identities address/domain management, check/refresh/sync/delete-preview, routing/catch-all, label rename and deletion, cloudflare-usage, permissions. Preserve historical mail |
| P6 optional | No native provider credentials. P6-M Owner grant and activity summaries, P6-A Owner AI settings overview | AI settings and provider changes, message AI/translate with explicit disclosure, Telegram binding/settings/test/deliveries, integrations/mcp management. Native push is separate |
| Server only / N/A | No client execution | Worker ingestion, webhook verification, provider secrets, DNS execution, queues, D1/R2, migrations, readiness, MCP service and deployment stay server-side. Other providers outside scope |

## P1-D v1 · C2 / R2

One native writer owns Core, Drafts tab, localization, fixtures, tests and docs.
Sequential implementation with independent exact review before merge.
Internal feature only. Explicit reads use the existing authenticated transport.
Web mailbox-query, db/mailbox.listDraftPage, workspace/shared.mapDraftRow and
domain/mail/compose.createDraftMessage define workspace drafts ordered by
updated time. The list body is empty. drafts/[id] with active=1 checks Owner
and active state and resolves an owned canonical body when needed.

- D1. Opening Drafts makes no request. Explicit load asks for folder=drafts,
  limit=20. Support empty, refresh and opaque cursor paging. Reject wrong
  scope, duplicate rows, cursor cycles and malformed responses.
- D2. Only a displayed row requests drafts/:id?active=1. Verify ID, type,
  timestamp and subject. Display literal text. Ignore HTML and URLs. See P1-D3 for recipient review.
  Never attach editor authority or treat attachment revisions as write grants.
- D3. Reject stale, deleted, changed or oversized responses. No fallback to
  generic body. Clear volatile reads on dismissal or retirement. Retire on 401.
- D4. Verify explicit list → detail → back and existing write opt-in isolation
  using synthetic data. Separate local, simulator, Worker and device evidence.

### Route inventory and evidence limits

The API prefix is /api/workspace. The session handler and hooks enforce
Owner scope. The browser's Access principal is not a native login credential.
The draft browser only performs GET requests in the verified password session.
It does not use the broader messages/:id/body endpoint or accept a URL from
a row. The two new reads do not grant save, resend or attachment authority.
Bounds are 512 KiB per response after transport, 256 KiB of plain text,
4 KiB per subject and 20 rows per page. Fail closed on incompatible versions.

| Group | Web route family | Remaining native work |
|---|---|---|
| Mail | mailbox, metrics, categories, mutate, messages, messages/:id, detail, flags | Per-identity counts, category controls, full detail and message state operations |
| Writing | drafts, drafts/:id, drafts/:id/attachments/:attachmentId, /api/send | Versioned editor re-entry, rich mail, recipient sets, files, authoritative send reconciliation |
| Reading | messages/:id/body, html, raw, attachments/:attachmentId, unsubscribe-frame | Broader typed Sent coverage, raw export, restricted rendering, file and unsubscribe consent |
| Organisation | labels, labels/:id, labels/:id/messages, blocked-senders, quarantine and trash collections/items | Filter, assign, manage, release, restore and confirm destructive operations separately |
| Delivery | attention, attention/summary, messages/:id/delivery and retry | Timeline, bounce and complaint visibility, safe explicit retry |
| Owner | session, profile, mail-identities including address delete-preview, domains, check, refresh and sync | Account controls, routing and sender lifecycle with preview before deletion |
| Services | ai/settings, providers, message ai/translate, cloudflare-usage, integrations/mcp, notifications/telegram | Opt-in settings, processing, pairing/confirmation, test, unbind, delivery history/retry |

Local evidence for D1–D4 uses an injected synthetic transport. Internal Debug
Core tests exercise pagination, expiry, late completion, oversize and scope
rejections. A disposable iPhone Air simulator on iOS 27.2 ran the read-only
browser and existing 401 editor recovery tests. Worker/D1, Access, physical
hardware and production acceptance are pending. No change to release authority.

## P2-T v1 · C2 / R2 · read-only Trash

A single writer owns Core, drawer, localization, synthetic tests and docs.
Keep Trash independent of Mail selection, draft state and mutation authority.
At the pinned Web revision, routes/api/workspace/trash GET requires a
D1 mailbox session. server/workspace/trash.listWorkspaceTrash merges
Owner-scoped deleted workspace, inbound and draft rows. list-cursor binds
the continuation to Owner and trash scope. Never reuse it across sessions.

- T1. Internal feature only. Opening the drawer makes no Trash request.
  Tap Trash to open a separate read-only list. Show subject, deletion date
  and original folder. Preserve the existing Mail scope on dismissal.
- T2. GET only with a fixed limit and optional server cursor. Preserve row
  kind in identity, validate nested ID, folder, source and deletion time.
  Reject duplicate rows, inconsistent paging and cycles. Refresh replaces.
- T3. Ignore unsolicited bodies, recipients, links, attachments and metrics.
  No detail request, restore, empty, delete or hidden retry. Retire on 401,
  clear on dismissal and ignore delayed results. Verify with synthetic data.
- T4. Block entry during draft or reply presentation. With edits enabled in
  split view, opening the drawer and browsing Trash must dispatch zero
  mailbox mutations even after the read delay. Start a fresh two-second
  dwell only after dismissal. A subsequent manual unread must still win.

## P1-S v1 · C2 / R2 · cross-folder Starred and Labels

One native writer, independent source and privacy review. Internal feature
profile only. At Web c655e89, GET /api/workspace/labels requires the Owner's
D1 mailbox session. db/labels.listMailLabels returns id and name. The mailbox
handler checks selected label ownership and loadCrossFolderMailboxPage merges
active Inbox, Archive, Sent and draft rows. db/labels.attachMailLabels adds
userLabels. A deleted label, mismatched response or stale page must never
silently change scope.

- S1. Opening the drawer loads neither collection. All starred requests only
  folder=starred. Labels loads only the Owner catalog. A visible label selects
  folder=label with its exact ID. Never query by display name or infer labels.
- S2. Verify the page and each row, including starred membership or the chosen
  user label. Derive Archive from an Inbox row with archivedAt. Retain
  the typed row key, original folder, subject, time and P2-R binding fields.
  Never use a body supplied by the list or grant write access.
- S3. Refresh and page in the same collection. Reject duplicate keys and cursor
  cycles. Back, dismissal and 401 retire pending reads. Preserve Mail state.
- S4. Verify drawer, both collections and return using only synthetic fixtures.
  See P2-R for explicit text retrieval. See P1-S2 for scoped search.
  Label management and bulk edits remain separate.
- S5. Reuse the read-only sheet gate through dismissal. Reject pending
  draft/reply competition, release on retirement even before mounting, and
  verify zero automatic read attempts during an obscured split reader.

## P1-I v1 · C2 / R2 · mailbox counts by identity

Web c655e89, docs/API.md mailbox counts, mail-identities GET, mailbox/metrics
GET, parseIdentityFilter, mailboxIdentityFilterExists and getMailboxMetrics.
One native writer. Independent scope, privacy and lifecycle review required.

- I1. Internal feature profile only. Opening the drawer issues no request.
  Mail by identity explicitly requests the current Owner's domains and
  addresses. Keep only typed IDs and validated names in memory. Do not read
  configuration into the model or derive sender eligibility from this list.
- I2. Only a catalog selection issues a scoped metrics GET. Require the
  server's exact kind and ID, safe integer totals and unread <= Inbox.
  Reject absent, null or changed scope. Do not infer zeros or fall back.
- I3. Refresh just the visible scope. Clear old totals before requesting.
  Back, dismissal, session retirement and newer requests invalidate late
  results. Keep the Owner badge, Mail folder, search, cursor, automatic read
  and editor boundaries independent. Verify with synthetic fixtures.
- I4. No identity management, sender changes or identity-filtered message
  actions. P1-B extends browsing. Scoped writes remain separate.

## P1-B v1 · C2 / R2 · mail summaries by identity

Web c655e89. See GET /api/workspace/mailbox, workspace/mailbox-query.ts,
workspace/mailbox.ts, db/mailbox.ts and workspace/shared.ts. One writer.
Independent review of identity attribution and request lifetime required.

- B1. Use the current typed Owner catalog and validated scoped counts.
  Only explicit Inbox, unread Inbox, Archive, Sent or Drafts selection
  requests rows. Keep the active identity visible. Back returns to counts.
- B2. Require exact page echo for identity, folder, filter, category, empty
  query, delivery status and page size. Require a typed source, active
  folder, timestamp and authoritative recipientAddressId for received rows
  or senderAddressId for outgoing rows. Match a domain using the catalog's
  domain_id links. Web can match inbound mail by mail_domain_id alone but
  does not echo this on each row. Fail the page if the address link cannot
  be verified, including catch-all mail. Never infer from display headers.
- B3. Same-scope cursor only. Refresh starts over. Reject duplicate row
  keys, malformed and cyclic cursors. Cancel or discard late responses after
  Back, dismissal or scope change. Retire on 401. No Owner-wide fallback.
- B4. Retain key, subject, date, read flag and P2-I binding fields. No list body, send, edit or
  automatic read, and no change to global badge, reader, search or cursor.
  Test synthetic pages, malicious mismatches and a real drawer round trip.

## P1-C · Read-only categories inside Mail by identity

At Web c655e89, workspace/mailbox-query.ts permits a category only for
Inbox and binds it to the cursor. workspace/shared.ts returns inboxCategory
on both inbound and workspace rows. Use the six canonical categories from
domain/mail/categories.ts as organizational hints only.

- Keep the selected identity and unread filter. Never infer categories from
  mail text, grant trust, change server classification or request AI.
- Changing category starts a fresh page. Check exact category on the page
  and every filtered row. Bind refresh and continuation to the selection.
- Back to counts clears category. Never send category on other folders.
  Check pagination, stale results, mixed pages and the synthetic UI reset.

## P2-R · Plain text from Starred and Labels

Web c655e89. The Owner-scoped messages/[id]/detail handler accepts inbound
IDs only. Its response echoes the stored date, envelope recipient,
recipientAddressId and RFC Message-ID, not the database ID. Starred and
label pages map these same values in workspace/shared.ts. Membership and
folder are snapshots at list time. The detail endpoint checks ownership,
not continuing membership. Drafts/[id]?active=1 checks active ownership
and returns a typed message. Do not use the generic body route because it
can resolve a same-ID draft when a workspace message is absent.

- R1. Only an explicit action on a current, eligible row loads text. Require
  a safe inbound path ID, bounded nonempty RFC Message-ID and envelope,
  exact date and matching detail metadata. Keep the small binding fields in
  memory only. For a draft require exact active ID, type, subject and time.
- R2. Display the list subject and folder with verified literal text. No
  HTML, links, attachment requests, Bcc, editing, sending or read mutation.
  Unsupported sources stay summaries. Preserve label, rows and continuation.
- R3. Back, refresh, dismissal or session retirement invalidate in-flight
  detail. Reject stale taps, mismatched responses and oversized text.
  A 401 retires the session. No fallback or hidden retry.
- R4. Synthetic tests cover both routes, colliding Sent/draft IDs, stale
  selection, late responses, rejection, and returning to a split reader.

## P2-I v1 · Identity mail reader · C2 / R2

Web c655e89, same Owner session, inbound detail and active draft GETs as
P2-R. The list and both handlers use workspace/shared.ts address keys.
One writer, independent review required for scope and lifetime.

- I-R1. Only an explicit tap on the current scoped row can load literal text.
  Bind inbound Inbox, Unread and Archive to the exact recipientAddressId,
  envelope, RFC Message-ID and time. Require the exact senderAddressId for
  active drafts in addition to the P2-R snapshot. A different address in
  the same domain is still a mismatch. Never infer ownership from headers.
- I-R2. Keep the selected identity and folder visible. Back restores category,
  cursor and loaded pages. Reject stale taps, mismatches and late replies
  across Back, refresh, identity changes, dismissal and retirement. A 401
  clears the session. No hidden fetch, mutation, global badge or sender change.
- I-R3. Category, unread and folder reflect the list snapshot. Neither GET
  verifies continued membership. Unsupported rows stay summaries. Sent
  requires a server contract scoped to the active Owner and nondeleted
  workspace Sent row, with exact source, folder, ID, senderAddressId and
  version bound to the returned text. Missing rows must never fall through
  to drafts. No generic body request, editing, HTML, links or attachment I/O.
- Verify with synthetic transport and drawer navigation including pagination,
  retained identity, draft sender changes, stale selection and a Sent collision.

## P4-H v1 · Formatted inbound text · C3 / R2

One author for the internal profile. Independent review required for origin,
scope, parser and lifetime. At Web c655e89, workspace/messages/[id]/detail
returns hasHtml and attachment metadata. The separate html GET requires a
workspace session and an owned inbound ID. workspace/html.ts returns a
sanitized UTF-8 document. Even safe mode may include links and temporary
CID capabilities. No source document, attributes or URLs enter a browser.

- H1. Start in plain text. Allow one explicit request only from a ready,
  selected inbound Inbox or Archive row advertising HTML. Use the exact
  encoded ID and safe mode, same session and origin, never a supplied URL,
  redirect, generic read or unsafe mode. Expire on 401 even after dismissal.
- H2. Bound bytes, nesting, tags and text runs. Convert the known server
  wrapper and a narrow structural subset to native attributed text only.
  Discard CSS, attributes, image URLs and link destinations. No browser,
  script, web storage, navigation, image, CID or attachment retrieval.
  Unsupported documents leave plain text available. No background retry.
- H3. Return to plain text without refetching. Discard on Back, superseding
  detail, cancellation, scope change or logout. Preserve the existing dwell
  and edit gates. Display bounded declared MIME and inline metadata only
  when well formed. No assertion about the actual file or its integrity.
- H4. Synthetic transport and native tests cover explicit switching,
  invalid documents, resource and script attempts, late replies, expiry,
  metadata and existing reader behavior. Full visual fidelity, images,
  attachment export and Sent remain separate work.

## P4-A historical dependency · Verified inbound export at c655e89

Web c655e89 does verify owned attachment bytes server-side for new rows.
However, src/lib/server/db/attachments.ts listAttachmentsForMessage selects
both inbound and message relations by owner and bare message ID. The download
handler strips the inbound prefix before findOwnedAttachment, which can also
resolve either relation. The detail omits relation and digest. Legacy inbound
rows without a checksum may pass size verification and produce the same 200
headers as verified rows. No client can distinguish those outcomes by length,
MIME or Content-Disposition. The native reader therefore keeps metadata only.

Before export, require an upstream inbound-only detail and download binding
for the same Owner, typed message ID and attachment ID, plus an authenticated
expected digest and length for the exact bytes. Reject absent or unverified
digests. Keep explicit user selection, bounded streaming, no inline display
and a safe user-selected destination as native requirements.

## P1-Q v1 · Combined mailbox search · C2 / R1

One writer. Review query construction, scope and UI lifetime independently.
Web c655e89, docs/API.md, domain/mail/search-query.ts, server/search/fts.ts,
workspace/mailbox-query.ts, workspace/mailbox.ts and db/mailbox.ts.

- Q1. Offer a separate structured draft alongside existing raw and single
  field search. Combine quoted From, To, Cc, Subject and Label values with
  attachment presence and UTC day or date bounds. No Bcc or file contents.
  Leave parsing, indexing and ownership checks to the existing mailbox GET.
- Q2. Escape quotes and backslashes before checking the final 200 UTF-16
  units. UTC lower bounds include midnight and upper bounds exclude it.
  Reject empty advanced forms, invalid dates and reversed or empty ranges.
  Never submit raw syntax inside structured fields or clip the request.
- Q3. Only Search applies changes. Keep the current applied query visible,
  retain folder, filter and pagination bindings, and collapse the form on
  submit. Clear resets both drafts and removes the query explicitly. Clear
  on retirement. No widened fallback after a server error or new authority.
- Q4. Exercise injected literals, UTC boundaries, filter-only queries,
  encoded pagination, rejected requests and the real synthetic inbox UI.

### P1-Q upstream cursor dependency

At Web c655e89, server/workspace/mailbox.ts passes the original query and
filter to encodeMailboxCursor on paginated results (lines 442–450 and 517ff).
server/workspace/mailbox-query.ts:103–104 calls btoa on the JSON string
directly. A non-Latin-1 query can break the first response that needs
a next cursor, before any Load more action. An offline Node 26.15.1
comparison ran the pinned cursor function and cross-folder page projection
with synthetic rows, limit 20. For both label and Starred, 旅行 with 3 rows
returned a null cursor, 旅行 with 21 threw InvalidCharacterError and Travel
with 21 returned a cursor. No live Worker, database or mail was involved.
A compatible upstream fix needs versioned UTF-8 encoding and decoding.
Keep native Chinese queries intact. Never transliterate, strip the filter
or retry as a wider search. P1-S2 verifies collection query/filter echoes.

## P2-F v1 · Manual Archive flags · C2 / R2

One author. Independent review required for write authority, confirmation,
receipts and uncertainty. Web c655e89, routes/api/workspace/mailbox/mutate,
server/workspace/mailbox.ts and workspace/shared.ts. Draft writes need
expectedUpdatedAt, bodyRevision and attachmentRevision. Sending requires
a frozen envelope and durable idempotency. Neither contract changes here.

- F1. Internal feature only. Require session mailbox edits, a fresh Archive
  page and explicit user choice of one inbound message with a valid archive
  timestamp and both flags. Offer only the opposite read or star value.
  Archive never participates in Inbox auto-read. Preserve Move to Inbox.
- F2. Reuse the exact-origin selected mutation. POST one ID, section archive,
  threadScope selected and explicit null identityFilter. No thread expansion,
  send, delete or other silent mutation. One in flight, no automatic replay.
- F3. Require exact scope, global metrics scope, one matching inbound summary,
  same archivedAt and untouched sibling flag, requested new flag and no
  movement. The server builds flags from pre-write rows and the requested
  action. Confirm only after an authoritative same-query Archive refresh
  also shows that exact state. A missing row, even if filtered off the
  first page, cannot confirm the change. Never infer a badge from that page.
- F4. Block further edits on an uncertain snapshot until a fresh read.
  Handle expired sessions and discard stale completions. Exercise hostile
  and delayed receipts, scope switches, cancellation and native interaction
  against synthetic in-memory fixtures only.

## P2-L v1 · Single inbound label membership · C2 / R2

Web c655e89, routes/api/workspace/labels/[id]/messages/+server.ts and
server/db/labels.ts. The selected route checks the Owner and returns
data.labels for the target. It echoes no message ID and exposes no version
precondition. Never claim a historical compare-and-swap guarantee.

- L1. Internal feature profile with session edits only. Bind one current
  inbound Inbox or Archive row, its userLabels (including explicit empty),
  origin, query, filter, edit scope and page token. Never infer membership
  from display names or system labels. Collection rows stay read-only.
- L2. Explicitly open the Owner catalog. Validate IDs and unique visible
  names. Reject missing, renamed or conflicting membership. Show server,
  sender, subject, label and direction before a separate confirmation.
  Dismissal has no write. Suspend Inbox dwell while presenting the sheet.
- L3. Submit one same-origin PUT (attach) or DELETE (detach this link only)
  to /api/workspace/labels/{id}/messages with kind inbound and the bare
  email ID. Never delete a label or message. No bulk edits or app replay.
- L4. Require the exact updated label set, then verify it on the same row
  after a fresh same-scope mailbox read. Fail closed on missing or moved
  rows, filtered-out results, concurrent changes, cancellation or stale
  scopes. Block retries on uncertain snapshots. Retire on late 401.
- L5. Exercise catalog, cancellation, attachment and removal with synthetic
  sessions. Independently review the write boundary and uncertainty logic.

Trash restore remains separate. The session POST /api/workspace/trash/:id
does not expose expectedInboundDeletion and restores by ID. An old deletion
snapshot cannot be treated as a conditional authorization for a newer one.

## P1-S2 v1 · Search and filter a single collection · C2 / R1

Web c655e89, workspace/mailbox-query.ts and loadCrossFolderMailboxPage
in workspace/mailbox.ts. GET /api/workspace/mailbox supports folder=starred
or folder=label plus the exact label ID, q, filter, limit and cursor.
This is a cross-folder search. The route has no Inbox-only switch for a
selected label. Never silently replace its stable ID with a name search.

- S1. Explicit submission only. Keep the draft query separate from applied
  criteria. Use the Web 200 UTF-16 unit bound. Preserve plus signs and
  non-Latin text even when the upstream cursor codec fails.
- S2. Offer all and unread in Starred, plus starred in a selected label.
  Require exact query, filter, folder and label echoes on every page,
  null identity and delivery scopes, and row-level membership and flags.
- S3. Restart paging on apply or clear. Keep the applied scope on refresh
  and continuation. Ignore superseded controls and late results. Preserve
  entering/leaving plain text. Back resets the label query. Dismissing the
  browser leaves the underlying mailbox, badge and edit permissions alone.
- S4. Synthetic GET fixtures only. No wider retry on malformed or failed
  responses. Test reader return, clearing, paging and delayed completions.

## P3-M v1 · Explicit new-message recipients · C3 / R3

Pinned Web c655e89. routes/api/send/+server.ts validates a compose input.
domain/mail/validation.ts requires To, limits the total to 50 and each text
field to 4096 UTF-16 units, and deduplicates across To, Cc and Bcc. Native
rejects duplicates instead of silently changing visibility. Use a bounded
subset of bare ASCII addresses with explicit separators, no display names.
workspace/outbound.ts sends separate provider groups. Its existing-key path
can return a prior submission. workspace/shared.ts maps the first toEmail
and full toAddresses, ccAddresses and bccAddresses plus delivery fields.

- M1. Internal outbound profile and session edits only. New messages only.
  No address suggestions or hidden copies. Show normalized groups separately,
  including Bcc only in the user's own composition and confirmation. Preserve
  managed From, no signatures or attachments, and the current body bound.
- M2. Review freezes the exact payload and random key. Editing abandons
  the review. Explicit confirmation alone can submit, after revalidating
  sender authority and reserving the durable marker. Never replay a failure.
- M3. Require matching workspace Sent identity, provider acceptance,
  idempotency suffix, every ordered address in the correct group, subject,
  plain text and threading before clearing the marker. Missing, extra,
  altered or reordered addresses are uncertain, even for a single recipient.
  Server acceptance does not prove delivery.
- M4. Reply retains its single verified target. Web domain/mail/compose.ts
  builds Reply All from Reply-To or From and original To/Cc after excluding
  self. The native sender picker returns only eligible senders. It cannot
  establish the complete self/alias set, and the existing reply snapshot
  does not bind the complete original To/Cc. Require those proofs before
  adding a separate Reply All review. Never derive it from Bcc.
- M5. Test invalid input, sender loss, full receipts and uncertainty with
  isolated in-memory transports and disposable ledgers. Exercise the editor
  with a separate simulator-only fixture with no network or send handler.
  Independent source and privacy review required before integration.

## P1-Sent · Active Sent recipients and recorded status · C2 / R2

Pinned Web c655e89. GET /api/workspace/messages/:id requires a mailbox
session. workspace/reader.ts:17–43 selects owner, active inbox/sent rows,
projects an empty body, and joins owner-scoped delivery status. Require
source workspace and folder sent in both the current page and returned
metadata. No additional capability in the ordinary self-hosted profile.

- S1. Only a user-selected row on the current Sent page can request headers.
  Require exact ID, time, subject, From and first To. Reject malformed or
  duplicate recipient groups, wrong projections and unexpected bodies.
- S2. Show literal addresses, with Bcc initially concealed on every opening.
  Show recorded status separately from submission acceptance. Never display
  free-form provider errors, receipt previews, keys or event payloads.
- S3. Preserve the underlying folder, page and search. Drop cancelled or late
  responses and retire on 401. No body, retry, reply, flag or automatic read.
- S4. Test live page binding, collisions, hostile payloads and retirement with
  synthetic sessions. Check Bcc reveal, dismissal and reopening in the app.

The body endpoint still falls back to an owner draft on a miss and lacks
an active Sent predicate. An earlier metadata read cannot make a later body
lookup atomic. Require a typed active Sent body response before enabling it.
Likewise, workspace/draft.ts:39–50 and db/drafts.ts:35–46 check the owner
and timestamp but do not require deleted_at IS NULL on update. Require
active-only write protection and preservation of attachment/body revisions,
threading, sender and every recipient before editing an existing draft.

## P1-D2 · Search and filter active server drafts · C2 / R2

Pinned Web c655e89. workspace/mailbox-query.ts:190–206 parses the 200-unit
query and filter. workspace/mailbox.ts:410–413 and 437–461 return a draft
page with scope echoes. db/mailbox.ts:225–304 uses Owner, deletion state,
star, FTS fields, labels, attachment presence and draft update date.

- D1. Explicit Search submits a structured form and optional Starred filter.
  Use the shared literal encoder and UTC date limits. No raw operators here.
  In particular, is:trash can switch the server to deleted drafts. A phrase
  containing it must stay inside its quoted field.
- D2. Verify exact query bytes, filter, owner-wide scope, page bounds, cursor
  and active draft shape. Starred requests require a true star on each row
  and selected active detail. Never widen on error or transform non-Latin
  text to work around the upstream cursor limit.
- D3. Refresh, more and back retain the submitted criteria. Cancel changes
  nothing. Explicit clear starts unfiltered from page one. Dismissal retires
  outstanding work. A late 401 still retires the session.
- D4. Use synthetic tests for scope mismatch, cursor chaining, stale pages
  and interaction. No changes to editing, saving, sending or account scope.

## P5-A · Read delivery issues · C2 / R2

Pinned Web c655e89. GET /api/workspace/attention requires a mailbox session.
server/db/delivery-attention.ts:63–100 joins the same Owner's non-deleted
Sent rows, pages incidents by eligible time and numeric ID, and returns a
separate Owner-wide pending summary in the same batch. The count is neither
a message count nor a count of the visible type. list-cursor.ts binds the
opaque cursor to the Owner, view and kind. Reopened incidents may retain
their previous acknowledgement timestamp.

- A1. Only an explicit drawer selection opens the read-only list. Use the
  existing sheet lifecycle that suspends automatic read and blocks competing
  editors. No notification permission, background polling, summary POST,
  acknowledgement, retry, send, or link to a generic message endpoint.
- A2. Pending and History are distinct from the Sent mailbox filter.
  Support the six issue kinds, reset paging on changes, preserve scope on
  refresh and keep Owner-wide pending totals separate from displayed rows.
- A3. Reject wrong states or kinds, malformed or duplicate rows, invalid
  summary snapshots and cursor loops. Show no provider payload, raw message
  IDs, URLs or untrusted HTML. Never retry a rejected scope more broadly.
- A4. Drop dismissed requests, including late pages. Retire even after a
  cancelled 401. Use synthetic sessions and test the drawer flow and return.

## P5-B · One delivery issue · C2 / R3

One native writer, sequential implementation and independent review. Web
c655e89 workspace/attention/+server.ts:26–45 and db/delivery-attention.ts:
118–134 require a mailbox session and an active incident joined to the
Owner's non-deleted Sent message. hooks.server.ts checks the request Origin.
Migration 0033 changes the version on reopening or a visibility change.
The receipt contains only changed and summary, without the incident ID.

- B1. Only in the internal profile with session changes enabled. Bind a
  second confirmation to one displayed open or acknowledged row, current
  list stamp and edit scope. Never send a message, retry, reconcile, or
  acknowledge in bulk. No write on viewing, cancelling or stale confirmation.
- B2. One same-origin JSON POST with action and incident id/version. Serialize
  with other mailbox edits. Acknowledgement accepts a count of zero when
  already acknowledged. Reopening requires one. Never infer the new state
  from the summary count. Reject malformed, stale or ambiguous receipts.
- B3. Disclose the follow-up GET. Only check the first destination page in
  the selected type scope. Verify identity and version before reporting the
  observed state. A missing row does not prove success. Other mailbox lists
  retain their own snapshots until refreshed. No automatic resubmission.
- B4. Block reuse of an uncertain action in this session. Retire on 401 even
  if cancelled, clear dismissed results, and discard stale responses. Exercise
  synthetic conflicts, wrong receipts, repeated taps, revocation and UI flow.

## P2-Q · Blocked senders and quarantine · C2 / R2

One native writer, sequential local tests and independent review. Web c655e89
docs/API.md, migration 0029, workspace/{blocked-senders,quarantine}/+server.ts
and server/db/blocked-senders.ts:16–20,82–108 require a mailbox session.
The first list selects the current Owner's exact rules. The second joins both
Owner keys and excludes deleted and non-quarantined messages. The two sets
can differ. Neither list establishes a sender's identity.

- Q1. Settings opens either list explicitly in the internal profile. Only GET
  the selected resource. No prefetch, permissions, rule writes, release,
  bodies, links, notifications, automatic reads or changes to Inbox state.
- Q2. Limit rules to 2,000 and responses to 512 KiB. Reject malformed rules,
  duplicate IDs, invalid timestamps and cursors. Show bounded literal headers
  as unverified. Keep quarantine time distinct from the message timestamp.
- Q3. Use the server's opaque forward and backward cursors for 20-row pages.
  Replace one page at a time. Retain the current page on navigation failure.
  A fresh explicit refresh starts from the latest page. No broader fallback.
- Q4. Empty, unavailable and loading states stay distinct. Drop stale results,
  release local data on dismissal or logout, and retire after a cancelled 401.
  Verify both views, pagination and the return to Mail with synthetic fixtures.

### Related P5 dependency

At c655e89 GET messages/:id/delivery uses workspace/delivery.ts:99–110,
db/messages.ts:344–352 and db/deliveries.ts:100 onward. The first query checks
Owner and the caller checks Sent, but neither excludes deleted rows before
returning event previews. Require active Sent membership at the event read,
an exact message binding and bounded safe event metadata before displaying
a timeline. Test a concurrent move to Trash, wrong Owner and sensitive provider
payloads upstream. No delivery retry is involved in P2-Q.

## P2-H · Inbound technical details · C2 / R2

One writer, sequential local validation, independent source review. Web c655e89
messages/[id]/detail/+server.ts:12–27,53–75 returns typed fields for the
owned inbound detail. MessageMetadata.svelte:93–114 presents authentication
results. server/inbound/parser.ts:121–135 reads upstream header strings.
Anyone may forge a header. These values provide no independent verification.

- H1. In the internal Inbox and Archive reader, reveal selected technical
  fields only on explicit expansion of the current accepted inbound detail.
  No extra requests, storage, new permission or change to automatic read.
- H2. Bound message and parent identifiers, display-only Reply-To addresses,
  date and original size. No raw headers, Bcc, provider data, links, body
  fetches or interaction with recipient selection, threading or sending.
- H3. Show allowlisted reported results in original order with a warning.
  Preserve conflicting results. Reject a malformed or overlong result set
  as a unit. Never show a trust badge, infer safety or change routing.
- H4. Keep legacy body and recipients available when optional fields fail.
  Clear details on a new load, different row, failed read or retirement.
  Verify disclosure, collapse, reopen and the existing formatted reader.

## P1-SF · Sent delivery status filters · C2 / R2

One writer, serial local verification and separate review. Web c655e89
workspace/mailbox-query.ts:21–24,232–259 accepts status only for Sent.
db/mailbox.ts:85–108,142–145,172–223 binds the Owner and current delivery
fact before paging. workspace/mailbox.ts:414–461 echoes deliveryStatus and
the original query. The cursor also binds the status. This is distinct
from the open-incident filter and from grouped raw delivery metrics.

- SF1. The internal main Sent picker offers the ten non-draft status values.
  All messages and Needs attention retain their existing semantics. Changing
  folders clears an incompatible filter. No new write, retry or body request.
- SF2. Use the exact status parameter with the applied query and same-scope
  cursor. Require the server's Sent, all-filter, global identity, category,
  query and status echoes. Reject mismatched rows, malformed pagination and
  invalid status parameters. Do not broaden an unsupported request.
- SF3. Keep explicit selection and the existing recipient protections.
  If the opened message has changed status, require a refresh. Submission
  alone does not establish delivery. The query remains the user's Web search
  expression. The documented non-Latin cursor limitation also applies here.
- SF4. Exercise a synthetic status picker, reset, search, pagination, changed
  status, 401, older server responses and the existing Sent metadata flow.

## P1-IC · Owner-wide Inbox categories · C2 / R2

One native writer. Serial local checks and separate review. Pinned Web
c655e89 GET /api/workspace/mailbox, domain/mail/categories.ts,
server/workspace/mailbox-query.ts:103–153,182–192 and
server/workspace/mailbox.ts:368–462,559–668. The same category predicate
applies to both inbound and workspace rows before paging. Classification
belongs to the server and gives no assurance about the sender.

- IC1. In the internal main Inbox combine any of the six server categories
  with All messages, Unread or Starred and the current search. All categories
  restores the ordinary query. Preserve the existing compatible subset on
  leaving Inbox, clearing only the category. Leave identity browsing isolated.
- IC2. Require exact scope, status absence, category, filter and query echoes,
  matching rows and valid pagination. Reject unsupported or stale pages.
  Never reissue a broader query or classify a subject locally. The existing
  non-Latin cursor limitation applies. Normal Inbox and Sent lists exclude
  deleted rows. Explicit Web search expressions such as is:trash may include
  owned deleted summaries. Sent recipient metadata still requires active Sent.
- IC3. Bind category to search, page, reader and action scope. Reject stale
  cursors and automatic read requests. Keep the global unread count separate.
  Existing selected Inbox triage carries the validated category into
  mailbox/mutate and checks the selected scope and global metrics scope.
  Web db/messages.ts:92–113 narrows the SQL predicate. A matching summary
  cannot guarantee a concurrent write, since the Web flag receipt derives
  from the selected rows. No new write capability or category assignment.
- IC4. Exercise combinations, invalid requests, missing echoes, 401, stale
  detail and pagination, and synthetic on-screen category selection and reset.

## P5-D · Delivery statistics in Settings · C2 / R1

Single writer with serial local verification and separate source review.
Web c655e89 ProfilePane.svelte:287–299, routes/api/workspace/mailbox/metrics
and server/db/mailbox.ts:306–397. The existing unfiltered metrics GET
reports counts for active Sent messages across all identities. Status
groups differ from the exact Sent picker and pending delivery issues.

- D1. Reuse the authenticated navigation snapshot. Opening statistics must
  make no request. Explicit refresh uses the same query-free GET, without
  changing search, folder, identity, editor permission or message selection.
- D2. Show queued with submitting, delayed, failed with suppressed, bounced,
  complaints, and the server's stale submitting subset. The last is already
  included in the queue group. Never calculate a success count or rate.
  Label receipt time as local. Avoid any retry or send control.
- D3. Require explicit Owner scope and nonnegative safe integers for the
  six numbers and sentCount. The five disjoint groups fit within sentCount
  and stale fits within queued. Missing, corrupt or legacy delivery data
  leaves valid navigation counts intact and the statistics unavailable.
- D4. Retire the snapshot on invalidation, 401 or logout. Drop late results
  and coalesce double refresh. Exercise synthetic Web SQL, decoder and
  session tests plus a Settings round trip and an existing mailbox flow.

## P6-L · Create an Owner label · C2 / R2

Single writer, serial local verification and separate authorization review.
Pinned Web c655e89, routes/api/workspace/labels/+server.ts, hooks.server.ts,
server/workspace-api.ts and server/db/labels.ts:6–63. Migration 0027
makes the normalized key unique per Owner. Creation has no replay key.

- LC1. Require a ready internal session, enabled edits and a validated
  label catalog. Review the normalized name and origin. Cancel, retiring
  the session or leaving the catalog invalidates the one-use review.
- LC2. Validate NFC, spaces, 48 Unicode scalars, 96 UTF-8 bytes, control
  and format characters, local duplicates and the 100-label ceiling.
  Re-read the exact catalog after confirmation, before one same-origin
  POST with just name. Never send a label ID, message ID or other action.
- LC3. Require 201, a new UUID and the exact name, then verify the full
  expected catalog by GET. A typed invalid-name or cap rejection needs
  a fresh catalog. Treat MAIL_LABEL_EXISTS as uncertain because the
  server can also return it on a missing post-insert read.
  A missing or inconsistent receipt, lost response or post-write conflict
  is uncertain. Never retry automatically. Block the same normalized name
  for this session after uncertainty, including across sheet dismissal.
  A fresh catalog shows current state and cannot prove a past request.
- LC4. Verify auth, replay, concurrent catalog changes, malformed responses,
  401, uncertainty, cancellation and a synthetic UI cancel/confirm round trip.

Offline SQLite tests of the pinned functions reproduced stale rename
overwriting a newer name. PATCH accepts no expected revision. Keep rename
closed until an atomic Owner/ID/version predicate and conflict response
exist. Do not expose DELETE. The 100-label count precedes insertion.
Two distinct requests starting at 99 can both pass and produce 101.
Serialize locally and reject invalid catalogs. Other clients can still
race. The backend needs an atomic cap at insert and a durable operation
identifier for cross-session reconciliation. No Web changes in this batch.

## P6-R · Saved routing status · C2 / R1

One writer, serial local verification and separate source review.
Web c655e89, docs/API.md:145–179, ADR 0014, hooks.server.ts, workspace-api.ts,
routes/api/workspace/mail-identities/+server.ts:10–31, db/mail-identities.ts:144–218,
client/mail-resource-list.ts and MailIdentityManager.svelte.

- RS1. Internal Settings only. Opening the status screen and explicit reload
  each request the saved Owner directory once via authenticated GET. Never
  run discovery, provider checks, sync or writes. Keep counts separate.
- RS2. Validate typed IDs, names, domain membership, strict flags and known
  states. Retain only a volatile allowlist of routing fields. Ignore signatures,
  display names, operation tokens, provider IDs and raw errors. Treat missing
  or unsupported state as unavailable without blocking Mail by identity.
- RS3. Search locally by domain name or email. Filter domains by enabled
  state and addresses by lifecycle, excluding deleted by default. Show saved
  policy, catch-all target, verification, provider sending, lifecycle, route
  and configured switches. Never infer delivery readiness or From permission.
- RS4. Clear on exit and logout. Suppress late success, retire late 401.
  No changes to the selected mailbox, unread badge or session permissions.

### Deferred writes

The Web categories PATCH accepts onlyIfAutomatic. It can protect an existing
manual override on this revision. The public handler does not pass the internal
expectedInboundState condition or advertise conditional-write support. A zero-row
write can still return a summary. Require version and prior override checks,
a capability contract and a conflict response before exposing general recategorization.
See routes/api/workspace/mailbox/categories/+server.ts and workspace/categories.ts:60–126.
Likewise workspace/mailbox.ts:270–307 can derive ordinary batch summaries from
preselected rows even when their state changes before the write. Require
per-target versions, actual changed and skipped IDs, and durable operation IDs
for ambiguous outcomes. Profile PUT replaces the profile without a matching
revision. Keep account edits closed. P6-L cap, rename and replay gaps remain.

## P1-L · Message labels and reader navigation · C2 / R1

One writer. Serial local verification and independent review. Web c655e89,
docs/API.md userLabels, lib/server/db/labels.ts:141–169, workspace/mailbox.ts,
components/mail/MessageListItem.svelte:225–227 and MessageMetadata.svelte:25.
The Owner, source kind and message ID join supplies userLabels on summaries.

- ML1. Display the first validated user label and remaining count in regular
  internal mail rows. Provide the full list to accessibility. In an accepted
  inbound reader expose all labels with a separate browsing action. Do not
  derive an action from a display name, subject, system label or raw header.
- ML2. Bind entry to the current page, selected inbound row and exact label.
  Request the Owner catalog only on activation. Revalidate the ID and exact
  name before fetching the selected label page. Reject stale, missing or
  renamed labels without widening to another folder or another label.
- ML3. Reuse the collection sheet, including its dwell suppression and
  independent search. Dismissing preserves the reader. Returning to Labels
  after searching keeps the verified catalog and creates a new review scope.
  Never grant edits from a read or reuse stale creation reviews.
- ML4. Exercise the synthetic read-only jump, stale selection, catalog drift,
  expiry, invalid memberships and search return. Keep existing creation
  preflight, ambiguity blocks and server contract limitations in force.

## P6-M · Owner MCP audit summaries · C2 / R2

Single writer, serial local validation, separate security and source review.
Web c655e89, docs/API.md:7–17, docs/MCP.md, hooks.server.ts:180–182,
routes/api/workspace/integrations/mcp/+server.ts:11–18 and 31–63,
lib/server/workspace-api.ts, mcp/config.ts:79, mcp/store.ts:272–294,
lib/domain/mail/mcp.ts and migration 0043. The route checks the D1 session,
configured Owner and workspace_owner. The server may read its own KV health
key. Native calls only the authenticated workspace GET, never the MCP transport.

- MA1. Internal Settings only. Explicit entry, latest and older pages use
  GET with no parameters or the validated time and UUID pair. No MCP calls,
  configuration, OAuth, registration, grant changes or retries.
- MA2. Present counts by grant status for at most 100 returned grants and
  the configured read scopes. Active counts refer only to returned grants.
  Unknown or inconsistent data fails closed. Do not infer effective access.
  Distinguish disabled, incomplete, unavailable and access denied. Suppress
  placeholder counts and scopes when storage or configuration is unavailable.
- MA3. Summarize outcomes and local calendar dates for one page at a time.
  Validate at most 20 items in strict descending (time, id) order, including
  ties and page boundaries. Verify next against the final item. Keep only the
  opaque pagination pair in volatile state. No client names, endpoints,
  credentials, tools, request IDs, durations, subjects or message data in
  presentation, persistent storage or logs. No joins to mail tables.
- MA4. Clear on refresh, dismissal, inactivity, permission failure and logout.
  Reject stale results and retire late 401s. Do not change mailbox state.
  Synthetic tests cover privacy, role denial, pagination and session expiry.

The API returns no signed or versioned pagination snapshot. Concurrent
changes can alter the returned grant window. Show the current page only.
Per-grant control, client identification, raw activity detail and Telegram
notifications are outside this read-only scope.

## P6-A · Owner AI settings overview · C2 / R2

Single writer, serial synthetic verification and separate security review.
Web c655e89, docs/API.md:868, src/hooks.server.ts, lib/server/workspace-api.ts:10–28,
routes/api/workspace/ai/settings/providers/+server.ts:7–12,
lib/server/ai/legacy-settings.ts:46–105, provider-settings.ts:30–134,148–153,
lib/domain/mail/ai.ts. Scope this to saved configuration only.

- AO1. Explicit internal Settings entry or refresh issues one same-origin
  authenticated GET. The server requires D1 and checks workspace_owner,
  then reads workspace_settings for this user or local server defaults.
  No mail tables, model request, connectivity probe, key decryption, provider
  rotation, settings change, or inference of consent or service availability.
- AO2. Present the source, AI and classification switches, provider counts,
  strategy and largest configured character limit among the default or
  rotating set. Preserve the server-default case where the switch is on
  without an enabled provider. Treat disabled AI separately from individual
  provider switches. Reject duplicate or malformed IDs, more than ten entries,
  bad defaults, missing key flags for enabled providers and invalid limits.
- AO3. Keep only booleans, closed enums and counts. Never display or retain
  provider names, models, URLs, IDs, credential fields, revision strings,
  arbitrary languages or messages. Clear on refresh, denial, inactivity,
  dismissal or logout. Drop stale results and retire delayed unauthorized
  sessions. Exercise refresh, privacy and unchanged Mail in the fixture.
- AO4. Settings writes are revision-checked on Web but require a separately
  scoped consent and secret-handling flow. Telegram settings are deferred.
  lib/server/telegram/workspace.ts includes recent subjects even on settings
  GET. lib/server/db/telegram.ts:654–675 selects them without excluding
  deleted and quarantined mail. Require a separate subject-free settings
  projection and appropriate active-mail constraints for any delivery view.

## P1-D3 · Review active draft recipients · C2 / R2

Single native writer, serial synthetic validation and separate exact review.
Web c655e89, routes/api/workspace/drafts/[id]/+server.ts, db/drafts.ts:12–18,
workspace/shared.ts:365–395, domain/mail/compose.ts:42–53,96–122 and
domain/mail/addresses.ts. The response represents the server's normalized
draft, not an outbound envelope or an authorization to send.

- DR1. Only the main draft browser's existing active=1 GET for a selected
  row may supply recipients. Validate the same ID, source, folder, draft
  status, timestamp, exact subject and any required star. Keep identity
  and collection text views separate. Never decode recipients into lists.
- DR2. Show literal addresses only from complete structured To, Cc and Bcc
  arrays. Require a matching primary address and consistent serialized copies.
  Reject malformed addresses, duplicates across groups and over 50 recipients.
  Empty groups and unavailable metadata are distinct. Never guess from raw
  strings. Legacy or ambiguous metadata must not suppress valid body text.
- DR3. Each detail starts with Bcc absent from the visual and accessibility
  trees. Reveal only on explicit request. Conceal on inactivity and clear on
  back, dismissal, refresh, sign-out or session invalidation. Reject delayed
  results. No persistence, extra request, editing, file access or submission.
  Validate with synthetic role, selection, lifecycle and UI checks. Physical
  app-switcher and spoken VoiceOver acceptance remain separate.

### P5-T • Loaded conversations

Offer optional local grouping in the internal Inbox and Archive using the
existing mailbox response. Web c655e89 supplies a stored RFC key and reply
headers in workspace/shared.ts (mapInboundRow), clears list bodies and
echoes scope in workspace/mailbox.ts. Use a narrower subset of the Web
thread display. Require a loaded root and unambiguous links in the visible
subset with the same sender, envelope and recipient identity. Never infer
from subject or use these untrusted headers for authorization or actions.
Keep search, Sent, unverifiable rows and legacy pages flat. Recompute on
pagination and confirmed read changes. New loads start flat. Counts cover
only visible loaded rows. No thread fetch, bulk actions or new body access.

### P0-ST v1 · Sent text · C2 / R2

One Apple writer, synthetic local checks and separate exact-head review.
Web [a778fb2](https://github.com/KnowSky404/FlareMail/tree/a778fb25d5ba3ceefcb3df498acbb09b6e025c7b)
is a source contract only. It supersedes the c655e89 cursor and generic
body limitations only for servers implementing the new contracts. No
deployment or production capability is inferred.

- ST1. Internal profile only. Require the Sent section, full parameter echo,
  typed workspace message rows and a consistent Owner from the authenticated
  list. Bind the opaque continuation to that scope, including exact UTF-8
  search, and reject mixed versions. No cursor decoding or silent refresh.
  Old pages retain metadata. Do not treat local session UUIDs as Web IDs.
- ST2. Offer an explicit plain-text read only after matching metadata for a
  current unsearched row. Use only GET messages/:id/body with entityKind=message
  and folder=sent. The server enforces active ownership at read time. Verify
  Owner, ID, kind, folder, text state and size. No fallback to preview, draft,
  untyped route, HTML or attachment. No new authority to write or send.
- ST3. Dismissal, inactivity, folder or selection changes and expiry must
  prevent stale display. No automatic retry. Preserve Bcc concealment. Test
  legacy, Unicode, wrong scope, mismatches, empty, late and unauthorized reads.
  This does not prove a stable snapshot across list, metadata and body reads.

### P5-E v1 · Sent delivery timeline · C2 / R2

One Apple writer and separate exact-head review. Web source
[69ebed5](https://github.com/KnowSky404/FlareMail/tree/69ebed590d7fceb6307ee66ae07f44c108e7c2f9)
is not deployment evidence. db/deliveries.ts checks the active owned Sent
message in the batch. The typed delivery handler projects timeline fields.

- E1. Only an explicit action on current, reviewed, unsearched P0-ST
  details requests GET messages/:id/delivery?entityKind=message&folder=sent.
  Require the same authenticated session, row nonce, Owner, kind, folder,
  ID and recorded status. Never fetch a body, use the untyped route,
  reconcile, send, retry delivery or mutate mail.
- E2. Cap the response at 64 KiB and 100 events. Validate the typed field
  set, nullable receipt fields, known statuses and event types, and UTC
  millisecond timestamps. Present only localized event names and safe
  times, newest first. workspace/delivery.ts can synthesize one event
  from a receipt with a fallback clock. Omit single-entry times. Never
  infer delivery or human activity from events. Hide raw provider details.
- E3. Distinguish empty and unavailable. Drop stale or cancelled results,
  retire 401 sessions, clear on inactivity or dismissal and require another
  explicit request on return. Preserve Bcc and plain-text separation.
  Local synthetic contract, Core and UI tests only.

### P4-S v1 · Sent attachment review · C2 / R2

Single writer and independent review. [Web 69ebed5](https://github.com/KnowSky404/FlareMail/tree/69ebed590d7fceb6307ee66ae07f44c108e7c2f9)
is source evidence only. This updates P4-A. The typed Sent body GET already
lists ready files scoped by Owner, message relation and ID via
db/attachments.ts listAttachmentsForEntity. The body lookup separately
requires the active Sent entity. These reads do not form a single snapshot.

- S1. Reuse the existing explicit, current, unsearched P0-ST read and
  require a second disclosure for filenames and reported checksums. No
  attachment request, download URL use, preview, persistence, share or save.
  Clear with the body on inactivity, dismissal and row changes.
- S2. Accept at most ten distinct ready files, 8 MiB each, 12 MiB total.
  Validate names, MIME, disposition, size and SHA-256. Reject ambiguous
  metadata as a set while retaining independently verified plain text.
  The checksum is a server claim. Test content matching with synthetic
  bytes only. It cannot authorize a transfer or prove a storage revision.
- S3. The typed export handler rechecks D1 and R2 during a request and
  returns octet-stream, length and Content-Digest, but neither the Sent
  summary nor download binds the revision at selection to that response.
  The older P0-2 summary has the same fields. Inbound detail also lacks
  the expected checksum. Keep byte transfers disabled. A future typed
  summary needs an opaque export revision bound to Owner, kind, folder,
  message, file, metadata, digest and object version, required and echoed
  by download, with changes rejected. Require bounded streaming, exact
  content verification, explicit save consent and protected cleanup then.

### P0-SS v1 · Read a current Sent search result · C2 / R2

One Apple writer, local synthetic fixtures and independent exact review.
[Web 69ebed5](https://github.com/KnowSky404/FlareMail/tree/69ebed590d7fceb6307ee66ae07f44c108e7c2f9)
is a source contract only. workspace/mailbox.ts finishPage echoes scope
and adds Owner and kind. workspace/shared.ts mapWorkspaceMessageRow
returns address groups and status but omits deleted_at. db/mailbox.ts
listWorkspaceMessagePage selects active rows unless the search requests
Trash. domain/mail/search-query.ts tokenizes quotes and escapes before
interpreting operators. Do not infer active state from an absent field.

- SS1. Enable Sent search details only for an exact typed page with
  byte-matching query, filter, status, session-bound Owner, valid row and
  complete local metadata. Accept plain terms and reviewed field prefixes.
  Any other colon, including escaped or quoted state operators, keeps the
  row summary-only. Legacy search and ambiguous results never use a generic
  message GET. Leave unsearched behavior intact.
- SS2. Show the selected list snapshot with Bcc hidden. Only Show plain
  text invokes the typed active message/sent body route. Check current page,
  query, filter, row nonce and response identity. No timeline, attachment
  disclosure, marking read, HTML, new transport or automatic read. This
  validates the current local result and an active body at read time.
  The server does not re-evaluate search membership or bind a list revision.
- SS3. Cover Unicode, continuation, wrong scope, missing fields, deletion,
  same-ID refresh, session expiry, late responses and repeated disclosure.
  Preserve P0-ST, timeline and file review outside search.

### P0-DV v1 · Compare active draft snapshots · C2 / R2

One writer, synthetic local checks and independent source review. [Web
f39e0ee](https://github.com/KnowSky404/FlareMail/tree/f39e0ee931e585fe8895feedae6bcef0a8369a0b)
is source-only. docs/API.md and drafts/[id]/+server.ts return the same
v1 receipt on the active=1 alias and the new typed route. Keep active=1
on every read. On 69ebed5 only that selector excludes deleted drafts.
Never probe with a selector that an older deployment could ignore.

- DV1. Match a typed list's section, Owner, draft kind, current row ID,
  subject and time to the selected detail. Require v1 active receipt with
  matching Owner, ID, folder and exact timestamp, explicit nullable opaque
  body ID and nonnegative safe attachment revision echoed at both levels.
  Missing receipts on legacy servers allow existing reads only. Never
  downgrade a session that has observed a valid receipt.
- DV2. In unfiltered Drafts only, explicitly check the same active draft.
  Compare against the immutable opened version. Do not replace visible
  text automatically. Switch between the two volatile readings locally,
  resetting Bcc. Drop invalid, retired, changed-scope and late responses.
  Clear on exit. No polling, HTML, attachment access or storage.
- DV3. Exercise synthetic inline and object version shapes, changed content,
  stale and missing evidence, 401/404/409, dismissal and legacy compatibility.
  This updates the historical draft dependency above. P0-4 supplies CAS but
  POST replaces the full draft. workspace/draft.ts reconstructs the sender,
  clears Reply-To and replaces recipients, threading and body. The native
  small-text editor cannot round-trip those fields. Keep it separate.
  Future edits need a reviewed lossless input, explicit permission and
  confirmation, an immutable submission, preserved newer local edits and
  read-back reconciliation without replay on unknown outcomes. No durable
  command history or exactly-once creation is available.

### P0-DS v1 · Stage a plain-text change locally · C2 / R2

One Apple writer, synthetic tests and independent exact review. [Web
a2969c2](https://github.com/KnowSky404/FlareMail/tree/a2969c27231cf36d27c551ff2f518a9e14c80c57)
is source evidence. draft.ts reconstructs From and empties Reply-To.
domain/mail/compose.ts trims text and normalizes RFC fields. shared.ts
maps the unnamed subject to a placeholder. Attachment membership has a
separate lifecycle. A successful read cannot attest the original database
representation or the sender currently resolved on a future POST.

- DS1. Only the current unfiltered DV1 opening with its Owner-bound
  receipt may seed an in-memory text change. Keep the selected sender ID,
  displayed From, validated named To/Cc/Bcc groups, canonical thread fields,
  empty Reply-To, exact original text and version tuple immutable. Reject
  HTML, files, incomplete groups, ambiguous identity, noncanonical inputs
  and unknown message fields. Retain the existing reader for these cases.
- DS2. Edit subject and body only. Detect byte changes. Freeze an explicit
  preview, allow further edits and confirm discard. Keep the server reading
  unchanged. Reset Bcc when switching views, mask on inactivity and clear
  on exit or retirement. No persistence or additional requests.
- DS3. Exercise a pure replacement encoder against synthetic Web validators
  and mapping. Include explicit inline null, every recipient group, sender ID,
  RFC fields and observed versions. No transport or save. A future update
  needs separate session permission and consent, a fresh unchanged source
  and sender check, CAS, acknowledgement validation and reconciliation on
  uncertainty without replay. Preserve newer edits across all outcomes.

### P0-DC v1 · Check changes without leaving a local preview · C2 / R2

One Apple writer and a separate exact review. Web source a2969c2, no
deployment assumption. This is a read-only comparison, independent of
the session edit switch. It cannot confer permission or submit a draft.

- DC1. Only explicit Check for conflicts in a frozen preview reads the
  matching active draft again. Require the same opening and Owner, strict
  receipt and intact scope. On a newer supported version, compare subject
  and body independently against both the opening and local edit. Never
  replace either version or show newly fetched headers, Bcc or HTML.
- DC2. Only for unchanged data with a sender, check the saved identity
  catalog on the same session. Verify domain, address, Owner, active
  lifecycle and exact resolved From. Bound the pure replacement projection
  to that observed version. Discard it after review. No match authorizes
  a write. Invalidate pending checks across newer checks, cancellation,
  selection changes, permission changes, expiry and retirement.
- DC3. GET normalizes address JSON and RFC fields in workspace/shared.ts
  and domain/mail/compose.ts. db/drafts.ts updateDraftIfVersion guards
  draft and body state but rewrites hidden thread_key and idempotency_key.
  workspace/draft.ts resolves From separately and clears Reply-To. Even
  two matching reads cannot guarantee a lossless whole replacement.
  Request an Owner-scoped active text-only update that preserves every
  other stored field, atomically checks the version tuple, attachment
  membership and sender snapshot, and returns a validated operation
  receipt with lookup after an unknown outcome. Before enabling it require
  independent session edit permission, separate frozen confirmation,
  one-shot dispatch, same-ID read-back and no automatic replay.

### P1-IS v1 · Search mail by saved identity · C2 / R2

One Apple writer, separate exact review. Web a2969c27231cf36d27c551ff2f518a9e14c80c57
docs/API.md, workspace/mailbox-query.ts and mailbox.ts, db/mail-identities.ts,
db/labels.ts and search/fts.ts support combined fields with identity, folder,
subset and Inbox category. Categories outside Inbox are rejected. A label
name is a search term that may also match indexed labels. Only userLabels
attests a user label on a row. No catalog revision or server snapshot across
requests is promised.

- IS1. Edit combined criteria locally. Apply, refresh, change category, page
  or explicitly clear within the selected domain or address and folder.
  Keep Unread and Inbox category. No free operators or implicit widening.
- IS2. Recheck the saved Owner directory on every search page. Verify typed
  rows, address linkage, query bytes, full section and paging scope. Reject
  mixed Owners, mismatched label associations, late pages and downgrade.
  A directory without ownership evidence keeps ordinary browsing only.
- IS3. Show read-only summaries and bounded user labels. No body reads,
  edits, notifications or changed global badges. Test literal Unicode,
  escaped fields, stale directory, expiry, paging and cancellation locally.

### P2-T2 v1 · Find and inspect loaded Trash · C2 / R2

One Apple writer and independent exact review. Web a2969c27231cf36d27c551ff2f518a9e14c80c57
docs/API.md and server/workspace/trash.ts listWorkspaceTrash expose a
session-scoped GET with limit and cursor only. Original folder, deletion
time, kind, message time, archive time and flags are list observations.
Draft sentAt maps updated_at or created_at. Its read flag is synthetic.
Inbound rows may include text_body and recipient fields. Never project
those values or claim the wire contains only metadata.

- TF1. Match a literal subject, original folder and message state locally
  across loaded pages. Preserve service order. Distinguish no matches from
  empty Trash and leave manual paging reachable. Never add filter params.
- TF2. Expand only the current typed observation. Reject conflicting
  deletion markers, quarantine and invalid timestamps. Never infer missing
  flags. Invalidate expansion across filter changes and refresh. Clear on
  dismissal and expiry. Preserve the split reader dwell exclusion.
- TF3. No detail fetch, restore, delete or automatic retry. The session
  POST trash/[id] calls restoreWorkspaceTrash with only id. findTrashRow
  prioritizes inbound prefixes and workspace before draft. The optional
  expectedInboundDeletion in applyWorkspaceTrashRestore is not passed.
  A safe restore needs an Owner-bound kind, ID, original folder and
  deletion generation checked atomically, an exact result receipt and
  reconciliation after uncertainty. It also requires session edit permission
  and explicit target confirmation in a separate client change.

### P6-S v1 · Inspect a saved sender · C2 / R2

One Apple writer, serial synthetic verification and independent review.
Web a2969c27231cf36d27c551ff2f518a9e14c80c57, docs/API.md 207–219 and
294–296, hooks.server.ts, workspace-api.ts, routes/api/workspace/mail-identities,
db/mail-identities.ts, mail-identities/validation.ts and MailIdentityManager.svelte.
GET lists saved rows for the session Owner, including deleted addresses and
operational fields. The response is sensitive even if the view is collapsed.

- SD1. Keep the routing list free of signature and display text. Only an
  explicit tap on a current active address can reread that same directory.
  Require one consistent Owner, exact domain and address IDs, email, active
  lifecycle, explicit null deletion, flags and matching update stamp.
  Legacy and ambiguous catalogs retain routing status only.
- SD2. Show only the selected saved display name, default flag and update
  time. Reveal its bounded plain-text signature separately. Empty values
  have no inferred fallback. No links, HTML, provider fields, operation
  tokens, logging, persistence or changes to From or sending permissions.
- SD3. Clear on collapse, filter or tab change, refresh, inactivity and
  sign-out. Suppress stale results and honor late 401. A saved default
  does not establish current From eligibility. PATCH lacks a required
  prior version and operation receipt. No account or mailbox writes.

### P0-DT v1 · Confirm an active draft text update · C3 / R3

Apple lead is the single writer. Sequential fixture and source verification
followed by independent review. Backend 9e12707ea3195218a41c957543d4051c26ffc4a6,
docs/API.md 671–725, routes/api/workspace/drafts/[id]/text, workspace/draft-text.ts,
db/draft-text.ts, hooks.server.ts and migration 0045. Source only. No deployment,
migration or live acceptance. Supersedes the P0-DC write dependency for this subset.

- DT1. Keep local editing and conflict checks independent. Only the internal
  profile, unfiltered active typed draft and existing local stage qualify.
  Require the default-off session edit grant. Explicit review GETs the typed
  text route. Require an active v1 receipt with the same Owner, ID, timestamp,
  body and attachment revisions, byte-exact initial text and a SHA-256-shaped
  editRevision. An unsupported schema, legacy reply or mismatch keeps edits
  local. No generic lookup or whole-draft POST.
- DT2. Freeze the scoped preview, show the instance, original subject and
  changed text, then require separate confirmation. One PATCH, exactly eight
  keys, including explicit null for inline text. Changed bodies must fit the
  server inline envelope. Only text changes. Never include headers, recipients,
  From, Bcc, HTML, attachments, overwrite, send or creation fields. The server
  binds the saved sender and active draft in its transaction.
- DT3. Require the exact operation proof and advanced timestamp. It proves
  that operation only. A conflict needs a fresh opening. Retain a session-only
  ID, digest and version context after uncertainty. Block another attempt on
  that draft, including after sheet dismissal. Explicit lookup only, never a
  second PATCH. Missing, conflicting or expired lookup cannot prove failure.
  Expiry does not unlock a retry. Do not persist draft content, headers or
  operation identifiers. Signing out ends local reconciliation. A new session
  must independently read the active draft and review fresh edits.
- DT4. Test grant changes, review cancellation, stale scope, version conflicts,
  concurrent confirmations, unknown results, expiry, late 401 and the synthetic UI.
  Clearing a preview or leaving the active scene cancels unconfirmed consent.

### P4-V v1 · Verify a Sent text attachment · C3 / R3

One Apple writer, serial local tests, independent exact review. Web source
cc0cff24609a5111b70ed36b88c7f547cbaff341, docs/API.md 820–862, hooks.server.ts,
workspace-api.ts, messages/[id]/body and attachments/[attachmentId]/export,
workspace/attachment-export.ts and db/attachments.ts. Source only. Supersedes
the P4-S download restriction solely for this subset. No deployment assumed.

- AV1. Only a current unsearched typed Sent body and an explicitly selected
  non-inline ready text/plain .txt entry with null contentId, safe filename
  and at most 256 KiB can start a metadata GET. Keep the existing Owner
  session and exact public IDs. Ignore downloadUrl. No CID, v1, search,
  draft, inbound, archived or deleted fallback.
- AV2. Require the complete v2 Owner, kind, folder, file and digest match.
  Freeze the returned revision. A separate download action consumes that
  selection once. Send the revision and digest in headers only. Stream
  bounded bytes without URL cache, range, redirect or temporary file.
  Require exact status, revision, type, attachment disposition with matching
  filename, length and Content-Digest. Verify SHA-256 against both metadata
  and response before decoding UTF-8. Never render markup or follow links.
- AV3. Discard stale or canceled results, including after a row, page,
  body, selection, scene or session change. Retire late 401. Failure needs
  fresh manual selection and confirmation. No save, export, Quick Look,
  external file or real account. Other files remain metadata only.

### P1-AS v1 · Active Sent search selection · C3 / R3

One Apple writer, serial synthetic validation and independent exact review.
Web 758d8f820f59c90417e6c452a302727c07bd36f6, docs/API.md 1006–1070,
hooks.server.ts, workspace-api.ts, mailbox/search and search/body,
workspace/active-search.ts, db/active-search.ts and mailbox-query.ts.
Source only. Supersedes SS1–3 for opening search text. No deployment assumed.

- AS1. Preserve the existing read-only result and recipient disclosure. Only
  explicit selection can request the first active Sent page for the exact
  query and filter. No legacy cursor, no automatic paging. Outside the first
  40 active hits, refine the search. Require the typed page Owner, selected
  row nonce, exact sender address ID, subject, date, flags and status.
- AS2. Bind the fresh domain, address, typed ID, active state, revision and
  expiry. Only the server authenticates its proof. Keep it local to the
  operation, send only in X-Search-Proof to search/body and recheck the exact
  response before literal text. Never call generic or ordinary typed detail.
- AS3. Missing key, unavailable server, mismatch, expiry or stale request
  leaves only a summary. Require a new search after failure. Discard late
  results on cancellation, scene exit, page, selection or session change.
  No mutation, attachment, timeline, external URL or new permission.

### P1-AI v1 · Active inbound search selection · C3 / R3

One Apple writer, serial synthetic tests and independent exact review. Web
758d8f820f59c90417e6c452a302727c07bd36f6, API.md 1006–1070, hooks.server.ts,
workspace-api.ts, mailbox, shared.mapInboundRow, mailbox/search and search/body,
workspace/active-search.ts and db/active-search.ts. Source only.

- AI1. In the internal connected Inbox, selecting a search result opens a
  read-only summary. Bind its typed inbound email: ID, Owner, current page,
  recipient address ID, exact query bytes, category and filter. Unsupported
  projections and workspace rows stay summary-only. Preserve the ordinary
  unsearched reader and Archive. No generic detail, formatting or reply path
  from these hits. No automatic read dwell or mutation in this sheet.
- AI2. On Verify and read text, check the first 40 active matches without
  replaying the legacy cursor. Match the exact inbound identity, subject,
  timestamp and flags. Bind the server-issued domain, revision and session
  proof for at most five minutes. Only the search/body GET carries the proof.
  Verify the typed response before showing literal text. No attachment fetch.
- AI3. Changed page, late cancellation, expiry, mixed identity, status drift,
  503 or unavailable key stops the flow. Require a fresh search after failure.
  Clear on dismissal or scene exit and retire late 401. Synthetic fixtures only.

### P1-AP v1 · Bounded active search pages · C3 / R3

One Apple writer and independent exact review. Supersedes the first-page
limit of AS and AI. Web 758d8f820f59c90417e6c452a302727c07bd36f6,
API.md 1006–1070, workspace/active-search, db/active-search and
workspace/mailbox-query. Source-only synthetic verification.

- AP1. Only Verify and read text on a current Inbox inbound or Sent search
  result starts a fresh active lookup. Explain the 120-hit limit. Read at
  most three pages of 40 in order. Never reuse a mailbox cursor. Forward
  only the preceding active page's scoped v3 cursor to the search page GET.
  The server validates the MAC. Stop at the exact typed match, a passed
  position, a conflict, an exhausted page or the cap.
- AP2. Validate every Owner, filter, category, query byte, delivery filter,
  active row, tail and order. Reject ambiguous public IDs. Recheck session,
  selection, cancellation and the earliest proof deadline across pages.
  Only the matched proof goes to search/body, without paging parameters.
  Revalidate the returned domain, address, revision and expiry. No body for
  any other row, retry, legacy fallback, mark-read, attachment or write.
- AP3. Preserve summaries on unsupported, expired, late or conflicting results.
  Require a fresh search after failure. Never persist or log active cursors
  or proofs. Active membership is verified at read time. Page positions are
  observations across requests and can shift during concurrent changes.

### P1-DSR v1 · Verified draft search text · C3 / R3

One Apple writer and independent exact review. Web source
758d8f820f59c90417e6c452a302727c07bd36f6, API.md 1006–1070,
db/mailbox.listDraftPage, shared.mapDraftRow, workspace/active-search
and db/active-search. Synthetic validation only. Supersedes generic
draft detail reads for nonempty server-draft queries.

- DSR1. A selected search row shows a local summary. Require the exact
  typed Owner, draft ID, managed sender ID, subject, update time, read and
  star flags and submitted query/filter. Unprovable hits stay summary-only.
  The original list can contain recipients. Discard them at decode time.
- DSR2. Verify and read text explicitly checks up to 120 active matches
  under AP1–3. Require draft kind, draft status and an active identity.
  The list supplies senderAddressId. Web checks the stored sender mailbox,
  search index, address and enabled domain. Bind the resulting domain ID,
  revision, session and expiry to search/body. Require literal UTF-8 text.
  Never reconstruct hidden fields or open the editable snapshot or editor.
- DSR3. Late, changed, expired, unknown or unsupported responses leave
  summaries only. Require a fresh search after failure. Clear on Back,
  scene exit, dismissal or session retirement. No fallback, retry, mutation,
  send or attachment. Unsearched drafts and the Starred-only filter have
  no query and retain their existing active-only detail behavior.

### P1-ISR v1 · Verify search text within a saved identity · C3 / R3

One Apple writer, separate exact review. Web 758d8f820f59c90417e6c452a302727c07bd36f6
workspace/active-search.ts parse, scope and activeSearchBody, db/active-search.ts
activeSearchRows. Extends IS3 only for explicitly selected typed hits. No
deployment assumed. Archive, label and starred sections lack this proof
contract. A label criterion within a supported folder is distinct from a
label section. Do not turn a section into an Inbox search.

- ISR1. Offer explicit verification only for a typed active search candidate
  in Inbox, Unread, Sent or Drafts. Require the selected directory Owner,
  domain, managed address and byte-exact mailbox evidence. The initial page
  shows summaries. Never use unfiltered detail, recipient or editor APIs.
- ISR2. Re-read the same directory before verification. Send the original
  identity kind and ID, query, folder, filter and category on every active
  request. Bind each page, cursor and row to the directory, every hit to
  its domain and address, and the selected text to its exact ID, kind,
  revision, proof, expiry and session under AP1–3. Web rechecks active
  mailbox, index, domain and address membership. No atomic snapshot across
  requests is implied.
- ISR3. Return literal text only. Keep failures summary-only until refresh,
  drop late results and clear the opening on Back, scene exit, dismissal,
  expiry or identity change. Preserve the query, counts, unread state and
  sender choice. No credential storage, retries, downloads or writes.

### P1-WI v1 · Workspace Inbox search text · C3 / R3

One Apple writer, independent exact review. Web 758d8f820f59c90417e6c452a302727c07bd36f6,
workspace/shared.ts mapWorkspaceMessageRow, db/active-search.ts and
workspace/active-search.ts. Extends AI1 and ISR1 to managed inward
workspace_messages rows. This source uses entityKind message with an
unprefixed ID. email_messages still requires inbound with an email: ID.

- WI1. Select an Inbox search summary without reading. A separate tap can
  verify literal text. Bind the exact Owner, typed active row, recipient
  address ID, sent time, subject, flags, query and filter. Reject reserved
  ID aliases, conflicting evidence and other folders. No generic ID lookup.
- WI2. Web requires inbound direction, active Inbox, matching managed
  address, enabled domain and search index. In Owner-wide search, after
  selecting a proof, check the saved directory against its Owner, domain,
  address ID and the summary's exact To mailbox before requesting text.
  For a scoped search use the existing ISR directory recheck, including
  the saved name, and keep its filter on every page and body request.
  No directory lookup on selection alone. No atomic directory snapshot
  across requests is implied.
- WI3. Apply AP1–3 limits and session/revision checks. Reject late pages,
  changed mailbox, missing key, stale proof and changed scope. Keep
  summaries, suppress retry until refresh, retire 401 and clear on exit.
  No automatic read, labels, reply, attachment requests or mailbox edits
  from the proof reader. Unsearched and Archive read routes are unchanged.
- WI4. Use the underlying folder to display the sender and unread state
  for received rows, including archived rows. Check the accessible sender,
  unread and star values on return. Sent retains its recipient and omits
  unread status. Storage-specific action permissions remain unchanged.

### P1-ISF v1 · Starred by saved identity · C2 / R2

One Apple writer and independent exact review. Web 758d8f820f59c90417e6c452a302727c07bd36f6,
docs/API.md, hooks.server.ts, workspace-api.ts and workspace/mailbox-query.ts,
mailbox.ts (finishPage and loadCrossFolderMailboxPage), shared.ts. Use the
existing authenticated mailbox GET, folder=starred, saved identity, limit 20
and optional q and cursor. No new endpoint or permission.

- ISF1. Open Starred from an Owner-bound domain or address count. Recheck
  the saved directory before each page, including the first. Older directories
  retain counts only for Starred. No fallback to all identities. Preserve the
  global badge and sending identity. Counts and rows are separate observations.
  The unpaged directory and mailboxIdentityFilterExists in db/mail-identities.ts
  include historical address records. This only scopes retained mail and does
  not establish active routing, send permission or current delivery status.
- ISF2. Require the exact section, filter, category, identity, query and null
  label and delivery filters. Check Owner, kind, source, underlying folder,
  positive star, saved address ID and exact address, empty body and labels.
  Keep the Inbox, Archive, Sent or Drafts origin visible, with unread state.
  Reject missing recipient evidence, including unproven catch-all addresses.
- ISF3. Search, clear, refresh and page within this identity. Reject stale,
  repeated or conflicting pages. Drop prior hits on failed recheck. Retire
  unauthorized sessions. Never open a generic detail, verify a different
  folder's proof, edit a draft, load a file or mark read from this list.

### P1-IL v1 · Exact label browsing by identity · C2 / R2

One Apple writer and independent exact review. Pinned Web
758d8f820f59c90417e6c452a302727c07bd36f6, hooks.server.ts, workspace-api.ts,
api/workspace/labels and mailbox GET, workspace/mailbox-query.ts,
mailbox.ts (finishPage, loadCrossFolderMailboxPage), db/labels.ts and
db/mailbox.ts. A label search expression can also match indexed text.
An exact label section requires folder=label and the catalog ID.

- IL1. From a saved identity with a verified Owner, explicitly open the
  Owner's read-only label catalog. Keep this separate from editing labels
  and the global collection. Opening the catalog requests no messages.
  Retain the selected identity across selection, search, paging and Back.
- IL2. Recheck directory and exact label ID and byte-for-byte name before
  every mailbox page. Require the identity, folder, section, category,
  label, query, subset and null delivery filter echo. Apply ISF2 mixed
  folder checks with exact user label membership instead of requiring a
  star. Reject ambiguous names, missing associations and cross-scope rows.
  The directory, catalog and page have no shared revision. A concurrent
  rename can require returning to the catalog and refreshing it.
- IL3. All, Unread and Starred combine with a submitted field search.
  Clearing terms preserves the subset and exact label. Invalidate old
  requests and cursors on changes. Drop results on verification failure.
  Require a new selection after leaving the identity. No proof, body,
  attachment, automatic read, mailbox mutation or fallback to global mail.

### P4-I v3 · Active Inbox text attachments · C3 / R3

Pinned [Web #72](https://github.com/KnowSky404/FlareMail/blob/37c307dea5de43be10a6af35ce8eda80a6f8c018/docs/API.md#active-inbox-text-attachment-v3).
The v2 inbound route cannot establish current Inbox membership after archive
or bind the observed envelope. Keep that route disabled. No deployment assumed.

- IF1. Require an unsearched, typed, active Inbox row with an Owner, exact
  address ID, envelope and timestamp. An explicit file check requests
  detail?attachmentScope=inbox-v3. Match the original detail, ordered
  files and exact selected file. Reject inline, CID, alias and raw paths.
- IF2. Verify the saved recipient and domain against the v3 scope before
  both export/v3 requests. Require metadata to echo the complete scope,
  message revision and file pin. Confirm size and digest separately. Send
  the detail pin, export revision and SHA-256 as headers only. No fallback.
- IF3. Validate response pins, disposition, length, MIME, digest and all
  bytes before showing literal UTF-8 text up to 256 KiB. Keep one choice
  in this reader only, capped at five minutes by the client. Invalidate on
  cancellation, route change, background or expiry. The server rechecks
  at request time. There is no live revocation feed after display. No file
  store, export, automatic attachment fetch, mark-read change or mutation.

### P1-ML v1 · Session Mail layout · C2 / R2

One Apple author, sequential local checks and independent exact review.
Web 37c307dea5de43be10a6af35ce8eda80a6f8c018, src/lib/client/layout-preferences.ts
and src/routes/+page.svelte expose density, reading layout and list width.
Use native space and accessibility constraints. No server capability or storage.

- ML1. In internal Settings allow compact Mail rows. Hide preview text in
  the main list and its accessibility value. Preserve full accessible subject,
  sender or recipient, labels, dates and flags. Restore the original summary
  on demand. Keep touch targets and accessible text sizing.
- ML2. On iPad allow full-width navigation or automatic side-by-side
  reading, with a choice of list widths. Preserve the selected message,
  filter and loaded rows. Keep the default split threshold, fall back to a
  single pane at accessibility sizes or in narrow windows, and never split
  an iPhone. No automatic selection or new detail request.
- ML3. Keep preferences only in the signed-in workspace. Reset on retirement.
  Settings cannot mark a hidden message read. Returning to Mail preserves the
  existing explicit permission and visible dwell rules. No mailbox request,
  credential, cache, logging or file changes for a layout choice.

### P2-TR v1 — Restore one deleted item (C3/R3)

Apple owns one internal client change against Web 39b9cad058613374e61e555f3ae62d81f8d02087,
schema 46, /api/workspace/trash/restore/v1 only. Supersedes the read-only
restriction only inside the separate eligible subset. No deployment assumed.

* TR1 Keep full Trash and filters intact. Explicitly load eligible pages. Match
  the current Owner directory, exact address, domain, typed ID, source,
  original folder, archive state, deletion time and generation-bound revision.
* TR2 Recheck detail. Require default-off session editing and confirmation of
  one frozen target and destination. Preserve split reader suspension and revoke
  stale consent on lifecycle, session or selection changes.
* TR3 Reserve an exclusive protected, backup-excluded lookup record before
  one same-origin POST. Never store subject, address, body, revision or secrets.
  Only query that operation after interruption. Check all receipt bindings.
  An expired or absent receipt stays unresolved. Historical success doesn't
  guarantee current membership. Refresh before relying on the destination.
* TR4 Exercise collisions, re-deletion, loss, stale responses, missing schema,
  retirement and explicit lookup with synthetic fixtures. No legacy write,
  permanent deletion, bulk operation, release or read-state change.

### P1-CD v1 — Full plain text in a collection (C3/R3)

Apple client only. Web 0924bcbdd9285ada8a58a2fa5eb2fee0e2aea61e,
docs/API.md and docs/specs/collection-details.md, GET /api/workspace/collections/v1
and /detail. The server requires a current Owner, schema 46 and server-only
proof configuration. Later source e1ea8a6 also accepts schemas 47 and 48.
No service availability, configuration or deployment assumed.

- CD1. From unfiltered Archive, All starred or one selected label, explicitly
  open the eligible subset. Preserve the existing summary lists and searches.
  Match Owner, current mapped address/domain, typed key, active membership,
  scope, dates, label name, proof expiry and signed cursor continuity.
- CD2. On explicit selection only, send the short-lived proof in the header.
  Compare the detail echo to that exact list observation. The server checks
  membership and session before and after reading. Verify the current directory
  and label on the client and reject stale navigation. Never fall back.
- CD3. Render only visible headers, managed identity and literal complete
  text up to 1 MiB or verified empty. No Bcc, HTML, raw data, attachment,
  mutation, automatic read or persistent cache. Retire on 401. Clear on
  background, dismissal, scope change, failure or expiry.
- CD4. Exercise mixed typed IDs, paging, missing configuration, membership
  loss and late reads with local synthetic fixtures. Check all three entries,
  return to list and no read mutation in the simulator. Physical acceptance pending.

### P2-ORG v1 — Organize mail (C3/R3)

Single Apple author. Independent exact-source review required after serial local
validation. Pinned Web 61f36c7142ffd4dd86b460dd56872a4afc7c9186,
docs/API.md, organization/v1, schema 47 (e1ea8a6 also accepts 48).
No deployment assumed. This opt-in drawer does not change existing readers.

- OR1. Fetch the Owner catalog. Rename one exact label or remove that label
  from all links. Require a current generation, canonical NFC name, editable
  session (off by default), frozen review and a separate explicit confirmation.
- OR2. Choose one managed address and folder. Select 1–8 active typed rows,
  never all implicitly. Verify the ordered selection response, directory,
  subjects, flags, archive state and labels. Offer only actions that change
  every target. Archive only underlying Inbox, read only non-drafts.
  No message deletion, implicit read, thread expansion or legacy fallback.
- OR3. Recheck scope and revisions before the single conditional submission.
  Reserve protected per-service and Owner evidence before sending. Match
  request digest, operation, action, count, Owner and 24-hour receipt.
  Refresh separately from historical confirmation. On uncertainty keep
  the lock across dismissal and relaunch. Only explicit GET reconciliation,
  including after cancellation or ambiguous conflict. Never replay or split.
- OR4. Synthetic checks include stale versions, scope and type confusion,
  duplicates, invalid receipts, loss, revocation, races, exact wire vectors,
  iPhone and iPad paths. Physical testing and deployed integration pending.

### P3-DC v1 — Draft composition (C3/R3)

Apple lead owns client, fixture, UI, tests and docs. Separate local source
and user-path review before publication, independent R3 gate after publication.
Web e1ea8a6d76518b384f116c06ddd0c15f2275f165 (schema 48), docs/API.md,
composition/v1, workspace/composition, composition-fields, db/composition.
No deployment assumed. Keep all previous readers and sending boundaries.

- DCP1. Reuse explicit current typed, unsearched Mail by identity rows. Bind
  Owner, page, folder, ID, exact managed address/domain and list subject.
  Keep the row time local and compare updatedAt for drafts.
  Never derive recipients from the list or open the old draft reader.
- DCP2. For an eligible existing plain draft, offer only active From/Reply-To
  choices, explicit recipient replacements, subject and body. Preserve omitted
  fields, opaque roles, ordered attachment IDs and thread. Bcc is write-only.
  Keep session edits off by default. Review the frozen changes and explicitly
  confirm. Recheck selection and revisions. PATCH only those fields.
- DCP3. Reserve exact byte digest and operation evidence before submission.
  Match the historical receipt. Keep ambiguous operations locked across
  relaunch, including after expiry. Only explicit GET may reconcile. Never
  retry, create, send, attach, upload, or infer success from mailbox state.
- DCP4. Explicitly request an unsent Reply All or Forward. Validate source,
  mode, quote choice, visible recipients, sender and thread. Forward starts
  without recipients. Only up to three individually chosen eligible text
  references using current Inbox v3 or Sent v2 metadata. No binary fetch.
- DCP5. Test synthetic Worker/D1 and native fixtures, scope loss, stale writes,
  malformed fields, receipt loss, hidden Bcc, UI and existing behavior.
  No live data, actual device, delivery, hosted CI or release in this batch.

## A · Durable draft creation · C3 / R3

See the [schema 49 contract and acceptance steps](DRAFT_CREATE.md). Creation
requires an explicit sender and an enabled session. All recipient groups may
be empty. Recovery uses the original operation and digest without a draft ID.
An expired or missing receipt can leave this origin and Owner blocked. There
is no local reset or automatic retry. In the original window, Check current
draft version reads a fresh typed selection with the original sender after a
matching commit. On relaunch only the historical receipt is available. Choose
the original managed address in Mail by identity to inspect the current row.
## B · Save a confirmed source preview · C3 / R3

[B1–B4](DRAFT_CREATE.md#confirmed-source-draft--b-v1) cover an explicit
Reply all or Forward preview, text-only creation and shared A/B receipt
recovery. Only the original typed, unarchived Inbox or Sent selection
qualifies. Local edits and selected file references cannot be submitted.
Attachment management, export and delivery remain separate scopes.

## C · Existing draft attachments · C3 / R3

[C1–C4](DRAFT_ATTACHMENTS.md) cover add, rename and removal for a selected
plain-text draft on schema 50. Confirm one frozen change against the current
ordered set. A pending record blocks further attachment changes and edits to
that draft. Check only the original receipt until it confirms the operation.
Files provider behavior and Data Protection require physical-device acceptance.
Binary export and sending are separate scopes.

## D · Single-file export v4 · C3 / R3

[Single-file export](BINARY_EXPORT.md) uses the dedicated Web #80 route from an eligible ordinary Inbox or Sent detail. Each download requires explicit confirmation. Saving to Files requires another action and a fresh check of the same source. Legacy servers, ambiguous evidence, inactive addresses, stale objects and mismatched bytes stop here. This adds no rendering, batch export, mailbox edits or attachment support for search, draft or archived results. Deployment, Files providers and physical-device privacy checks remain open.
