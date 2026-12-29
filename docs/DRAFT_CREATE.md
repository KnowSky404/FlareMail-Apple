# New plain-text draft · A v1

C3 / R3. One Apple author, sequential local checks and independent exact review before merge. Web [contract](https://github.com/KnowSky404/FlareMail/blob/4e16edc224fc26d3f606bcfac0e96a1d295598d8/docs/API.md#create-one-plain-text-draft-composition-v1-schema-49) requires schema 49 and an authenticated Owner. Source availability does not demonstrate deployment.

1. Drafts requires session edit consent. Check directory and current sender revision, explicitly choose one address. Review exact plain text and separate recipient groups, concealing Bcc by default. Empty fields and whitespace are meaningful. No sending, source, files, HTML or automatic saving.
2. Recheck the frozen sender and session, reserve a protected origin/Owner-specific operation and digest before submitting the frozen bytes once. Never use legacy autosave. No content or address in the marker.
3. Only a matching committed receipt proves historical creation. Reopen via the original managed identity and a fresh selection to establish current contents. No inferred current version. On uncertainty preserve the marker across restart and permit only explicit receipt GET. Missing, expired or corrupt evidence cannot authorize a replacement.
4. Exercise stale identity, cancellation, concurrent windows, lost response, wrong receipt, session retirement and privacy using synthetic data. Physical data protection, background snapshots and deployed service remain separate acceptance gates.

## Confirmed source draft · B v1

C3 / R3. One Apple author for core, fixtures, UI, tests and docs, serial local validation and independent exact review. [Web #78](https://github.com/KnowSky404/FlareMail/blob/f1ca50fb591db1d969632304f7a33c72347db052/docs/API.md#save-a-confirmed-reply-all-or-forward-preview-schema-49) requires schema 49. Web 162607dd also accepts 50. Deployment remains unverified.

- B1. In Mail by identity, select an active Inbox or Sent original and preview Reply all or Forward. Show From, visible roles, thread and exact quote choice. Forward starts without recipients or thread. Files and local edits stay local. No copying, sending, automatic read or saving.
- B2. With session edits enabled, confirm only the unchanged text-only preview. Pin the exact 25-frame reference vector and check source, revision, current managed identity, aliases, session, page and window again. Reject archives, changed previews and invalid threads. The service alone can verify original raw headers.
- B3. Both creation paths reserve the same protected origin/Owner ledger before a single submission. Hash exact request bytes separately. A missing, invalid or expired receipt never proves absence. Recover only by explicit GET. A receipt confirms history. Check current state by explicit typed reselection.
- B4. Test stale results, cancellation, concurrent windows, expiry and 401, local-only variants, loss and recovery with synthetic data. Discard volatile source state on exit without removing unresolved evidence. Keep device and live-service acceptance separate.

## Single-recipient reply · B9-1

C3 / R3. New optional Web contract (baseline Web main
`d176f352ec659c1f9e102bd50a65224e05444a79`, companion implementation under
separate review), schema 49–52. It is not supported by the existing schema 43
PRE and no migration or production rollout is implied.

- B9-1.1. An active Inbox original under a managed address is reselected
  through the existing identity-source contract. Only with the current
  session edit consent, request `POST /api/workspace/composition/v1/reply/availability`
  with the existing exact `ownerUserId`, `target` and `revision`. The optional
  version-1 response must echo precisely those values, `mode: "reply"` and
  `available: true` in the standard success envelope. Treat unavailable,
  stale, malformed and unsupported responses as no Reply; reject raw or
  escaped leading BOM identifiers and keys, repeated keys and trailing
  commas before any Foundation reserialization. Unauthorized retires
  the session. Do not change Reply all or Forward support.
- B9-1.2. Reply is offered only in this scoped source-preparation panel.
  Recheck source selection, page, permission generation and availability
  before preview. `POST /preview` uses literal `mode: "reply"`, optional
  explicit plain-text quote and empty attachment pins. The server resolves
  the single authoritative recipient from original metadata (the app never
  derives it from Reply all, displayed From or legacy send). Validate one To,
  zero Cc, zero files, same sender, subject, normalized thread and quote.
  No automatic saving or sending, no read-state mutation.
- B9-1.3. Only an explicit save confirmation for an unchanged preview can use
  `POST /create/from-source`, again verifying eligibility and the frozen
  candidate. The established frame-digest vector changes only the mode
  literal; the origin/Owner operation ledger and receipt lookup are unchanged.
  The shared create receipt parser requires the same strict raw shape on
  immediate and recovered receipts (its persisted operation/hash intentionally
  omits the source mode). A failed recheck must not reserve or submit a new operation. Old servers
  and expired consent never launch an alternative send route.
- B9-1.4. Synthetic tests use different verified Reply-To and displayed From,
  distinguish Reply from Reply all, exercise exact success/invalid/unsupported
  responses, stale capability at preview and save, changed recipient, consent
  revocation and lost receipt. Physical iPhone/iPad, deployed service, delivery,
  arbitrary attachment upload/forwarding and sending remain outside this
  tranche.

## Ordinary Inbox reader and historical Reply · B9-2

C3 / R3, source-only. Native B9-1 main `d9860e93fe9cae3d244e396fb6049823f15a2d136deac41db186df8e01b97876`
was matched to reviewed Web #105 main `322238095778a8f6817eb533cd7e2a8db0411e00`.
The historical route is a separate optional companion contract (Web implementation
requires independent acceptance); nothing here enables it in schema 43 PRE.

- B9-2.1. In the ordinary active Inbox, accepted non-search inbound list and
  detail must have strict original JSON, same envelope recipient, address ID,
  date and Message-ID. Bind the selected row, page, instance, current grant,
  then resolve the exact active send/receive identity in a fresh strict
  directory. Never use the displayed From as a reply target. Tapping Reply
  opens the existing scoped preparation panel with Reply only. The user
  can choose whether to quote and explicitly preview. Unavailable proof
  offers a new empty message instead; no prefilling or legacy reply fallback.
- B9-2.2. Only a strictly decoded `COMPOSITION_CONFLICT` HTTP 409 from the
  current ordinary availability can cause a D1-only probe to
  `/reply/historical/availability` with the identical owner, target and
  revision. Require an exact v1 echo with `mode: "reply"` and
  `verificationRequired: true`; this is not authority to send or create.
  Recheck the same capability branch before preview (no automatic fallback
  or raw-source retrieval on a generic error). Explicit preview requests
  `/reply/historical/preview` with ordinary Reply fields, empty pins. Require
  an exact candidate and additional root `data.historicalProof` (64 lowercase
  hex digits); the recipient must still be one external To, no Cc or files.
- B9-2.3. A historical text-only create adds that exact `historicalProof`
  to `/create/from-source` for mode `reply` only. The digest uses the ordinary
  25 frames except the first literal becomes `flaremail-candidate-historical-v1`,
  then appends the proof as frame 26. Independent UTF-8 vector with proof
  `ab` repeated 32 bytes: SHA-256
  `e2e6b2aeba0f39743492639d4d3a0b95659e54df44b049a8001c622fcbe47268`.
  Normal Reply, Reply all and Forward frames are unchanged. Reverify the
  same scope, capability, aliases and exact historical preview/proof before
  creating. A changed or invalid proof cannot reserve or submit a write.
  The shared ledger and explicit receipt recovery remain authoritative.
- B9-2.4. Use progressive disclosure for server URL, source reference, thread
  and receipt identifiers. Ordinary reader remains compact, independent of
  actual provider delivery. Do not offer direct Send, infer recipients, add
  automatic writes, or change archive/search/workspace reply capabilities.
  Synthetic fixtures cover current and historical paths, malformed evidence,
  revoked grant, changed row/page, invalid/changed proof, and explicit save.
  Real provider, deployment and hardware acceptance are separate gates.

## Unified editable draft after creation · B9-3

C3 / R3, source-only on Apple main `67173ac4662999b2cae5e9ad188c36e61fc2e2b7f1c064cec33e76002204db32`.
No new write endpoint is introduced. This uses the existing text draft create,
source create, strict selection and explicit patch contracts. It does not enable
provider delivery or the legacy outbound build profile.

- B9-3.1. With this-session mailbox changes permitted, the ordinary Mail
  toolbar offers New message, opening the same unsent text draft creator as
  Drafts. No automatic create on tap. The user fills fields, reviews and
  explicitly confirms. Verified Reply/Reply all/Forward retain their source
  preparation and explicit text-only create. Acknowledged creation is followed
  by a read-only strict reselection in the same composer, not a second create.
- B9-3.2. Before reserving the create operation, retain an in-memory initial
  snapshot of exact subject/body, ordered visible To/Cc, sending identity and
  Bcc presence only. A confirmed receipt from the same active window and
  reservation must match the current owner, destination draft ID, receipt
  update time, body revision, zero attachment revision/files, exact initial
  UTF-8 fields and identity under a fresh strict directory/selection. No
  deriving recipients from a display header. Do not adopt an unknown or
  unrelated historical receipt, a malformed or stale selection, a changed
  grant or backgrounded snapshot. A same-window explicit receipt lookup may
  adopt only while that same volatile evidence remains. Otherwise show the
  existing receipt/status and allow manual current selection in Drafts.
- B9-3.3. Transfer the verified draft into the same existing draft editor used
  for identity-scoped drafts; its source lifetime is the exact adopted editor
  window, generation and edit grant rather than the old inbound/list view.
  The composer presents the actual current subject, body, sending identity and
  visible recipient groups. The user can edit To/Cc, replace or clear Bcc
  explicitly (never reveal or infer saved blind addresses), and only change
  chosen fields. Nothing changes on opening or typing. Review and explicitly
  confirm the exact patch; require fresh strict selection and exact UTF-8
  snapshot even where Swift canonical string equality would match.
  Existing receipt and operation ledgers still serialize writes; a successful
  own patch is followed by another read-only exact reselection matching the
  new receipt time/body/attachment revisions, expected edited visible
  fields (Bcc presence only), selected sender and unchanged files. A fresh
  revision replaces the editor baseline and another explicit save is possible
  without leaving or creating another draft. Unknown or unmatched readback
  stays frozen with explicit receipt lookup or manual Drafts selection; no
  automatic repeated write. No duplicate create or automatic send. Attachment
  and threading invariants remain server-owned. Close prompts only for actual
  unsaved local changes; terminating the editor, grant or background discards
  volatile state, not unresolved receipts.
- B9-3.4. On a successfully adopted Forward only, retain the original typed
  source/selection and its revision plus destination draft ID/current window,
  generation and grant in memory. This is a non-authoritative seam for a later
  explicit file-copy UI, not proof of file export or sendability: that later
  operation must freshly verify both exact source and destination, and the
  relevant typed file evidence. No automatic raw/detail fetch, attachment
  copy, upload or download occurs here. New mail and Reply modes never retain
  the seam, and closing, backgrounding or revoking the editor destroys it.
- B9-3.5. Synthetic tests cover new/normal and historical replies/Reply all/
  Forward, same-window receipt recovery, mismatched body/recipients/Bcc/identity/
  date/revision/attachments, malformed JSON, Unicode normalization, revoked
  grant, background, cross-window/old receipts, one create and two explicitly
  confirmed consecutive patches, stale post-patch readback, and unknown patch receipt recovery. Test actual iPhone and
  iPad fixture UI for New message → editor, Reader Reply → editor, verified
  Forward → editor and explicit patch. True device/server/provider acceptance,
  selected attachment transfer, delivery status and real sending remain later
  separately reviewed gates.

## Dormant durable creation record (schema 56)

In the separately flagged native real-v2 synthetic profile, an unconfirmed
typed create may be checked using **Check durable creation record**, a distinct
explicit read-only operation from the existing V1 receipt check. Exact
committed current scoped proof can be reconciled even after V1 expiry; active
drafts require a fresh actual managed Drafts row, not an adopted historical
snapshot. Unsupported/absent responses remain pending; no automatic fallback,
repeat create, send, or recreation of an inactive draft. See
[typed durable creation recovery](DRAFT_LINEAGE_V2_CORE.md#explicit-durable-creation-recovery-in-the-common-composer).
