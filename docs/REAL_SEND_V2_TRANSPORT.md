# Dedicated native real-v2 session transport (dormant source)

This tranche does not turn on a product feature, configure any account,
change a build profile, enable real provider calls, deploy an environment,
or release TestFlight. It adds a separate typed session boundary under
`FLAREMAIL_REAL_V2 && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED`.
The new flag is not present in any existing distribution build configuration. The dedicated `InternalFeatureRealV2UITest.xcconfig` is synthetic-only. It is
incompatible with the legacy outbound, draft simulation and loopback TLS
profiles. If the existing synthetic UI fixture profile is compiled with this
flag, real v2 URLSession calls are denied; only its injected fixture exchange
may exercise this source. No generic v2 URLRequest or legacy fallback is exposed.

The authoritative server snapshot for this tranche is
[`FlareMail main 183afebe`](https://github.com/KnowSky404/FlareMail/tree/183afebe570845a634e4a3bf11469c0478859491),
following #117. The actual existing capability, preflight, confirmation and
receipt wire remains unchanged from merged #113; new submission requires the
complete schema 55 and dedicated signed-callback policy. Schema 53/54
submission receipt lookup remains available without a new send capability.
The client does not infer readiness from a schema version. The separate signed
at-least-one-recipient delivery observation is **not** part of these routes;
provider accepted/submitted is not delivered to every recipient. No deployed
server is assumed to have any of these capabilities.

## Coordinator interface

The future editor must hold a fresh, current validated draft selection, a
current verified Owner and the exact current window/editor binding, no local
unsaved changes, and mutually exclusive file/text/create/organization/send
operation locks. Do not infer or persist hidden recipients. Explicitly re-enter
stored Bcc (or explicitly replace/clear and save first) and preserve canonical
To/Cc. The current app connection/window generation is separate from the
actual password session's authenticated UUID returned by `realSendSessionEpoch()`.
Use that session UUID when creating the probe, command and write-ahead review.
Retire the review on editor, account, origin, session or selection changes.

1. `session.realSendCapability(probe, owner:)` validates the exact current
   origin, Owner, auth UUID, and read-only GET. The result cannot grant a
   different session or a sender-specific readiness claim.
2. `session.realSendPreflight(command, owner:)` validates the current epoch
   and explicit roles against the saved typed selection, returns only the
   fully validated `RealSendReview` described in [the Core contract](REAL_SEND_V2_CORE.md).
3. After the user reviews the exact final recipient list, text/signature and
   files, the existing `RealSendStore.reserve` writes the original raw
   confirmation SHA/correlation proof and produces a live-only handoff. The
   coordinator then calls `session.realSendConfirm(handoff,currentSelection:
   generation:bcc:owner:isCurrent:)` once while keeping the editor locked.
   `isCurrent` checks the actual current editor/selection/Owner and operation
   scope on MainActor. It is checked before the handoff and again immediately
   before exchange. Any stale/cancelled/busy request burns the handoff in
   memory; its reservation is not released. The actor and handoff independently
   verify context and pending proof, and the final exact POST bytes must
   match the original request SHA and preview SHA. No automatic POST retry,
   redirect, reconstructed request, provider call or fallback exists in the
   session method. Only one app-level exchange can take a live handoff; the
   server's durable reservation/claim/handoff fence prevents repeat provider
   execution even if network transport retransmits a request.
4. A non-200 confirmation response (except 401) is status-only. Network
   loss, cancellation, stale session or malformed result leave the existing
   proof pending; do not release, resend or use another operation. A current
   401 retires and invalidates the session before checking task cancellation.
   Pass a returned reply to `RealSendStore.observe`. The verified terminal
   receipt binds the original operation; accepted means provider accepted,
   not delivered. Lookup is the only recovery after ambiguous confirmation.
5. `session.realSendLookup(proof, owner:, generation:)` is GET-only and does
   not require capability or current review. The proof must come from the
   exact current Owner+origin store, never a URL, arbitrary state or previous
   Owner. A newly authenticated session generation may query the unchanged
   original operation/request SHA after relaunch. Inspect via `store.observe`
   or `store.observeCompleted` using the exact persisted pending or terminal
   proof. Missing/disabled/unknown response is not evidence of no commit.

## Network and bounds

The real-v2 branch of the existing ephemeral session handles only two precise
paths (`/api/workspace/composition/v2/send/preflight`, `/api/workspace/composition/v2/send`)
with exact method/query/headers/body. Raw URLs, extra paths or query keys,
redirects, receipt headers on POST, old idempotency/auth/cookie headers,
noncanonical typed target/roles and malformed strict JSON fail closed. Existing
transport owns the session cookies; no credentials are transported by the
Core descriptors. Requests carry no-store. Successful responses require exact
same URL, JSON MIME, private/no-store cache policy, no Content-Range, and a
streamed byte cap: capability 4 KiB, preflight 3 MiB, confirmation and lookup
16 KiB. Non-200 response text is not read or retained. A v2 path cannot fall
through to the generic response loader, even if percent-encoded or this flag
is missing. All existing v1 paths, including original attachment metadata and
copy, remain unchanged.

## Local acceptance

Use an isolated SwiftPM scratch directory with flags only for Core tests:

```sh
scratch=$(mktemp -d /tmp/flaremail-real-v2-transport.XXXXXXXX)
swift test --package-path FlareMail/Core --scratch-path "$scratch" \
  --disable-sandbox --manifest-cache none --jobs 3 \
  -Xswiftc -DFLAREMAIL_INTERNAL_FEATURE -Xswiftc -DFLAREMAIL_SELF_HOSTED \
  -Xswiftc -DFLAREMAIL_REAL_V2 --filter realSend
```

All new actor tests inject a local synthetic exchange, never a real URLSession
or provider. They exercise cookie-session login epoch, exact request/response
scope, one explicit confirmation, duplicate/stale/cancelled handoff rejection,
unknown outcome and oversized response, original GET-only recovery with a
fresh auth generation even when capability is unavailable, and 401 retirement
through cancellation. Run with external network denied and genuine local
ledger metadata support. This is not physical Apple UI, actual HTTPS provider,
remote PRE, or real-delivery acceptance. The UI/state integration and its
independent synthetic/physical verification are separate ordered tranches.
