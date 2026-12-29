# FlareMail-Apple Design

**Status:** Owner-approved native UI/UX direction (2026-12-23); semantic palette, adaptive workspace navigation and native mailbox list hierarchy and dedicated scoped reader navigation in staged implementation, not visually accepted. Owner-reported functional acceptance of the latest TestFlight build on 2026-12-23. Preserve its behavior. See [iteration scope and acceptance](docs/UI_UX_REDESIGN.md).

## Native instance workspace (2026-12-29)

See [instance workspace contract](docs/INSTANCE_WORKSPACE.md). The online
entry point is a library of saved connections: simple cards for distinct
server and username tuples, with explicit Connect and independent local
management. Use a single authenticated session per workspace; returning to
Connections clears that session and does not delete server mail. A card
is never an online status indicator. In Mail, the compact inline title
shows the current folder, the exact server and account remain accessible,
and search is collapsed until requested. The normal-size scope toolbar is
intrinsic-height and separate from the message list; the list uses the
remaining viewport. In regular iPad's split workspace the folder and
account share one content heading, avoiding a separate principal-title
line below the system toolbar. At accessibility sizes scope controls
and expanded search participate in the scrollable list, so long fields
never pin a full-height panel above messages. Subset and category are compact menus;
existing explicit search and review semantics remain unchanged.
The default Home Screen icon is light, with a separate transparent dark
variant of the approved mark selected by the OS. In-app appearance and
language follow the system unless the user selects a local theme or
per-app language. This is not a new provider integration.

## Native composition continuity (2026-12-29)

The Mail toolbar uses a native compose affordance when the current session
permits changes. New mail and verified reply/forward preparation flow into
the same editable draft once the exact explicitly created draft is verified.
The user keeps context rather than finding the draft in a separate diagnostic
browser. Actual edits still require review and explicit save; a confirmed own save with
a matching fresh draft readback updates the baseline without leaving the
composer. Show meaningful
recipient, subject/body and saved/unsent state; put technical source and receipt
identifiers behind disclosure. Do not reveal stored blind recipients, create a
second draft on adoption or send automatically. If fresh verification fails,
retain a clear receipt and allow manual selection from Drafts. See the
[unified editable draft contract](docs/DRAFT_CREATE.md#unified-editable-draft-after-creation--b9-3).

## 1. Quiet Precision

FlareMail is a personal self-hosted mail workspace, not a dashboard or Web wrapper. Its promise is *find it, understand it, act on it, move on*. Premium through restraint: strong typography, purposeful whitespace, stable alignment, crisp dividers, one primary action per view. No decorative dashboard cards, gratuitous gradients, nested chrome or competing shadows. Elegant through hierarchy: content first; progressive disclosure for advanced controls. Smooth through continuity: preserve the user's place during refresh, pagination, navigation, resizing and tab switching. Native first: SwiftUI controls and platform conventions, FlareMail's own brand, not an Apple Mail/Gmail clone. Web parity means semantics, not identical layout. Trust is part of design: explicit identity, actionable state and safe confirmation.

References: [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/), [tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars), [materials](https://developer.apple.com/design/human-interface-guidelines/materials), [typography](https://developer.apple.com/design/human-interface-guidelines/typography), [motion](https://developer.apple.com/design/human-interface-guidelines/motion), [accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility). Pinned Web [design principles](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/DESIGN.md) and [tokens](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/src/app.css) establish shared identity; native controls and hierarchy are independently designed.

## 2. Visual language

One adaptive semantic palette (Asset Catalog or equivalent Swift token layer), one source of truth. System appearance by default; the local System / Light / Dark preference may override it. The preference belongs only to this app, is independent of account/session state, and is never sent to the mail server. Prefer system colors for native controls; below are reference solid values for custom content, not substitutes for system material.

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| Canvas | #F6F8FC | #1D1D1D | Background |
| Surface | #FFFFFF | #252525 | List, reader, forms |
| Subtle surface | #F2F6FC | #2D2D2D | Grouped supporting content |
| Selected surface | #D3E3FD | #17345F | Active row |
| Primary text | #1F1F1F | #F4F4F5 | Subject/sender/body |
| Secondary text | #444746 | #D4D4D8 | Metadata |
| Muted text | #5D6978 | #A1A1AA | Snippet/time |
| Action | #0B57D0 | #7AB5FF | Active controls/links |
| On action | #FFFFFF | #111827 | Filled button label |
| Brand | #F48120 | #FF9A45 | Restrained flare decoration |
| Star / strong brand | #B54300 | #FF9A45 | Starred state with symbol and spoken state |
| Success | #0B7A53 | #58C79B | Confirmed outcome |
| Warning | #945400 | #F1B85B | Pending/attention |
| Danger | #B42318 | #FF8A80 | Destructive/error |

Reference solid text-on-Surface (#FFFFFF/#252525) pairs meet at least 4.5:1 except decorative light orange (2.62:1 on white), which must never be used alone for actionable text/icons/state. Action on surface 6.39:1/7.21:1; strong brand 5.57:1/7.27:1; selected action 4.92:1/5.84:1; on-action 6.39:1/8.35:1. Additional backgrounds must be checked individually. On a selected light row, use secondary text #444746 instead of muted #5D6978 for metadata; strong-brand #B54300 and success #0B7A53 may be essential non-text indicators (with a spoken and visible state label), but not ordinary text there. Select an alternate high-contrast semantic text color as needed. Target WCAG 2.1 AA minimum 4.5:1 ordinary text, 3:1 large text and essential non-text indicators. Measure actual rendered pair including opacity, glass, selected/focused states and Increased Contrast; no compliance claim from table alone. Use redundant text, symbols and state. Preserve owner-approved [FlareMail mark](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/design-concepts/flaremail-logo/README.md) and graphite wordmark. No new brand asset adopted. Avoid repeating brand chrome in mailbox.

### Type, spacing and surfaces

System SF and CJK fallbacks; Dynamic Type text styles. Reference default sizes, never fixed: large workspace title 34pt semibold; reader subject 22pt semibold; primary sender/body 17pt; snippet/row subject 15pt (medium/semibold if unread); caption/timestamp 12–13pt. Rhythm 4/8/12/16/24/32pt; compact horizontal gutter 16pt, regular 24pt; list row insets 16pt, vertical 10–12pt, preferred height 76–92pt at default size (content-driven, reflow at accessibility sizes). Min 44×44pt hit region including icon-only actions; familiar SF Symbols, consistent optical weight and localized names. No card per mail; restrained hairline separators; 12–16pt continuous radius for bounded content, 20–24pt large custom panels only where necessary; prefer system radius on controls/sheets. Shadows reserved for overlays. Keep exact address accessible and reader width comfortable.

### Materials and motion

Use standard TabView, NavigationStack, toolbar, menus, sheets, List first. iOS/iPadOS 26+ compatible SDK: real native Liquid Glass on navigation or small action groups only. Custom glass is exceptional; regular variant for legibility; shared GlassEffectContainer where multiple custom glass controls genuinely need to morph. Never blanket-blur mailbox, body, content rows or forms; no static faux glass, nested glass, or custom background hiding native glass/scroll edge. [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass) and [custom SwiftUI glass](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views).

Retain iOS/iPadOS 18 deployment: availability-gated newer APIs; older native tabs/toolbars, semantic solid backgrounds or standard Material. Respect Reduce Transparency, Increase Contrast, and Reduce Motion; more opaque background when required. Native transitions first; optional local emphasis 120–180ms, contextual transition 200–280ms. No delayed taps, perpetual decorative pulses, animated list reflow or redundant haptics. Reduced Motion: immediate change or minimal opacity rather than spring/parallax. Motion communicates real state; not delivery success before confirmation.

## 3. Information architecture

Three stable destinations: **Mail, Drafts, Settings**. Mail contains Inbox/Archive/Sent and contextual filters; Unread/Starred are existing filters, not duplicated tabs. Search is contextual; compose is an action, not a destination. Retain current synthetic demo access with obvious demo labels. Admin, AI, other providers and unavailable capabilities not added in this iteration. Keep native semantics, not a feature-count dashboard.

- iPhone: native bottom tabs with labels, per-destination state. Mail title, folder, exact instance/identity scope where available, search and compose. Row pushes full-screen reader. A leading Mail toolbar button opens a dismissible, left-aligned Inbox/Archive/Sent drawer. Keep the active folder heading and contextual filters in the list, not a second folder selector. Drafts stays a workspace tab. The internal feature profile presents an explicit read-only server draft browser, separate from the write-gated editor. Draft search uses structured fields and an optional Starred filter. Keep the applied criteria visible on the results page and restore them after reading. Keep the internal Inbox category menu visible beside the search controls. Support Unread and Starred within the current category. Give Security the same neutral styling as every other category. Use a menu for the internal Sent filter on both phone and tablet. Keep the current delivery status visible and separate from Needs attention. Technical details appears collapsed below the accepted inbound message. Present reported authentication results in neutral text with an explicit warning. Avoid trust badges or actions derived from these fields. Settings offers separate read-only sheets for blocked addresses and held mail. Show the unverified sender warning, distinct dates and two-way page controls. Refresh returns to the latest page. Show the first user label and a count of additional labels in internal mailbox rows. List all names in the accessibility value. Let a reader expand Message labels to open the matching collection. Keep the reader in place on dismissal. In the internal Labels catalog, show New label only with session edits enabled and a valid catalog below the limit. Review the service address and normalized name together. Keep submission feedback inline. Require refresh after rejection or uncertainty. Keep the Owner AI overview read-only, with saved switches and provider counts separated from live availability. MCP access and activity in internal Settings shows Owner-only aggregate counts. Separate configured read scopes and grant counts from activity on the current page. Hide client names, request IDs and individual actions. Clear the audit on inactivity and require an explicit refresh to resume. Settings also offers Routing status. Separate saved domains and addresses with a segmented control, local search and state filters. Keep deleted addresses outside the default current list. Describe configuration as a saved snapshot and show the receipt time. Never imply a live check or permission to send. Settings links to a read-only Delivery statistics view. Show grouped counts across all identities, their local receipt time and explicit refresh. Distinguish missing data from zero and explain the overlapping stale subset. Delivery issues opens a separate sheet from the internal drawer. Browsing is read-only by default. With session edits enabled, show a single action beside each eligible issue. Confirm the issue and explain the destination check. Distinguish observed state, conflict, accepted but unverified and uncertain outcomes. A segmented control switches between pending and historical issues. A type menu filters the rows while the timestamped pending total covers all types. The internal feature drawer offers a separate read-only Trash sheet, preserving the current Mail scope. Its rows are summaries without actions. In All starred and Labels, offer Read plain text only when the selected row supports verified retrieval. Preserve its subject, folder, date and selected label in the reader. Back returns to the loaded collection. Mail by identity opens a read-only sheet from the same drawer. Inbox, unread, Archive, Sent and Drafts counts lead to scoped summaries. Keep the selected domain or address visible above the scrolling list and verified plain text. Back from an inbound message or active draft restores the scoped pages and category. Provide a return to counts and then to the catalog. This selection has no effect on the Mail list, global badge or sender. A visually separate drawer group links to Drafts and Settings without duplicating folder identity. Reader and composer have clear back/dismiss and primary permitted action; no redundant global controls covering content.
- iPad regular: native top tabs, no permanent navigation sidebar; the same temporary folder drawer overlays rather than resizes the workspace. Optional contextual message-list/reader split (content, not global navigation); list approximately 300–360pt, reader comfortable 600–720pt where feasible, flexible proportions. Intentional no-selection reader placeholder.
- iPad portrait/narrow multiwindow: top tabs if labels and hit regions fit; otherwise native compact tabs and single content pane. No permanent sidebar. At accessibility Dynamic Type sizes, prefer a full-width Mail list and native push reader even on regular iPad; retain global tabs and the same scoped reader route. Preserve folder/filter/identity/query/selection/scroll anchor/draft when rotating, resizing, opening keyboard, switching tabs and restoring view. Verify actual OS layouts instead of assuming platform behavior.

## 4. Screen and interaction contracts

| Surface | Content order and behavior |
| --- | --- |
| Mail | Folder and identity scope, search/filter, sender or recipient/time, subject, preview, unread/star, attachment metadata where supported. Native refresh; stable row identity and no jump after paging. Menu/swipe expose equivalent permitted actions; bind existing mutations to visible scope/selection. |
| Reader | Subject, verified From/To/delivered envelope and time, expandable metadata, selectable plain text, supported attachment metadata. In the internal feature reader, offer native formatted text only on demand for eligible incoming mail. Show a return to plain text and explain that images and links are disabled. Back restores exact prior row and scroll anchor. In the internal feature profile, an eligible Sent row opens a read-only sheet with address groups, date, recorded delivery status and attempts. Reveal Bcc only on request and hide it again on dismissal or inactivity. On eligible typed Sent details, offer an explicit plain-text read with distinct empty and unavailable states. For search results, identify recipients and status as a snapshot from this search. Use Verify and read text only for current managed senders. Explain the limit of 120 active matches and the server requirement before the tap. Keep unavailable or ambiguous hits summary-only and offer search guidance. Inbox search uses a separate read-only sheet. Show the summary before explicit verification and leave unread status unchanged even with session edits enabled. Keep ordinary reader and reply controls out of the sheet. Timeline and Sent attachment controls require unsearched Sent. Keep the delivery timeline behind its own explicit button, with localized events and separate empty and unavailable states. Offer a separate disclosure for validated Sent attachment metadata after opening plain text. Show literal names and label digests as server-reported. No file action or automatic preview. Clear text, metadata and events on inactivity and dismissal. Other profiles retain their existing read capabilities. No inferred body or automatic remote content. |
| Search | Native field, explicit supported scope and clear/cancel, authoritative count only when available. Latest request wins; clear restores normal context. The Advanced search form combines literal fields, attachment status and UTC date bounds. Keep pending edits separate from the applied query, collapse on submission and support editing or clearing. No fake search history/operators. |
| Drafts/compose | Draft state and safe recovery; authorized From (never silently swapped), reviewed recipients, subject and body, primary action only when capability permits. Preserve editor focus/unsent edits/sender as keyboard/window change; existing retention and limits fixed. Draft-only state cannot imply send. Existing explicit confirmation, freeze and no ambiguous replay remain. |
| Setup/settings | Exact HTTPS origin and existing credential flow, appearance, privacy, About, grouped diagnostics. No secret/raw token/real mail in diagnostics. Sign-out, expiry and instance changes retain existing cleanup. |

Gestures must have visible menu/button equivalents; no new destructive full-swipe or invented Undo/automatic replay. The original UI redesign alone grants no new capabilities. P3-M below covers new-message recipients only. Reply All, active HTML, downloadable attachments, admin, AI, other providers and macOS remain separate.

## 5. States, privacy and quality

Distinct loading, ready, empty, no results, refresh, pagination, read error, partial failure, offline, forbidden, expired auth, pending mutation, accepted receipt and uncertain mutation. Keep only same-scope permitted transient content while refreshing; no newly persistent cache. Clear protected state on sign-out/instance changes as required by current implementation. Safe read retry; never replay ambiguous writes. Show accepted receipt versus uncertainty, not optimistic delivery. Preserve [Architecture](docs/ARCHITECTURE.md) and [AGENTS](AGENTS.md) security invariants. Synthetic examples only; no screenshots/logs of real mail, credentials, or private data.

English/Simplified Chinese through String Catalogs; Dynamic Type incl. accessibility sizes, VoiceOver logical order/state/actions, iPad keyboard navigation/focus, rotation/multitasking/safe areas, legibility in both appearances, Reduce Motion/Transparency and Increase Contrast. Long labels/addresses reflow without hiding primary actions. Separate local package, simulator, real-device, profiling and owner visual acceptance; no shipped claim until evidence exists. See [iteration acceptance](docs/UI_UX_REDESIGN.md).

## Selected archived message

In the internal feature profile, use the existing Message actions button
on the Archive row and in its reader. Show the server and subject before
the user chooses the opposite read or star state, Move to Inbox, or Cancel.
Keep the current folder, filter and query. Never auto-read archived mail.
An uncertain change leaves Refresh mailbox as the only action until a
fresh page arrives. Do not apply speculative flag or badge changes.

## Message labels

Offer Change labels alongside existing actions for an eligible inbound row
with session edits enabled. Use the same sheet on iPhone and iPad. Preserve
the reader on cancellation and suspend automatic read while presenting it.
Show the full label name and the available direction in words. Confirm one
link change with server, sender and subject visible. After submission return
to the scoped list and show the verified or uncertain outcome. Never expose
label deletion, message deletion or bulk editing through this sheet.

## Collection search

Show Search and filter inside All starred and a selected label. Keep
the label title and active criteria visible above the results. Typing or
changing a draft filter does not submit it. Search applies the draft,
Cancel discards it and Clear search resets only the current collection.
The underlying mailbox and selected message remain independent. Preserve
the verified results when returning from the collection text reader.

## P3-M · New-message recipient review

Only the separate internal outbound profile supports explicit new-message
To, Cc and Bcc. Keep these groups separate in editing and final review.
Show every normalized address on its own line without truncation. Reject
duplicate and invalid entries before review. Preserve the draft on Back.
The final Send action remains separate. No Bcc in the recovery copy, inbound
reader, search, automatic reply or local ledger. Keep the verified reply target fixed.
The active draft browser groups saved To and Cc addresses above the body.
Conceal Bcc on each opening and on inactivity. Only an explicit reveal in the
current detail adds blind copies to the visual and accessibility trees.
Keep unavailable metadata distinct from an empty group.
For eligible unfiltered drafts, show the update time from the server
and an explicit version check. Keep showing the opened version until the
reader switches. Label both views, hide Bcc on each switch and offer a local
return without writing to the server.
Offer Edit locally only on supported plain-text snapshots. Show the volatile
scope before input. Keep sender, recipients and threading read-only. Preview
the frozen text with Bcc concealed again. Confirm discard when dirty. Hide
the local form on inactivity, retain its text only while the same opening
remains valid and clear it on dismissal. No submit action.
Keep Check for conflicts beside the frozen preview. Explain the two reads
and compare the subject and body separately without exposing the newer
text. Clear the result when leaving the preview or becoming inactive.

### Loaded conversations

The internal Inbox and Archive start in message order. Offer grouping only
when linked rows are visible. Use a separate disclosure with the newest
visible subject and loaded message and unread counts. Keep each original
row and its own actions when expanded. Group controls have no mail actions.
Changing scope restores the flat list.

### Search by saved identity

Keep the domain or address, folder and Inbox category visible while editing
criteria. Apply explicitly. Put the active query and Clear search above
results. Show verified user labels as secondary text with a tag symbol.
Search summaries offer no body or mutation controls. Clear only the query.

### Loaded Trash

Keep subject, original folder and deletion time easy to scan. Filter only
loaded items and distinguish no matches from empty Trash. Keep paging
available even with zero matches. Show one item's recorded kind, timestamps
and flags inline. Refresh or changing a filter collapses details. Leave
the main reader and its read delay suspended until dismissal.

### Saved sender details

Under Settings → Routing status → Addresses, keep one disclosure under the
selected active address. Stack the saved fields vertically and wrap literal
text at large sizes. Keep the signature out of the accessibility tree until
revealed. Clear it when leaving the active view. A saved default flag describes
the directory and cannot select a From address or grant permission to send.

### Active draft text save

Keep the local preview and its conflict check independent. Place the optional
server review beside the frozen preview. Name the instance and original draft
at confirmation. Keep Bcc hidden. Distinguish historical commit, conflict and
unknown outcome. Offer a receipt lookup only after uncertainty. Never suggest
retrying or imply a message was sent.

### Internal Inbox text attachments

Keep each file check beside its summary in an unsearched Inbox message. Only one file may be active. Show the expected size and digest before a separate download decision. Keep verified text literal and private, with a visible hide action. Clear on inactivity, navigation or expiry. Keep Archive and search results outside this path.

### Verified Sent text attachments

Keep file metadata visible when the user checks an eligible file. Offer one
download decision at a time, directly below its name, size and expected hash.
Show verified UTF-8 text literally with an explicit hide control. Never show
partial contents, launch a viewer or infer that integrity makes text trusted.

### Server draft search results

Open an individual result as a summary with its subject and date. Explain
the verification limit before offering Verify and read text. Keep verified
text literal and private. Preserve the applied criteria on Back. Unavailable
results retain their summary and a suggestion to refine the search. Keep
recipient, editor, save and send controls out of this route.

### Search results by identity

Keep the chosen identity and folder visible while reading. On supported
results, offer Verify and read text beside the summary. Explain the limit
once per list. Preserve the submitted search when returning. Show only a
summary and recovery guidance if the verification fails.

### Workspace Inbox search

Use the existing search summary and explicit verification button for a
workspace message. Explain the saved recipient check before it runs in
Owner-wide search. Preserve the submitted search and unread state on
dismissal. Leave unverified rows at their summaries.
Show the sender and unread state for Inbox rows from either storage
source, including archived Inbox rows. Sent rows show the recipient.
Use the same direction for the accessibility value.

### Starred by identity

Link the Starred count for a saved identity with a verified Owner. Keep
the selected name and Starred title visible. Show the original folder on
each row with the subject, time, unread state and label names. Explain
that this list contains summaries. Keep search and clear inside the same
identity. Leave the Owner-wide All starred destination separate.

### Labels by identity

Open Labels from the counts toolbar so existing rows stay in place. The catalog
belongs to the Owner. Keep the identity and selected label visible when
browsing summaries or editing search fields. Show the origin folder and
the current subset. Clear search keeps the subset. Back returns to labels
and then to counts. Keep mutation controls out of this browser.

### Device Mail swipe actions

Use native List swipe actions, with independent physical right/left choices (including mirrored layouts). Right reveals Mark as read and left Archive by default. Do not toggle flags implicitly, make destructive full-swipe commitments, invent unsupported actions, or trigger auto-read by a swipe. Use the current row, connection, folder, filter, search and page token before offering an action and again at confirmation. The existing ellipsis action menu stays available for VoiceOver and users who cannot swipe. A row activates only on a native tap, accessibility activation or keyboard Return/Space; horizontal dragging on an unavailable edge must not open an unread message or accidentally trigger delayed auto-read. Settings choices are device-local and non-authorizing; restore defaults explicitly. No extra fixed space in the compact header or row.

Reply all and Forward shortcuts reuse the existing verified Mail by identity source and draft preparation, selecting the requested mode, without automatically previewing, saving or sending. They require compatible authoritative identity provenance; the ordinary Inbox summary is insufficient and cannot be promoted into a composition source. Follow-up: validate a typed Owner-wide composition selection against a current managed identity and server contract before adding reply/forward shortcuts to that list; never synthesize an identity source or enable outbound sending merely to support swipes.

### Session Mail layout

Keep the existing automatic layout by default. In internal Settings let readers
hide Mail list snippets, including their spoken summaries. Keep sender, flags,
subject, labels and at least 44 pt targets. On iPad offer full-width reading
or side-by-side reading with automatic, narrow or wide list widths. Leave at
least 400 pt for the reader. Narrow windows and accessibility sizes take
precedence. Retain a single scoped reader route. Reset choices on sign-out.

### Single restore

Inside Trash, keep eligible items separate from loaded summaries. Review
one identity, subject, deletion time, kind, ID and destination in place.
Keep the underlying reader suspended throughout. Show a dedicated receipt
check after interruption. Never offer resubmission as a recovery action.

### Verified collection reader

Offer Full messages only from unfiltered Archive, All starred and a selected
label. Present the eligible list separately. Show the collection, any identity
filter, original folder, unread state and managed address. A tap opens one
read-only message with visible headers and complete plain text. Back retains
the list. Keep the ordinary split reader suspended until dismissal.

### Organize mail

Use a separate drawer sheet. Keep the chosen managed address and folder visible.
Select rows individually with checkmarks and a count. Show current states and
the exact requested change in a separate confirmation step. Label deletion
must explain the effect on every link and preservation of messages. Keep
uncertain results visible with a receipt lookup as the only recovery action.

### Draft composition

Mail by identity keeps its list behind a separate sheet for one explicit
selection. Editing and review are separate steps. Identify the exact service
and sender and explain omitted fields. Keep Bcc untouched unless explicitly
cleared or replaced. Never prefill Bcc. Local reply and forward candidates
have no send or save control. Show file references as metadata only.

## Verified file export

Keep the review action beside a single attachment. Show the full name, type, byte count, digest and file risk before the user chooses Download. After verification offer Save to Files. Use the system copy picker for a destination and leave its copy alone. Do not preview content, open a URL or assume a successful save on dismissal.
