# Internal feature candidate design

Keep the current ordinary Release and read-only candidate unchanged. A future
separate opt-in internal profile may expose basic mailbox writes for an invited
tester on their explicitly reviewed HTTPS server. A synthetic profile may never
be substituted for that build. Build-time fixture and internal-feature flags
must be mutually exclusive; do not include fake attestation endpoints, canned
accounts, localhost trust anchors, or default server URLs in a distributable
artifact. No uploading or signing is performed by this design.

| Requirement | Scope fence | Input review | Server receipt | Acceptance |
| --- | --- | --- | --- | --- |
| Read/auth | X | X | X | Local real Worker, then invited device |
| Selected-row triage | X | X | X | Eligible row/scope, independent test |
| Draft save | X | X | X | Owner/revision conflict, no auto-overwrite |
| Compose/Reply | X | X | X | Same Owner sender, target and thread |
| Send | X | X | X | Explicit confirmation, fake-path and state proof |
| Attachment upload | 0 | 0 | 0 | Out of the first feature candidate |

1. Retain current trust boundary: default read-only state after fresh login,
   same reviewed origin, no redirects, no browser cookie imports, secure
   ephemeral session. Enable writes only as a deliberate opt-in for the
   current owner and connection. Refresh and authenticate every actionable
   scope and retire receipts and editor plans on logout/origin change.
2. Introduce one scoped production factory for authenticated actions. Read,
   selected-message triage, and draft save use typed contracts and fixed paths.
   Present server rejections as such. Reconcile a changed row rather than
   extrapolating from the local UI. A draft update always carries the
   server-issued revision; conflicts cannot silently change the editor,
   retry, save a duplicate, or overwrite newer content.
3. Compose/Reply obtains authorized managed sender identities from the
   server. Basic Reply requires an owned inbound detail with a verified
   envelope-sender identity plus the effective Reply-To target; ambiguous
   identity or thread metadata is a hard stop. Never inherit Bcc from the
   source, and never expose a Bcc address to another recipient or in logs.
   Explicit new Bcc and Reply All require separate provider-payload and
   presentation tests; neither follows from a single-recipient reply test.
4. Send uses a headed, explicit confirmation for the immutable From, To,
   Cc/Bcc, subject, and draft revision, if present. After confirmation,
   freeze the validated serialized bytes, origin/owner binding and a fresh
   operation key. Keep one in flight per snapshot. The retry path must use
   the same frozen bytes and key and require explicit user action; never
   retry automatically or issue a new key after uncertainty. After a session
   retires, do not accept a late completion or resume it on a new origin.
   An accepted provider receipt means submitted, not delivered. Display
   uncertainty on an unverified response; reconcile by owned local status.
5. Before a signed internal archive: independent exact-head review, current
   server API compatibility, safe isolated end-to-end fake delivery, exported
   default/fixture/write gates, privacy review, actual device startup,
   approved build number/group and explicit scoped authorization for upload.
   Public App Store review is not part of this release path.

## First executable slice: selected Inbox triage

`Config/InternalFeature.xcconfig` now builds real opt-in operations on one eligible, owned Inbox message: marking read or unread, starring or unstarring, and archiving. It starts
off each time a real account signs in, requires an explicit session switch
and a per-message confirmation showing the reviewed origin and subject, and checks both the active UI scope and the exact
cookie session. Send, Unarchive, bulk actions and the synthetic fixtures
are not available in this build. Ordinary and self-hosted read-only builds
do not link the mutation path.

Run an unsigned simulator build with the `FlareMail` Release scheme and
this explicit config. Then run
`python3 scripts/release_preflight.py --internal-feature-app <bundle> --private-host-denylist <external-local-file>`.
Use `--self-hosted-app` for the separate read-only candidate; all profile
checks require the private exclusion file described in [Release](RELEASE.md). For native
test-only verification, compile Core with `-DFLAREMAIL_SELF_HOSTED` and
`-DFLAREMAIL_INTERNAL_FEATURE`. The default-off, stale-scope, explicit action
and logout regression uses an injected transport, not a real mailbox.


## Explicit plain-text draft slice

The same per-session opt-in also allows creating and updating a small (2 KiB)
plain-text draft, without recipient, sender, attachment, or HTML changes.
The editor displays the reviewed HTTPS origin and confirms saving to it.
Save sends only the current editor's snapshot; existing drafts update only
with the receipt revision. A stale/closed editor cannot send a request or
apply a late receipt. On conflict, retain current text until the user
explicitly reloads and replaces it with the newer owner's version. On
uncertain results the editor cannot begin another submission in this
session before reconciliation. No Send or provider integration is compiled.


An expired session detaches the currently visible draft into a read-only
recovery sheet. Authentication, mailbox data and server receipts are cleared;
unsaved subject/body remain only in that open editor. Saving/reloading are
disabled, and a different account cannot open beneath it unless the editor
is explicitly closed and its input discarded. The user may copy the text to
the local pasteboard with a five-minute expiry; copy is never automatic.
The Debug-only `InternalFeatureDraftUITest` profile reproduces an exact save
401 with an injected in-memory transport and is excluded from the release.

## Internal outbound profile

P3-M requires a matching receipt for every address group, including empty
Cc and Bcc lists. A partial legacy receipt leaves the durable interlock in
place. The Debug Simulator-only OutboundEditorUITest profile uses a fixed
synthetic session with no network fallback. It stops at final review and
has no submission handler. Earlier single-recipient Worker results below
are historical and do not validate the new multi-recipient contract.

The separate `Config/InternalOutbound.xcconfig` adds brand-new short
plain-text messages with explicit To, Cc and Bcc and one-recipient Inbox Reply. The ordinary Release,
read-only, and selected-Inbox-plus-drafts profiles cannot send. Specify the
outbound profile explicitly and validate with
`release_preflight.py --internal-outbound-app <bundle> --private-host-denylist <external-local-file>`. No profile is an
authorization to distribute.

Each session begins read-only. To send, the tester must choose or accept a
server-owned send-enabled identity with no configured signature, review the
exact server, normalized From, ordered To/Cc/Bcc, subject and body, and explicitly press Send on
the confirmation screen. The immutable serialized payload and operation
key are created only for that review. The reviewed identity is fetched
again before submission and the reply plan is revalidated from the same
Owner-only inbound route using the same session. A 401 or ambiguous
response retains the visible original text without retry; the session will
not submit another payload after an ambiguous response. Confirmed
acceptance is not presented as delivered. Reply All, additional reply recipients, attachments,
HTML, draft-to-send conversion, draft listing/restoring and confirmed
delivery tracking are outside this candidate.

Actual pinned Web c655e89 was verified over local loopback with
`actualInternalOutboundUsesExactReviewOnFakeWorker`; these were the exact
production adapter and model code paths, driven by Swift tests, with a
separate Debug certificate anchor and a strict fake-only server wrapper.
No network provider was available. A scoped SELECT confirmed 2 test
messages, 2 fake delivery attempts, 2 accepted fake receipts, 1 verified
reply with no inherited BCC, and 1 revoked synthetic session. The fixture
and its temporary DB/R2/certificate files were removed. This does not
prove a signed-device/live-server upload or distribution.

### Crash/re-login protection

Before issuing a Send request, the native adapter must acquire and flush an
exclusive write-ahead marker at the canonical reviewed origin. FlareMail is
single-owner and the current session contract does not return a stable owner
identifier, so the conservative key is the origin rather than an account or
recipient. Only an opaque origin digest and a random marker nonce are kept
in an app-owned, backup-excluded directory. No mail content, addresses,
cookies, credentials, idempotency key, or provider receipt is persisted there.
If storage fails, the client does not POST. If a submission may have reached
the server without a matching receipt, the marker blocks future sends across
new sessions and app launches. No manual clearing or resending is exposed.
A matching authoritative receipt attempts to clear only its own marker. If
local cleanup cannot be verified, the editor still reports server acceptance,
with a separate warning and no automatic replay. Checking Sent is informational; it does not silently clear the interlock. This does not
claim deduplication across separate installed devices, app deletion, or
different service origins resolving to the same backend.

The dedicated Debug iPhone simulator probe uses a separate application
container and no network. It exercises App Support directory creation,
backup exclusion, exclusive reserve and file/directory flush, then verifies
the pending record still blocks a second reservation after a fresh app
process launch. The simulation is not evidence of hardware Data Protection.

The outbound app uses `fstat` and `lstat` solely to identify the device/inode
of its own interlock file before deletion. Its bundled privacy manifest
declares file metadata reason `C617.1` per
[Apple’s required-reason API reference](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype).
The metadata stays on device; this required-reason entry is not a
platform data-collection or export-compliance declaration. The outbound
manifest also contains the same app-private appearance preference reason
`CA92.1` as the standard profile. Preflight requires the exact reason list
rather than permitting additional reasons.
