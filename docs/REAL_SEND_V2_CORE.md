# Native composition real-send v2 Core (dormant)

This document describes the original source-only Core transport/receipt
boundary, **not an enabled send feature**. These wire/receipt modules never
perform URLSession dispatch. Later dormant [typed transport](REAL_SEND_V2_TRANSPORT.md)
and [native composer](REAL_SEND_V2_COMPOSER.md) are isolated behind the new
real-v2 flag; no distribution profile, TestFlight or real-mail validation is
enabled by the Core contract. The live
server must first implement and verify the dedicated mutually exclusive
real-v2 configuration, schema 53 compatibility, actual routes and capability.
The existing schema 52 fake simulation, legacy send and normal app behavior
are unchanged. Do not fall back to them for a v2 operation.

Upstream comparison: `KnowSky404/FlareMail` main
`96f5cbc3e6bc0e10b0cd422f05510cafde5e1983`,
[`docs/specs/real-send-v2.md`](https://github.com/KnowSky404/FlareMail/blob/96f5cbc3e6bc0e10b0cd422f05510cafde5e1983/docs/specs/real-send-v2.md),
`src/lib/server/workspace/real-send.ts` staged kernel and candidate
`0053_real_send_intents.sql`. The capability GET and real-send routes were also cross-checked against
merged S4D2 [`FlareMail #113`](https://github.com/KnowSky404/FlareMail/pull/113)
at `20219ab6b265d94f1be4548db26450e6b4e1c351`, and schema-54 source
snapshot `ed736dc710b276887870ea095faff25861d5120f`
([HTTP contract](https://github.com/KnowSky404/FlareMail/blob/ed736dc710b276887870ea095faff25861d5120f/docs/specs/real-send-v2-http.md),
`real-send-route.ts`, `real-send.ts`, both v2 route handlers). Exact current
request/preview/receipt fields and digest are unchanged. In that source,
schema 53 is the temporary submission gate; formal schema 54 preserves scoped
receipt lookup but refuses new submissions until the separate signed-delivery
gate. Capability is authoritative; never infer availability from a schema
number. The separate future delivery observation is not in this receipt
contract. No schema 55 wire or aggregate delivery behavior is assumed, and
none of these endpoints is assumed deployed. Recheck exact backend HEAD
before actual client integration.

## Bound wire and recovery

- `RealSendCapability.Probe`: exact same-origin GET
  `/api/workspace/composition/v2/send/preflight` with no override headers,
  query parameters or body. Expect exactly `{ok:true,requestId,data:{version:2,
  action:"real-send",simulation:false,available:true}}`. Bind the observation
  to the same canonical service origin, verified Owner and current auth
  generation; this is not specific sender readiness. The future authenticated
  session transport must prove same-origin delivery and deadline before
  accepting this observation, never follow redirects or trust an alternate
  origin, and retire unauthorized or superseded sessions as existing code does.
- `RealSendStore.prepare`: require a current capability and a fresh, validated
  typed plain-text draft selection. Explicitly confirm canonical To/Cc from
  the saved selection, and ask the user to re-enter exact Bcc if the saved
  selection indicates Bcc. An opaque/missing field is not empty; if replacement
  is necessary, explicitly patch that role and reselect before preflight.
  Do not infer recipients from display, cached email, envelope or existence
  of a Bcc flag. Do not persist Bcc or message content.
- POST preflight includes the ordered immutable draft target, source revision,
  expected updatedAt, nullable body revision, attachment revision and ordered
  IDs, explicit canonical To/Cc/Bcc and fresh `real-v1.<UUIDv4>` operation.
  Response is an exact v2 preview. Validate byte-exact current owner/identity,
  source, recipients, subject and body (trim + optional reviewed signature),
  complete canonical thread, ordered file metadata, Bcc count and opaque
  identity/payload/object digests. Independently calculate the length-framed
  preview digest; use the 35-frame golden vector in the upstream spec. The
  provider payload and R2 object pin hashes are server facts, not fabricated
  client claims. Display the complete verified preview before explicit review.
- `RealSendStore.reserve`: at the user-confirmed action, compare the current
  exact saved selection, auth generation, instance and explicitly entered Bcc
  again. Ensure no other pending composition/files/organization/simulation/
  legacy operation and no unsaved local edits in the future coordinator before
  this call. Freeze exact POST UTF-8 bytes with `confirm:true,previewSha256`.
  The durable write-ahead `OperationLedger` stores **only** scope, Owner,
  operation, draft-address-domain and request/preview SHA pins. No password,
  session key, provider ID, Bcc, subject, text, attachments or retry payload.
  The exclusive pending slot prevents another operation for this Owner.
  This reuses the existing single-main-app ledger: all writes and recovery
  are MainActor serialized; do not share this root with an extension or
  independent process.
- The result is a live-only `RealSendHandoff`; burn before handing the one
  POST request to the authenticated transport, rechecking the exact current
  saved selection, Bcc and auth generation at `take`.
  The transport must submit **once**, with no retry, redirect, auto-resubmit,
  alternate operation ID or endpoint. A cancelled or superseded handoff
  remains pending rather than silently permitting another send. A recovered
  operation cannot reconstruct a POST. Only `store.lookup()` constructs GET
  `/api/workspace/composition/v2/send?entityKind=draft&folder=drafts&id=...`
  with the original operation and raw request SHA headers. Use the same
  authenticated Owner and canonical origin; never put private pins in URLs.
- `store.observe` accepts only a strict v2 receipt bound to the durable proof.
  `404 REAL_SEND_UNCONFIRMED`, `503`, authorization failure, transport loss,
  malformed/mismatched receipt or unknown state never release the pending
  proof. No user-visible send success is inferred from a Sent row. Validate
  reserved/claim/handoff/observation ordering and exact allowed evidence.
  A reserved but not consumed draft is frozen on the server; a handoff without
  observation is still unknown. Only terminated accepted/rejected/stopped
  receipts move the proof into permanent draft/operation indices; no repeat
  can be initiated for either. A partially written index is repaired only from
  the exact receipt, not another dispatch. The terminal history may be
  explicitly queried via the exact consumed draft ID, only when both durable
  draft/operation indices match the same scoped proof. It cannot recover
  or authorize a POST, even if a previous app crashed before showing the
  result. Accepted means **provider accepted
  / submitted**, never delivered. Actual delivery verification is separate.

## Verification and remaining gates

Run the feature-enabled Core tests with isolated scratch storage, on a
filesystem that supports the existing ledger backup-exclusion attribute:

```sh
scratch=$(mktemp -d /tmp/flaremail-real-v2.XXXXXXXX)
swift test --package-path FlareMail/Core --scratch-path "$scratch" \
  --disable-sandbox --manifest-cache none --jobs 3 \
  -Xswiftc -DFLAREMAIL_INTERNAL_FEATURE -Xswiftc -DFLAREMAIL_SELF_HOSTED \
  --filter realSend
```

No Apple simulator or network is required for the strict wire, local ledger and
synthetic receipt tests. The independently computed golden preview is
`49822d6c99bfc2eeda2442d915f0a63f1fa0679d0654d44a0dd203ccfa688f4b`;
exact UTF-8 confirmation hash for the test's explicit To/Cc/Bcc wire is
`ff668e55570abd036345b9c4f2dda696b68cfa2f4d28e4ecde7ac200b4cc2746`.
Test coverage includes identity, recipient, signature, Unicode normalization,
thread, object and digest mismatch; invalid raw JSON, capability/session
scope, cancellation, ambiguous states, foreign-owner and duplicate attempt
protection after relaunch. All data is synthetic.

Future route integration, capability/session binding, local editor generation,
independent actual schema-53 HTTP checks with a **mock** provider, real-device
UI review and explicitly authorized isolated PRE/provider acceptance are
separate gates. No actual sender credentials or provider API may be used here.
