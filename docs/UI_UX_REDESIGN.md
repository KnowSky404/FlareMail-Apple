# Native UI/UX redesign — iteration contract

**Status:** Owner-approved design direction (2026-12-23). Baseline source reconciliation and the initial semantic palette implementation precede adaptive navigation. No new business capabilities, signing, deployment or release authorized here.

## Evidence and scope

- Owner feedback 2026-12-23: latest TestFlight functionality manually accepted; redesign appearance and interaction. Owner report, not independent visual/performance verification.
- Initial design source reviewed (before baseline reconciliation): [native main 32ccdc5](https://github.com/KnowSky404/FlareMail-Apple/tree/32ccdc5ae726e33eab359d78d0c59ca3c0c70cd36b6227bf518e21425b9c4966), older offline demo. `FlareMailApp.swift` roots at `InboxView`: single `NavigationStack`, plain List, toolbar menu contains folder, identity, search scope/read filters, separate plain-text reader. These are source observations, not inspection of accepted TF binary. Demo and state guards must remain.
- [Web c655e89](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076) DESIGN.md/src/app.css: same task hierarchy and brand, no copying dashboard or implementation.
- Accepted Build 2 handoff reports exact HTTPS self-hosted origin, normal username/password and scoped session; inbox detail, opaque-cursor paging/search, Inbox/Archive All/Unread/Starred, confirmed selected-row read/unread/star/archive; Sent read-only summary, attachment name/size metadata only; limited local plain-text drafts; one-recipient plain-text new/reply only with explicit internal outbound profile and authoritative From. Existing durable uncertainty marker blocks replay after ambiguous send. Preserve these reported constraints; they are not inferred features of remote main.
- Before changing code verify accepted Build 2 exact commit/worktree or later accepted source, compare current main and reconcile separately. No destructive reset or overwrite, no loss of local-only functionality. This design requires no production/PRE access, real mailbox or credentials.

Scope: shared design system, adaptive navigation, presentation states, accessibility, motion/performance. Non-goals: API, auth, semantics, network behavior, provider, write safety, new business capabilities/persistence, signing/workflow/CI/version/release. Unavailable actions remain unavailable, not placeholders masquerading as supported features. Follow [DESIGN.md](../DESIGN.md).

## Product structure

```text
Compact iPhone, Mail                   Regular iPad, Mail
[Inbox] [Search] [Compose]             [Mail • Drafts • Settings] [Compose]
[Identity scope] [Filter]              [Inbox] [Scope] [Filter] | [Reader actions]
Sender                   Time          Sender       Time       | Subject
Subject                                Subject                 | From / To • Details
Preview …                              Preview …               | Selectable body
…                                      …                       |
[Mail] [Drafts] [Settings]
```
These are semantic wireframes, not screenshots. iPad contextual reader split is content, never global nav sidebar. Narrow iPad: same destinations and single pane, adaptive native bar. Tabs=destinations; folder, filter, identity, search=scope; compose=action.

## Dependency matrix

X direct dependency; 0 no direct dependency. Existing safety invariants also apply across all rows.

| Requirement | Shared tokens/controls | Adaptive shell | Scoped presentation | Safe actions/state feedback |
| --- | --- | --- | --- | --- |
| Consistent native identity | X | X | 0 | 0 |
| Stable tab/folder/search/reader place | 0 | X | X | 0 |
| Quickly scan and open mail | X | X | X | 0 |
| Trustworthy triage, draft, send | X | 0 | X | X |
| Accessibility/status/error states | X | X | X | X |

Agree existing state ownership and tokens before shell/presentation, then action feedback and integrated QA. Keep state identity independent of presentation changes; request and mutation state outside animations.

## Phases

| Phase | Deliverable | Gate |
| --- | --- | --- |
| 0. Baseline | Accepted source evidence; inventory/synthetic captures, state ownership, existing feature gates | UX01; design approval before implementation |
| 1. Foundation | One semantic palette/theme, typography/spacing, feedback/control library, localized strings, responsive tabs | UX02–04 |
| 2. Daily workspace | Mail, search, scope, reader; coherent hierarchy, adaptive contextual split and row interactions | UX05–07 |
| 3. Drafts/actions/settings | Compact forms/confirmation controls, accurate feedback, safe interruption/expiry and setup | UX08–10 |
| 4. Polish | Accessibility/localization, motion/performance profiling, synthetic end-to-end journeys and owner visual review | UX11–13 |

One accountable lead, one writer per file, independent exact-head review. Small Conventional Commits, separately reviewed PR batches, synthetic screenshots. No release authorization in this spec. Follow [coordination](COORDINATION.md).

## Baseline evidence

[Phase 0 baseline reconciliation (PR #15)](https://github.com/KnowSky404/FlareMail-Apple/pull/15)
restored the owner-accepted internal Build 2 application source and capability
guards on public main without importing private environment-specific history.
The app, resources, compile profiles and functional tests were compared against
the accepted local source; the archive association and exact private-source
evidence remain local. The owner report is the functional acceptance, not an
independent physical-device retest. Local default and internal-profile Swift
tests, artifact preflight, unsigned Xcode build and synthetic iPhone UI journey
passed. The same synthetic mailbox and reader were captured from the reconciled
baseline in a separate, unmodified-application worktree with screenshot-only
test instrumentation. These are source and synthetic evidence for UX01, not
performance or visual owner acceptance.

## Foundation slice

The named asset catalog contains the approved solid reference palette in
light and dark variants; the single `FlareMailDesign` Swift boundary provides
semantic colors, Dynamic Type styles and spacing. Native tint and primary
mail surfaces adopt the palette without replacing controls or altering session,
scope, write permissions or navigation. System appearance remains the default;
a user-selectable appearance control remains a subsequent slice.
Run `python3 -B -m unittest discover -s scripts -p 'test_design_tokens.py'`
to check the catalog against the design and reference contrast. The existing
synthetic iPhone mailbox journey captures synthetic mailbox and reader views.
Contrast tests check the reference catalog and do not constitute rendered
visual, accessibility or device acceptance.

## Adaptive navigation slice

The authenticated self-hosted workspace uses a native default-style `TabView`
with Mail, Drafts and Settings. Both native iPhone and native iPad device
families are enabled; the iPad supports all four interface orientations.
On iOS/iPadOS 26 and later native tabs never minimize during scrolling so
destinations remain accessible; older systems use the default tab presentation.
Each destination has its own navigation
container; no sidebar-adaptable style, forced size class or custom glass is
used. The root owns the session, query and scoped request state, plus all
editor routes and action confirmations. Tab selection does not renew or
replace the session. The root returns to address review/status on retirement;
it clears the retired search and pending row confirmation, without dismissing
real draft or outbound recovery sheets. Retirement is a single in-flight
root operation, and completion is bound to the retiring model identity.
Only one draft/outbound editor or asynchronous editor preparation may exist
across the workspace tabs.

Mail keeps the exact reviewed origin and existing mailbox controls. Settings
owns connection information, the existing session write opt-in and sign-out.
Drafts exposes only the existing permitted plain-text draft editor, a clear
read-only state, or synthetic practice in a fixture profile; no new draft
listing or restoration is claimed. Compose remains an explicitly enabled
Mail action in the outbound profile.

The on-screen iPhone/iPad tab placement, rotation, current search/filter/body
survival, synthetic read and draft-expiry paths are tested separately. Exact
scroll anchoring, full reader split and user-selectable appearance are later
slices. The ordinary offline demo remains separate from the authenticated
workspace.

## Mail list hierarchy slice

The authenticated Mail destination uses a continuous native list rather than
inset Form cards. The exact reviewed origin and server-supported mailbox,
filter and explicitly submitted search remain visible in the list controls;
the controls use a more compact regular-width layout and reflow at accessibility
sizes. Each identified summary displays the existing sender (Inbox/Archive)
or recipient (Sent), subject, optional preview and parsed date, with aligned
unread and star indicators. Mail text remains bounded, plain and untrusted.
Dates pass strict full-string canonical RFC 3339 and calendar-range validation
before formatting, so impossible dates and invalid suffixes are not normalized
into a misleading date. Unknown offsets and leap seconds are omitted by the
display policy, as are civil or normalized UTC years outside 1900–9999
(to avoid historical calendar cutover ambiguities). Absent previews are not fabricated. State and counterpart
information are also accessible, not represented by color alone; the selected
row has a visible selection symbol and explicit inline loading/error feedback.

Only an already-openable summary has a row action. Existing selected-row
triage stays separate and explicit; no Sent detail permission is added.
The list hierarchy slice initially presented the accepted body and attachment
metadata immediately after the selected row. The dedicated reader slice
below replaces that temporary presentation while retaining existing access. Server scopes,
model-owned row IDs, selection, request/response handling, confirmation and
editor/recovery paths are unchanged.

The synthetic large-mailbox fixture contains 500 deterministic ordered
summaries and exercises long sender strings, absent previews, malformed date,
unread/star state and selecting a row after scrolling. It is a bounded,
in-memory fixture, not an upstream search replica or performance claim.
The actual rendered UI and cross-tab visible anchor are separately tested;
hardware performance and owner acceptance remain pending.

## Dedicated scoped reader slice

Opening an already-openable summary now pushes a native Message destination
inside the Mail navigation stack. The message header uses the existing summary's
plain subject, sender, recipient, strict date and exact server origin; the
accepted detail displays the actual delivered recipient, selectable plain body
and available attachment metadata (never downloads). Compact windows use this native push. The subsequent contextual split slice
below adapts regular iPad Mail without changing global navigation.

The root owns an ephemeral route ID, model and reader identity, message ID,
folder, query and filter. The route never stores a copy of the body. The
loading state belongs to that exact explicit open request; only a matching
current selection and ready result can render detail. Returning, selecting
another row, retiring the session or changing scope cannot reveal an old
body, and tab switching does not itself re-request a message. The existing
selected-row confirmation actions remain available from the reader only for
the gated Inbox row. A confirmed triage choice returns to the scoped list
before its existing model refresh, so the actual pending/confirmed/unconfirmed
outcome remains visible. If reply preparation fails, the existing error is
visible in a reader inset or the list only for the matching connection, row,
scope, page token, and originating presentation route. Changing that scope
or route clears the error; reply and draft authorization guards are unchanged.

The local synthetic reader journey verifies normal native Back, viewport
anchor preservation after scrolling a 500-row mailbox, retaining an accepted
body across a tab switch and iPad rotation, counting explicit opens in the
synthetic fixture to detect an unintended re-request, re-opening the same
delayed row without displaying its old body, backing out while it loads, and
opening a different row without accepting the late result. Further device-window resizing, accessibility and physical-performance
acceptance remain separate.

## Contextual regular-iPad Mail slice

On an iPad in a regular-width window with at least 760 points of available
Mail width, the Mail workspace retains its mounted native list beside a
contextual reader. The list column is bounded to 318–400 points and uses
native menu pickers to keep scope and filter labels legible. The detail pane
shows a neutral selection prompt until an explicitly opened message is
available; its content uses the same scoped reader as the compact destination.
In split mode, the reviewed server origin and a labeled 44-point Close action
remain in the detail header, separate from the system tab and action toolbars.
Drafts and Settings remain independent top-level tabs; there is no global
sidebar. iPhone and narrow iPad windows keep the native push and Back path.

The compact destination and regular detail derive from the single root
reader route. Moving between layouts must not be treated as a message open
or an explicit Back. The compact navigation generation changes at every
layout boundary to reject a delayed callback from an old presentation. Selecting a different openable row creates a fresh
route and supersedes the previous request; tapping the active row again
does not issue a duplicate open. An explicit Close, search/folder/filter
change, pagination, triage refresh, or session retirement dismisses the
obsolete detail. Existing sender/body/attachment/confirmation and outbound
gates are not extended. The list remains mounted across layout changes to
avoid resetting the visible anchor. When the width changes in split mode,
a purely local scroll keeps the current selected row visible; no additional
reader request is made.

The local synthetic verification checks compact push and regular iPad split,
including close, row replacement while the old request is delayed, native
workspace tabs, viewport anchor, and rotation without re-requesting detail.
The dedicated iPad mini cross-threshold test checks the same route and
request count during compact → split → compact rotation. Arbitrary physical
iPad window resizing, VoiceOver and performance acceptance remain separate.

## Device-local appearance slice

System follows the native device appearance by default. A single localized
Theme picker selects System, Light or Dark in the self-hosted setup and
authenticated Settings, and in the ordinary offline demo's existing Mailbox
menu. Both selections use the same app-private preference key; malformed
or future values resolve to System. Switching appearance changes only the
root color-scheme preference and the existing adaptive palette. It does not
recreate mailbox/session state, change an account, or send any preference to
the server. The selection remains available after sign-out and relaunch.

Use of UserDefaults is restricted to the app-owned theme value. The bundled
standard privacy manifest declares only the app-local reason `CA92.1`;
the [internal Files profiles](FILE_PRIVACY.md) additionally declare
`C617.1` for container files and `3B52.1` for user-selected files. Xcode selects exactly one manifest per compile profile. Artifact
preflight verifies one regular top-level manifest and the exact
profile-specific entries, not a broad allowlist. An SDK that introduces
another manifest requires explicit review.
See [Apple's required-reason reference](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons)
and [release policy](RELEASE.md). These local source and artifact checks do
not constitute App Store privacy or distribution approval.

## Connection, settings and draft landing slice

Setup keeps the native form focused on the reviewed HTTPS address, then
the account fields and explicit Connect action; local appearance remains
available before authentication. The address is shown in full and is
explicitly distinguished from an authenticated session. Connection progress,
credential rejection, unsupported servers, rate limits and unsuccessful or
unconfirmed logout remain truthful, with text and semantic feedback icons.
The existing sign-out guard remains in the root model presentation. While
logout is in flight its action is disabled and the visible progress is explicit.

Settings separates the reviewed/active origin, session state and sign-out,
local appearance, and mailbox permissions. Only an actual ready, non-retired reader
produces the signed-in presentation. The shared status projection rejects
a retired reader even when the old model still reports ready; a synthetic
delayed authorization failure verifies the Settings transition. The existing write opt-in remains
session-scoped and off by default; feature-only guidance describes edits
and plain-text draft saves without implying sending is available. The read-only
profile describes restricted access, while synthetic fixtures identify their test connection.

The draft landing does not invent a draft list or a capability. A feature
profile explains that listing is unavailable, shows its existing write-opt-in
requirement, and exposes the same explicit plain-text draft action only when
enabled. Read-only access keeps the unavailable state; the synthetic practice
screen is labeled as such. Existing editor/expiry/recovery, session and
transport behavior are unchanged. System controls, scalable text, semantic
surfaces and accessible, labeled actions form the visual hierarchy. Editor
forms and outbound review/status will be separate slices.

## Draft editor slice

The existing plain-text editor uses native grouped sections for the exact
reviewed origin, subject and body. Each field displays its raw UTF-8 byte
count (998 subject / 2048 body), and an explicit non-color warning when
exceeded. This is the previous editor limit, not a replacement for the
server-side normalized payload contract. Editing space and Save are
visually prioritized; the native keyboard Done action explicitly ends
field focus without saving or discarding text. Native page presentation provides
more editing space on iPad without changing authorization or dismissal rules.
The shared native prominent action label uses the semantic on-action text
color only while enabled (including setup and draft landing); disabled
controls keep native appearance and their original guards.
Save retains its prior capability, size, content,
revision and uncertainty gates and explicit server confirmation. Saving
and reloading show distinct progress, while success, conflict, rejection,
uncertainty and retirement use text plus semantic indicators. No recipient,
attachment or send feature is introduced. Retired content remains visible
without ordinary text selection; the existing explicit local-only copy
expires after five minutes and close still requires confirmation. The
separate DEBUG save practice shares only visual components and retains
its in-memory synthetic actions and recovery semantics.

## Outbound review and status slice

The explicitly enabled outbound profile alone uses a native page-sized editor
with the existing authoritative managed sender picker, one recipient, subject,
and plain-text body. Reply address and subject remain locked to the verified
reply plan. The editor and keyboard Done use the same semantic spacing and
appearance as drafts, without changing field admissibility or permission rules.

Review is a distinct visible stage. Checking a sender/message is not
submission; after the existing review returns, the UI reads back the exact
frozen server origin, From, To, subject and body as wrapping values with
the existing explicit Send/Back controls. Submission never substitutes
editable values for the frozen confirmation. The existing guard accepts only
the matching review while in the reviewing phase; the existing transport,
single POST, idempotency key and durable write-ahead interlock are unchanged.
Native progress distinguishes lookup/checking/submitting. The UI projects
accepted versus accepted-with-cleanup-warning, uncertain and retired outcomes
without treating acceptance as delivery. Uncertainty and retirement keep the
original text and existing explicit local-only five-minute copy. No new
sender, recipient, rich text, retry, reset, attachment or send capability is
introduced. All real outbound interactions remain unverified in this slice:
unsigned actual-profile build, existing synthetic transport/ledger tests and
pure presentation tests are local evidence, not real mailbox or delivery
acceptance. No live endpoint or production account is used.

## Integrated localization polish

The existing triage confirmation title and conditional action labels, exact
server/message labels, pending/confirmed/unconfirmed update feedback, Sent
attention filter and its unavailable state, and disposable practice prompts
now participate in native English/Simplified Chinese localization. Reviewed
origin and sanitized subject remain verbatim; localized labels do not
alter selection identity, confirmation, sender authority, filter or dispatch
semantics. Fixture-only draft field labels and error descriptions remain
explicit practice, never a claim that mail is saved or sent.

## Accessibility layout and retirement recovery

The integrated baseline exercised the same merged source on native iPhone and
iPad with maximum accessibility Dynamic Type and Increase Contrast. Regular
iPad's narrow contextual list pane was readable but unnecessarily crowded at
these sizes; accessibility sizes now use the full-width native Mail list and
push reader even on regular-width iPad, retaining the global native top tabs.
The standard-size 760-point split threshold is unchanged. A live size change
reuses the existing single scoped reader route and compact generation guard,
and returning to split repositions the selected row without fetching a body.
The explicit `scripts/run_live_type_ui_test.sh --dedicated-simulator <UDID>
<SelfHostedUITest.xctestrun>` harness runs the opt-in same-process synthetic
reader test, changing only the selected booted iPad simulator's content size and
restoring its previous value. The test is skipped in ordinary suites unless the
harness enables it; a skipped result is never live-switch evidence.

After draft retirement the existing warning and explicit, expiring local-only
copy are presented immediately after the reviewed origin, ahead of potentially
long retained subject/body. The disabled Save, explicit close prompt, byte
limits and original text preservation remain unchanged. No automatic copy,
ordinary text selection, new dispatch or persistence is introduced.

## Acceptance

See [integrated QA evidence and remaining acceptance](UI_UX_QA.md) for tested
revisions, results and reproducible simulator round-trip methodology.

UX01 source reconciliation and synthetic baseline capture are complete; UX02–13
remain pending their complete acceptance conditions.

| ID | Observable test and evidence |
| --- | --- |
| UX01 | Record base/head/worktree status and accepted-build source/diff; map current capability guards. Stale GitHub baseline cannot stand in for TF. Capture synthetic before state, distinguish owner-report from independent verification. |
| UX02 | Shared semantic tokens, light/dark/system; no scattered hardcoded colors. Actual rendered text/control contrast meets spec including material, selected/focus and accessible states. |
| UX03 | Mail/Drafts/Settings labeled and stable; iPhone bottom, regular iPad top, narrow iPad adaptive, no global sidebar. Inbox→reader→back exact prior row/scroll anchor/scope; switching tab, rotating, keyboard and resizing preserve relevant query/filter/selection and permitted unsent edits. No network reload merely from layout change. |
| UX04 | iOS/iPadOS 26+ genuine system Liquid Glass navigation (visual check, not faux blur). iOS/iPadOS 18 native fallback no unavailable API crash; accessible opaque fallback and scroll-edge legibility. |
| UX05 | At least 500 synthetic summaries, stable order/hierarchy and no per-row card chrome. Test long addresses/subjects, unread/star, incoming/outgoing, empty/error, recipient-only Sent summaries. |
| UX06 | Search/folder/filter scope reflects support. Rapid query/delayed results, keyboard, clear/cancel, empty and pagination preserve latest scope and scroll; no stale/cross-origin rows. Reader back restores exact anchored row. |
| UX07 | Verified subject, sender, delivered identity/envelope, date, expandable headers and selectable plain text. Attachment metadata only; no automatic remote loads/attachment download. Same permitted actions via button/menu/swipe/VoiceOver; confirm existing mutations, no destructive full-swipe. |
| UX08 | Preserve draft size/field/storage scope and current capability gate. Draft edit/focus/sender survive keyboard/window resize, narrow iPad and Reduce Motion where permitted. Compose existing authorized From, one recipient/plain text, existing explicit confirmation/frozen snapshot/uncertainty marker. Synthetic cancellation, expiry, ambiguous response/relaunch and receipt; no replay, only acceptance gets success; no real delivery. |
| UX09 | Exact origin and credential entry; no raw secret diagnostics. Sign-out/expiry/switch cleanup by current contract; no Access bypass/host/privilege change. |
| UX10 | Distinct initial/refresh/paging/empty/no results/read error/partial failure/offline/expired/forbidden/pending/accepted/uncertain states. Keep valid same-scope transient content only; never imply durable offline mail, false success or retry uncertain writes. |
| UX11 | EN/ZH, Dynamic Type through accessibility size, VoiceOver order/state/action, 44pt hit targets, keyboard focus, rotation/safe areas/multiwindow, Increase Contrast, Reduce Transparency/Motion, long labels with no clipping. Icon-only actions named; no state by color alone. |
| UX12 | Same device/OS/fixture/config before and after; Instruments Animation Hitches/Time Profiler on physical iPhone/iPad, 10 list scroll/filter/open-back cycles of 500 rows and delayed responses/rapid context changes. Target p95 local feedback ≤100ms after warmup excluding network wait, no new visible hitch/lost anchor; report baseline, observed refresh rate/hitch metrics and any regressions. No fake 120fps promise or simulator-only fluidity claim. |
| UX13 | Portable tests, local Xcode build/tests on Mac, synthetic UI trips both iPhone/iPad, both appearances and current/18 OS paths. Independent exact-head code/security/screenshot review plus owner device visual acceptance; no hosted CI by default, no signing/release absent separate instruction. |

Capture checklist: compact and regular Mail/Reader light/dark; search loading/no results/error; draft/edit/confirmation/uncertainty; setup/settings; maximum Dynamic Type/contrast/reduced motion. Use disposable synthetic data/fake provider. Record actual evidence pass/fail/unverified for each slice; local synthetic screenshots do not constitute owner visual acceptance.
