# Native mail workflow acceptance and release scope

This increment targets daily mail navigation and selected-message workflows,
not complete Web parity. Source baseline is the merged PR #28–35 set, Apple
main 1189454279e49b41fbb2ad7aef2adc46119b104a4b0fbe0b292c7a667164a0b9,
product tree be25f3d45cbe47866d9a852a5000900b801e8dba6083e19c2878867633e05ad4.
Web contract reference:
[c655e89ef8be342c4e8fa49be99f45209bbc7076](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076).

Target: one **Internal TestFlight** candidate under the existing app record,
not a public release. The genuine internal outbound profile is used only
because the previous functional candidate already had that explicit scope;
this increment adds no send or account authority. The ordinary Release and
read-only profiles must remain distinct. Device/app-account acceptance of
this increment is pending; a simulator, injected transport or local Worker
is not a physical-device/hosted acceptance test.

| Functional requirement | Implemented source / constraints | Synthetic app or Core evidence | Actual isolated Worker evidence | Physical TestFlight of this increment |
|---|---|---|---|---|
| Normal account/password; independently reviewed HTTPS origin | Same-origin ephemeral session, explicit reviewed origin, no redirects/Access bypass; verify session; retire after logout/401 | Sign-in/address change, expiry, stale result and logout tests | Stock local native TLS lifecycles, server revocation (zero active sessions) | Pending |
| Gmail-like left mailbox drawer | iPhone/iPad temporary Inbox/Archive/Sent drawer, adaptive native reader, separate Drafts/Settings shortcuts; same-folder selection preserves scope | iPhone, iPad, mini crossover UI | Not applicable (view-only feature) | Pending |
| Internal Inbox categories | Combine server classification, subset and search. Retire stale reader and action scopes on category changes. Keep global counts independent | Synthetic mixed-source pages, cursor, stale actions, unsupported responses and 401 | Pending | Pending |
| Internal labels by identity | Select an exact catalog label, combine subsets and search, page and return within one identity | IL1–3 synthetic Owner and label binding, rename, expiry, stale and mixed folders | Pending | Pending |
| Internal Starred by identity | Open the saved domain or address count, see original folders, search and clear within scope | ISF1–3 synthetic mixed folders, stale directory, pagination, no detail or writes | Pending | Pending |
| Internal workspace Inbox search | Verify typed workspace message text, including saved recipient membership | WI1–4 sender, unread and Sent recipient presentation, synthetic owner and identity hits, directory drift, changed scope, cancellation, expiry and unread dwell | Pending | Pending |
| Internal identity search text | Explicit bounded verification within a saved address or domain | ISR1–3 synthetic scope, directory change, identity echo, stale selection, cancellation and expiry | Pending | Pending |
| Internal identity search | Apply combined fields within a saved domain or address, retain category and unread, inspect user labels and clear within scope | IS1–3 synthetic typed scope, stale directory, cursor, cancellation, legacy and expiry | Pending | Pending |
| Internal verified collections | Open full plain text from Archive, All starred and a selected label. Check the mapped identity, visible addresses, explicit read and unchanged unread state | CD1–4 synthetic only | Pending | Pending |
| Internal single restore | Review one typed eligible item, destination and account. Cancel, confirm, reconcile a lost receipt without resubmission and refresh | TR1–4 synthetic only, Web schema 46 | Pending | Pending |
| Internal loaded Trash | Combine subject, original folder and flag. Inspect list metadata without opening mail. Preserve manual paging and split-reader suspension | TF1–3 synthetic collisions, missing states, stale and invalid rows, refresh and expiry | Pending | Pending |
| Internal embedded image | Check a selected Inbox or Archive message, then choose one numbered slot. No image reads during the document step. Refuse stale or mismatched bytes. Return to plain on dismissal, background or scope change. | [I1–I4](INLINE_READING.md), synthetic only. Verify on a deployed test service and device separately. |
| Internal structured reading | Start with plain text, request formatting, inspect lists, quotes, code, tables and image descriptions. Switch messages or background the app. No image, CID or external request. | [R1–R4](OFFLINE_READING.md), synthetic only |
| Internal recoverable filing | Explicitly select 1–8 items belonging to one managed address, review a move to Trash or an Inbox category override/reset and confirm once. Check the original receipt if uncertain. Reopen Trash to restore one item. | [E4-L/P/R/T](RECOVERABLE_FILING.md), schema 52, synthetic scope only |
| Internal Sent delivery filter | Select a single recorded status with the applied search. Keep Needs attention separate. Require matching page, row and opened metadata | Synthetic status switches, paging, stale details, scope drift, unsupported responses and 401 | Pending | Pending |
| Internal inbound technical details | Expand locally for selected headers and reported authentication results. No independent verification, routing or new request | Synthetic malformed fields, recipient isolation, reset, disclosure | Pending | Pending |
| Internal mail protection | Separate explicit rule and quarantine lists. Two-way pagination and refresh, no rule change, release or body read | Synthetic cursors, empty and invalid responses, cancellation, Settings return | Pending | Pending |
| Internal delivery issue changes | Session edits, one versioned confirmation, destination check, no automatic replay or delivery retry | Synthetic receipt, race, conflict, cancellation and UI checks | Pending | Pending |
| Internal message labels | Inspect user labels on a row, open a label from a read-only inbound reader, return to the message. Keep creation available only with editing enabled after a label search | Synthetic stale selection, changed catalog, scope verification, navigation and search return | Pending | Pending |
| Internal address draft editing (DCP1–3) | Compare the exact source, preserve omitted groups including Bcc, review explicit replacements and reconcile a lost response by GET only. | Synthetic schema 48 Worker and Apple vectors, rejection, expiry, revoke and editable fixture | Pending | Pending |
| Internal Reply all and Forward (DCP4–5) | Choose one typed original. Inspect participants or an empty forward, quote choice and up to three text references. No send or transfer. | Synthetic source, thread and attachment proofs, phone and tablet candidates | Pending | Pending |
| Optional authoritative single Reply (B9-1) | Select an eligible managed Inbox source, verify optional exact capability, prepare one To (no Cc/files), then explicitly save a verified unsent draft; no send. | Local synthetic capability/preview/receipt tests; physical and deployed tests remain separate | Pending | Pending |
| Internal Organize mail (OR1–4) | Begin read-only. Review a label change or 1–8 scoped rows, cancel, explicitly confirm and refresh. Use only receipt lookup after uncertainty. | Worker vectors, atomic conflicts, session loss, protected marker, phone and tablet fixtures | Pending | Pending |
| Internal label creation | Allow session edits. Review the exact service and normalized name, cancel, then create and refresh. Hide creation in read-only sessions. Rename and deletion use the separate organizer | Synthetic origins, concurrent catalog changes, rejected and ambiguous receipt, session expiry and UI round trip | Pending | Pending |
| Internal Owner AI overview | Open Settings, check saved AI switches, provider counts, strategy and input limit, refresh, return to Mail. No provider identifiers, model execution or edits | Synthetic configuration variants, role denial, privacy, retirement and UI refresh | Pending | Pending |
| Internal Owner MCP audit | Inspect aggregate grant counts and configured scopes, page through activity counts, refresh and return to Mail. No client names, request details, endpoints, secrets or permission controls | Synthetic Owner denial, stale 401, redaction, same-second pagination, invalid responses and UI refresh | Pending | Pending |
| Internal saved sender details | Open an active address under Routing status, check the saved name, default and update time, explicitly reveal the plain-text signature and close | SD1–3 synthetic scope, hidden content, drift, late response and 401. No live identity or send checks. | Pending | Pending |
| Internal saved routing status | Open Settings, inspect saved domain and address states, filter deleted entries, search locally and reload saved data. No provider probes or routing changes | Synthetic directory, strict enums and flags, cancellation and 401, local search and saved-status refresh | Pending | Pending |
| Internal delivery statistics | Open Settings for Owner-wide active Sent groups. Refresh explicitly. Keep the stale subset separate from totals and pending issues | Synthetic counts, invalid combinations, late responses, expiry and Settings refresh | Pending | Pending |
| Internal delivery issues | Explicit owner-wide pending or history, type filter and pagination. Browsing does not change state | Synthetic issue pages, cancelled 401, preserved Inbox | Pending | Pending |
| Internal loaded conversations | Group linked Inbox or Archive rows, expand, open an individual message, collapse and restore order | Synthetic loaded counts, paging, duplicate IDs, search and identity isolation, stale scope and no disclosure fetch | Pending | Pending |
| Internal draft recipients | Open a saved draft, inspect To and Cc, reveal and hide Bcc, return and reopen. Keep literal body for incomplete metadata | Synthetic active-only scope, ambiguity, accessibility tree, stale response, expiry and reopening | Pending | Pending |
| Internal draft text update | Enable session edits, preview, check availability, cancel or confirm, reconcile an uncertain result by lookup only | DT1–4 synthetic typed GET, narrow PATCH, receipt, conflict and expiry | Pending | Pending |
| Internal local draft changes | Stage a supported subject and body, review retained headers, return to editing or discard. Staging alone never saves | DS1–3 synthetic scope, exact encoder, immutable preview, unsupported data, Bcc and discard | Pending | Pending |
| Internal draft conflict check | Compare a local preview with the current draft and check the saved sender on a match. No submission | DC1–3 synthetic version, sender, races, cancellation and recovery | Pending | Pending |
| Internal active draft versions | Explicitly check an unfiltered draft, inspect a newer reading and return to the opened view without saving | DV1–3 synthetic Owner, tuple, late response, expiry, ambiguity, Bcc and legacy cases | Pending | Pending |
| Internal draft search proof | Select a draft hit and explicitly verify plain text, return to the search or retain the summary | DSR1–3 synthetic typed scope, expiry, no hidden fields or editor, no fallback | Pending | Pending |
| Internal active draft search | Only submitted structured fields and optional Starred, refresh and page within that scope. No edit or send | Query echoes, star changes, dismissal and reader return | Pending | Pending |
| Internal Mail layout | ML1–3. Toggle compact rows, widen the iPad list and switch a selected reader between panes and full width. Check accessible values, retained selection, no repeat fetch and no hidden read | Synthetic geometry and native Settings tests | Local presentation only | Pending |
| Internal verified Inbox text | IF1–3. Open an unsearched active Inbox message. Check one .txt, cancel and recheck, confirm, read literal text and hide. Verify tamper and unavailable states | Synthetic reader, scope, directory, pin, lifecycle and byte checks | Local #72 Worker, D1 and R2 with injected session. Includes archive at both stages, disabled routing, changed object and wrong Owner. No deployment | Pending |
| Internal verified Sent text | Check a supported text file, cancel or separately download and verify, then hide it | AV1–3 synthetic v2, byte bounds, pin, digest, stale selection and expiry | Pending | Pending |
| Internal Sent attachment review | On an eligible Sent row show plain text, then review and hide reported file details. Review alone never downloads | P4-S scope, limits, malformed metadata, literal names, digest checks with synthetic bytes, dismissal and no file request | Pending | Pending |
| Internal Sent timeline | Explicitly review reported events on typed unsearched Sent details. Reopen without prior results | E1–3 synthetic scope, timing, malformed/oversized projections, privacy, 401, stale selection and legacy coverage | Pending | Pending |
| Internal active search paging | Verify one Inbox or Sent hit across up to three active pages, retain summaries on conflict | AP1–3 synthetic cursor scope, ordering, expiry, late results and page cap | Pending | Pending |
| Internal inbound search result | Select an Inbox hit, verify and read text, dismiss and return to the unread row | AI1–3 isolated Web responses, filter, recipient, proof expiry, unavailable service, no fallback or dwell | Pending | Pending |
| Internal Sent search result | Review Sent search headers locally, explicitly check current membership and read plain text or retain the summary | AS1–3 and SS1–3 synthetic query and identity scope, 503, expiry, stale rows, 401, no fallback or automatic read | Pending | Pending |
| Internal typed Sent text | Open unsearched typed Sent details and request plain text. Dismiss and reopen. Legacy metadata stays available | ST1–3 synthetic typed scope, pagination, exact text, stale selection, 401 and no fallback | Pending | Pending |
| Internal active Sent metadata | Only the exact selected row, recorded status and explicit Bcc reveal. No automatic body or submission | Scoped GETs, wrong rows, late replies, 401, reopen with Bcc hidden | Pending | Pending |
| Inbox/Archive list, Sent summaries, pagination and search | Current folder/filter/query/cursor; no Sent body in genuine profile; unsupported filters fail without broadening | Scoped list, row, cursor and query fixtures | Stock local list/filter/read-only lifecycle | Pending |
| Owner-wide unread badge | Dedicated exact HTTPS GET; explicit null identity scope, counts independent of search/page; hide invalid/unavailable; only Inbox badge; no cache | Count mismatch/zero/unsupported, cancellation/newer generation, stale 401/logout; iPhone/iPad drawer value | Actual Worker metrics and independent count through field searches | Pending |
| Selected inbound automatic mark-read | Default-on dwell preference only after explicit session mailbox edit opt-in; two seconds of active accepted detail; cancel before dispatch; no automatic retry; manual unread after confirmed read; uncertainty requires fresh list | Synthetic off/on, same body, confirmed manual unread and badge; scope/cancellation tests | Existing single selected read/unread endpoint acceptance; dwell timing is app-fixture evidence, not Worker UI evidence | Pending |
| Single-message Read/Unread, Star/Unstar, Archive | Existing internal edit scope; current owned inbound selection; explicit actions | Synthetic exact selection/receipt/token and account gates | Prior pinned Worker actual selected operations; current combined archive/restore fixture | Pending |
| Move one archived message to Inbox | Only explicit current owned inbound Archive row; exact selected scope and strict explicit null archivedAt + movement + unchanged read/star; uncertain result requires fresh read, no auto-repeat | Invalid receipt, opt-in, stale token and unaffected row; iPhone and zh-Hans iPad action UI | Stock pinned local TLS two-row restored target, other row stayed archived, stale 404, zero active sessions | Pending |
| Native From/To/Subject search | One escaped quoted literal using existing Web q parameter or All fields raw grammar; completed UTF16<=200; draft selector vs applied query; no automatic broad fallback | Quote/backslash/colon/plus, Unicode and bounds; iPhone/iPad submit/clear | Actual stock subject and sender field queries through client; To construction tested synthetically | Pending |
| Bounded To/Cc and delivered recipient metadata | Existing owned detail, server-provided canonical To/Cc (To may fall back to parsed envelope on Web), not guaranteed original MIME header; summary fallback labelled; separate Delivered to; malformed optional data omitted | 32-per-list cap, unsafe address/name handling, stale selection/expiry/session clear; iPhone/iPad distinct fields | Actual stock canonical To/Cc and envelope detail | Pending |
| Plain inbound body, attachment metadata | Body text only; filename/size and omitted hint; no download/HTML/tracking fetch | Native reader, local attachment metadata and scope regressions | Actual stock body and attachment metadata, no additional download/track request | Pending |
| [A · Create a plain-text draft](DRAFT_CREATE.md) | Explicit sender, frozen review, single create, protected pending record, historical receipt and separate current version check | Synthetic transport, relaunch, stale scope, multiwindow, fixture UI | Schema 49 local Worker with synthetic login | Pending |
| [B · Save source preview](DRAFT_CREATE.md#confirmed-source-draft--b-v1) | Confirm unchanged text-only Reply all or Forward, check uncertain receipt without repeating, reselect by original identity | B1–4 synthetic scope, framing, shared ledger and UI | Schema 49 and 50 loopback Worker with synthetic login | Pending |
| [C · Draft attachments](DRAFT_ATTACHMENTS.md) | Select one file, rename or remove by ID, confirm once and reconcile by receipt | C1–4 framing, snapshot, locks, synthetic iPhone/iPad | Schema 50 loopback Worker, D1 and R2 | Physical Files provider and protection pending |
| [D · Verified single-file export](BINARY_EXPORT.md) | Use active Inbox and Sent fixtures. Inspect metadata before consent, download once and save separately. | D1–4 pins, altered bytes, invalid names, stale callbacks and cleanup | Schema 50 loopback Worker, D1 and R2 | Physical Files cancellation, destination ownership, lock screen and background behavior pending |
| Historical draft fixture | Previous inline save and version conflict exercised only by the synthetic fixture | Existing fixture conflict/401 text retention | Prior isolated draft create/update conflict contract; not a live service test | Pending |
| Existing limited manual compose/reply | One recipient, plain text, explicit confirmation with authoritative From and frozen content, durable uncertainty interlock; no new send scope | Existing feature Core and fixture gates; no real delivery | Prior isolated fake-delivery Worker acceptance only; not re-executed against a hosted service | Pending |
| Appearance, accessibility and state isolation | System/Light/Dark setting, iPhone bottom/iPad top native tabs, split reader, bounded metadata/search, no stored body | App fixture regressions, max Dynamic Type on a dedicated simulator; independent source review | Not applicable to UI-only presentation; auth/state covered by native local TLS | Pending |

## Explicit exclusions and later roadmap

- The original acceptance run below did not establish the full server drafts list, multi-recipient composer, CC/BCC sending,
  Reply All, attachment upload/download, HTML/full MIME rendering, Sent body
  attribution, push notifications, labels and cross-folder starred view,
  trash/restore/permanent delete, bulk/thread mutation, identity/address
  management, admin/AI/automation or unrelated settings. See the individual feature rows for later scoped work.
- No hosted server deployment, production configuration, real mailbox data, real credentials,
  external sender, customer data, provider, or API rights were used in this
  increment. The local Web Worker used pinned source, a disposable
  loopback-only HTTPS cert, new synthetic local D1/R2, demo provider, disabled
  cron and external notifications. Every run was stopped and disposed; the
  previous Web checkout and production/PRE settings were not changed.
- The release gate is an exact reviewed source/artifact and an existing
  signing profile and internal-only tester audience. No public/external
  rollout; physical acceptance, hosted owner policy and edge availability
  remain separate checks.

## Exact integrated QA checkpoint

Local Mac, Xcode 27.3 (27C47); simulator runtime 27.3. The feature tree above
was verified equal to merged main; documentation below changes no product
code. Ordinary Swift package **87/87**, genuine self-hosted internal feature
+ outbound flags **101/101**, Python release/preflight unit checks **14/14**.
Both real unsigned Release profiles (`InternalOutbound` and
`SelfHostedInternal`) built and passed their private-host denylist and release
profile/privacy manifest gates. No signed artifact or upload is implied by
these gates.

| Exact integrated simulator regression | Result |
|---|---|
| iPhone configured address/login/read/change instance; stale mail isolation | 1/1, 95.679 s |
| iPhone drawer/workspace scope + shortcut navigation | 1/1, 51.110 s |
| iPhone maximum Dynamic Type mailbox/read layout | 1/1, 37.582 s |
| iPad native drawer/workspace scope | 1/1, 61.237 s |
| iPad mini compact/regular crossover retains selected reader | 1/1, 66.965 s |
| Genuine feature fixture: dwell read/manual unread + authoritative badge | 1/1, 52.571 s |
| Genuine feature fixture: draft 401 retains text until explicit discard | 1/1, 53.445 s |
| iPad selected synthetic triage/restore, flags preserved | 1/1, 61.792 s |

The Dynamic Type test's first invocation correctly failed its fixture
precondition because the dedicated simulator was at standard size. It passed
on independent rerun at maximum accessibility size; the simulator was returned
to its prior size. No app source change was needed. Reported durations are
XCUI wall-clock test times, not app performance measurements.

Earlier exact feature-batch UI checks on the same product increment: drawer
(iPhone/iPad), field-search (25.941 s/25.628 s), recipient metadata
(23.987 s/24.092 s), and restore iPhone/zh-Hans iPad
(55.412 s/48.465 s). Each was 1/1. Actual fresh stock isolated Web TLS tests
returned 1/1 for owner metrics (0.441 s), archive restore (0.525 s), field
search/read-only (0.462 s), and canonical recipient metadata/lifecycle
(0.471 s). Real fixture sessions were revoked and test storage/certificates
removed. No production or hosted service, actual mail delivery, physical
hardware, or external tester was tested. No user acceptance is asserted for
this release candidate; TestFlight physical acceptance is explicitly pending.

### B9-2 · Ordinary Inbox and historical Reply

Source/synthetic-only: verify normal and historical recipient proof, bound ordinary
reader source/recipient/address/date/Message-ID, stale scopes, revoked consent,
malformed response, old servers, changed historical proof, and explicit unsent
creation/recovery. Ordinary reader and compact preparation are not delivery
acceptance. Real PRE and provider sending remain separate gates.

### B9-3 · Unified editable draft

Source/synthetic only: one explicit creation, same-window exact receipt and
strict live selection, reusing the common editable draft form and explicit
patch. No adopted editor for an unknown or prior receipt or mismatched snapshot;
no automatic create/save/send. Forward-only volatile original source evidence
is for a later separately verified file-copy flow, not a copy offer. Verify
actual synthetic New/Reply/Forward editor transitions, stale/revoked state,
Bcc privacy, two distinct explicit saves in the same editor, confirmed but
unmatched readback, patch receipt and device UI. Deployment, selected
attachment copy and provider delivery remain outside this acceptance.
