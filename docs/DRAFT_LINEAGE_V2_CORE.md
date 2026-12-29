# Typed draft lineage and durable create correlation (dormant native Core)

Source snapshot: [FlareMail 9d0d3737](https://github.com/KnowSky404/FlareMail/tree/9d0d3737d2593b3dd1e77d870f815a85ca6f52fc),
including merged #121 and #123. The actual routes and storage contract are
[`draft-lineage-v2.md`](https://github.com/KnowSky404/FlareMail/blob/9d0d3737d2593b3dd1e77d870f815a85ca6f52fc/docs/specs/draft-lineage-v2.md),
`src/lib/server/workspace/draft-lineage.ts`, `src/lib/server/db/draft-lineage.ts`,
and the two v2 route handlers. These describe source, not a deployed schema.
The original #120 tranche added pure descriptors; the following dormant
REAL_V2 session tranche wires their two exact read routes without changing
project configuration or the editor. The existing V1 create request/receipt,
24h recovery, and schema 53–55 compatibility remain unchanged.

## Classifier: explicit current active typed draft only

`DraftLineageQuery(origin:owner:generation:selection:)` takes a current valid
typed `Composition.Selection` from the authenticated same Owner/instance and
its actual password-session epoch. It keeps only Owner, target, revision,
origin and epoch in memory, not the editor text/recipients/source. The future
coordinator must hold its separate current editor/window/grant context, lock
mutation, and discard this query/evidence as soon as that context changes.

`query.request()` returns a same-origin read-only POST at
`/api/workspace/composition/v2/draft-lineage` with exact JSON fields
`ownerUserId,target,revision`; target is the precise five-key typed draft
coordinates. It uses no-store, JSON, and Origin headers and an 8KiB limit.
`query.checked(reply,currentOrigin:currentOwner:currentGeneration:currentSelection:)`
accepts only a strict success envelope and exact fields
`{version:1,action:"draft-lineage",ownerUserId,target,revision,kind}`.
Errors, malformed data, foreign Owner/instance, stale target/revision/session,
unknown enum spellings and extra fields fail closed; `unknown` is an explicit
recognized classification, not evidence of manual composition. A valid
`DraftLineageEvidence` rechecks the current selection/context in
`allowsRealReview(origin:owner:generation:selection:)`. Only `manual`, `reply`
and `forward` may proceed to independent real review; `unknown` and `replyAll`
are held. This is a lineage gate, **not authorization to send**. Current
server capability, exact active draft content, Bcc re-entry and explicit user
confirmation are still independently necessary. Current older schemas classify
origin as `unknown`; never infer or fall back to an unclassified send.

## Read-only durable typed-create recovery

`DraftCreationRecoveryQuery(origin:owner:generation:proof:)` accepts the
original `CreateProof` operation/request SHA from the exact same Owner+origin
ledger, including a valid older proof after V1 expiry. Use a fresh connected
session epoch when necessary. The query does not turn a proof into a new
operation or recover its body/hidden recipients.

`query.request()` returns a same-origin GET
`/api/workspace/composition/v2/create/operation`, no query or body, with the
original `X-Composition-Operation-Id` and `X-Composition-Request-SHA256`
headers, JSON and no-store. Its strict 8KiB success envelope data is
`{version:1,action:"draft-lineage-create",outcome:"committed",ownerUserId,id,operationId,requestSha256,kind,draftAvailability}`.
`query.checked(reply,currentOrigin:currentOwner:currentGeneration:currentProof:)`
rejects malformed or mismatched responses, missing/foreign/disabled/unknown
outcomes, `unknown` or unspecified lineage, malformed UUID4 draft IDs and
unknown availability values. `active|not-active` is a durable observation;
only a matching `active` evidence can yield `activeDraftID(...)` for a fresh,
explicit typed selection. Even then it carries no current editor revision,
sender, source metadata, or send eligibility. `not-active` must not recreate
or reopen a draft. A 404, 409, 503, cancellation or ambiguous response does
not prove the create was uncommitted, and does not grant any retry or a V1
fallback. Retain only the existing scoped original operation/digest as
appropriate. The evidence is volatile.

## Dormant dedicated session reads

The two read routes were rechecked against actual backend main
[`8079c7d2`](https://github.com/KnowSky404/FlareMail/tree/8079c7d2d7b10e618d8cf683bde2ae6e4f0e9d92);
the route and workspace functions are unchanged. The source transport is only
compiled under the already separate `FLAREMAIL_REAL_V2` flag. It does not
activate that flag, any UI, or actual deployed capability. The synthetic UI
profile can use its injected exchange only; real v2 URLSession access remains
denied in that fixture configuration.

- `session.readDraftLineage(query,currentSelection:owner:)` takes the current
  session epoch embedded in the query, exact Owner/origin/typed selection,
  checks that context before a single read-only classifier exchange, and
  returns the strictly parsed `DraftLineageEvidence` only if the current auth
  epoch still matches. The coordinator must independently recheck its current
  editor window, selection and grant after awaiting.
- `session.readDraftCreationRecovery(query,currentProof:owner:)` accepts only
  the exact original proof from the current scoped ledger; it is separately
  typed and uses GET only, not the real-send lookup or any new create action.
  It returns only the durable response described above. A fresh authenticated
  session may build a fresh query from the same original proof. The coordinator
  must recheck its actual current ledger before accepting that observation.

At both the actor and ephemeral session boundary the exact descriptor is
revalidated: no alternate paths, query override, noncanonical encoded path,
request body stream, legacy idempotency, cookie/authorization override, content
encoding, incorrect method or extra fields. The same private JSON response
fence as the real-send routes enforces an 8KiB streaming cap, same URL, no
range, private/no-store, and status-only error replies. These two business
reads are unavailable during the actor's in-flight real confirmation; they
never submit or retry it. A current 401 retires auth even through cancellation;
a superseded session cannot return evidence. Unknown/absent/failed/disabled
lineage or recovery never triggers a fallback or resubmission. The coordinator
must never equate durable creation correlation with current classifier
classification or provider acceptance/delivery.

## Explicit durable creation recovery in the common composer

Only the separate dormant real-v2 profile presents **Check durable creation
record** alongside the original **Check creation receipt** action when a typed
create is unconfirmed. Both actions are explicit and independent. A failed V1
lookup never falls through to v2, and a failed durable lookup never invokes V1,
creates, adopts, edits, sends or retries. The existing V1 24-hour limitation is
unchanged. Historical proof files contain only the operation ID and request
digest, not an issuing schema; v2 never claims an old proof came from schema 56.
The server itself either verifies its committed durable record or the result
remains unconfirmed.

The coordinator reloads the exact same Owner/origin pending ledger proof,
strictly checks the current authenticated directory, actual session epoch,
editor/window/grant and source context before and after the single typed GET.
A known still-active local creation kind is an additional consistency check,
not a lineage inference. A replaced/stale/canceled reservation cannot finish
another proof. Only a strict matching committed observation can finish the
original local reservation. Failed/absent/foreign/malformed/unsupported
responses leave it pending; a retired session cannot obtain the observation.

Active and not-active are separate status results. The former instructs the
user to open the current draft through its actual managed identity Drafts
row; only a fresh typed selection can open an editable draft, and independent
current classifier/capability/explicit review are still necessary for send.
The latter does not open, recreate or resend anything. Original adoption
snapshot/source candidate are discarded only after a matching current
committed observation. The visible local compose input is cleared only if
that same editor owns the original reservation and reconstruction of its
actual request with the original operation matches the exact stored SHA,
with unchanged local fields across the explicit lookup. A foreign prior
reservation, even with identical-looking text, never owns another editor's
unsaved subject, body or To/Cc/Bcc. The user can close with an explicit
discard prompt or resume those fields and freshly review a separate new
draft; no implicit create. No prior body, recipients or Bcc are restored
or persisted. Receipt identifiers remain in their technical disclosures,
not the primary UI.

The synthetic fixture commits a known exact new or source create and loses its
response. SwiftUI tests separately exercise explicit V1 failure, durable
active/not-active/unavailable, reopening the current authoritative active
row, and a separate synthetic B reservation while A rechecks its sender:
A's unsent local fields remain intact, no A POST, explicit resume and
discard prompt. No actual PRE, production, provider or distribution is enabled.

## Synthetic tests

The new Core tests build exact request descriptors and strict response
parsers, including all classifications, eligibility, historical receipts,
active/not-active, stale/foreign scopes and malformed/bounded JSON. Synthetic
fixtures are constructed in memory, with no credentials, source content read,
network egress, production or PRE operation. The paired session tests inject
only synthetic actor responses and separately exercise the exact request and
response boundary. Device and actual endpoint acceptance remain separate. To
exercise both tranches under the separate dormant flag:

```sh
scratch=$(mktemp -d /tmp/flaremail-lineage.XXXXXXXX)
swift test --package-path FlareMail/Core --scratch-path "$scratch" \
  --disable-sandbox --manifest-cache none --jobs 2 \
  -Xswiftc -DFLAREMAIL_INTERNAL_FEATURE -Xswiftc -DFLAREMAIL_SELF_HOSTED \
  -Xswiftc -DFLAREMAIL_REAL_V2 --filter draftLineage
```
