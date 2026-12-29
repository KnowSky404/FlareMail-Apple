# Optional macOS Swift ↔ actual local Workerd contract test

This is a cross-component **host contract**, not physical-device, TLS,
production, TestFlight, PRE or actual provider/delivery acceptance. It uses
existing native typed Core APIs and their strict response parsers under the
already separate dormant `FLAREMAIL_INTERNAL_FEATURE`, `FLAREMAIL_SELF_HOSTED`
and `FLAREMAIL_REAL_V2` compile flags. No shipping profile, UI, production
transport, credential or endpoint is changed. The normal Swift test suite
skips this opt-in test.

## Setup and isolation

Prepare an isolated, clean, reviewed FlareMail backend checkout containing the
built Worker and reviewed `scripts/e2e/native-contract-stdio.mjs` bridge.
Follow its build/dependency instructions; do not point the test at an ordinary
live-service config or a directory with provider credentials. The bridge
constructs fresh synthetic schema56 D1/R2/KV, a fake provider and an exact
logical HTTPS origin `https://native-contract.invalid:9443`; the host test
never resolves or dials that hostname. The bridge uses actual local Miniflare /
Workerd dispatch, not fabricated Swift response fixtures. It owns the synthetic
session cookie and never forwards it back into the native test.

For reproducibility record the exact Apple and backend Git commits, Worker
bundle/build versions, Swift SDK, and the bridge's aggregate finish counters.
The local test launches only the fixed backend script with `node`, a fresh
private scratch HOME/TMPDIR and a small explicit environment (no inherited
keys, account or proxy configuration). The child must emit the reviewed
`FM_CONTRACT_V1` NDJSON protocol; host limits frames, calls and runtime,
rejects arbitrary URLs, methods, headers, and all unexpected responses, and
closes its child and scratch after completion or failure. Logs do not record
raw request/response payloads, credentials or hidden recipients.

Build first without running the opt-in test, then execute it in a process
sandbox that denies external network egress; only local loopback required by
Miniflare/Workerd is permitted. Example for macOS (use the actual isolated
backend checkout path):

```sh
scratch=$(mktemp -d /tmp/flaremail-native-contract.XXXXXXXX)
swift build --build-tests --package-path FlareMail/Core --scratch-path "$scratch" \
  --disable-sandbox --manifest-cache none --jobs 2 \
  -Xswiftc -DFLAREMAIL_INTERNAL_FEATURE -Xswiftc -DFLAREMAIL_SELF_HOSTED \
  -Xswiftc -DFLAREMAIL_REAL_V2
FM_NATIVE_CONTRACT_STDIO=1 FM_NATIVE_CONTRACT_BACKEND_ROOT=/absolute/isolated/backend \
  /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*) (allow network-inbound (local ip "localhost:*")) (allow network-outbound (remote ip "localhost:*")) (allow network-bind (local ip "localhost:*"))' \
  /usr/bin/swift test --package-path FlareMail/Core --scratch-path "$scratch" \
  --disable-sandbox --manifest-cache none --jobs 2 --skip-build \
  -Xswiftc -DFLAREMAIL_INTERNAL_FEATURE -Xswiftc -DFLAREMAIL_SELF_HOSTED \
  -Xswiftc -DFLAREMAIL_REAL_V2 --filter nativeWorkerdRealV2LostConfirmationContract
```

Do not bypass a sandbox denial; report that local Workerd execution is
unavailable on that host. The Swift host adapter additionally requires the
fixed origin and exact route/method allowlist. It validates actual v2 response
headers with the existing Core private/no-store same-URL JSON response fence
and actual binary export bytes/headers with the existing typed verifier. This
explicit test seam does not verify the product `URLSession` or TLS itself.

## Acceptance scenario

1. Authenticate a local synthetic session, load the real verified identity
   directory and typed sender choices, freeze a manual draft with explicitly
   entered synthetic To/Bcc, and create through the native typed endpoint.
   Reserve only the original operation/digest locally. Verify actual receipt.
2. The bridge removes the synthetic transient V1 receipt using its fixture-only
   control; the durable v2 exact original-operation GET must still return the
   same active manual draft. Revalidate the actual selection before finishing
   the native create ledger. This exercises durable recovery after fixture
   pruning, not a claim that real time elapsed 24 hours.
3. Save an explicit body edit with the native typed PATCH/receipt/readback,
   preserving Bcc presence without inferring its contents; add one selected
   synthetic text attachment through the actual binary framed request, strict
   receipt and file readback. Verify actual R2-exported data, exact digest,
   length and private export response headers via native verifier.
4. Read the current manual lineage via the native classifier, exact capability
   and preflight. The real Worker preflight must pass native 35-frame review
   digest, exact canonical visible and explicitly re-entered blind roles,
   signature and attachment checks. Reserve the real native write-ahead proof.
5. Submit exactly one synthetic real-v2 confirmation through the bridge. The
   backend's fake provider commits once, and the bridge returns the actual
   accepted HTTP response. The test adapter deliberately drops that response
   only after the local Worker reply, throwing network loss to the native
   caller. The pending ledger survives; the live handoff cannot be reused.
6. Sign out and create a fresh authenticated native session. Read only the
   original proof's exact receipt, validate its accepted/not-delivered semantic
   and finalize both native history indices. The backend fixture verifies one
   confirm POST, one provider call, one exact receipt GET, accepted/lineage
   facts and zero actual provider egress. No new operation, automatic POST
   retry, fallback, real mailbox or provider access occurs.

The source task remains separable from the actual SwiftUI editor and phone
hardware acceptance. Existing local wire/actor and Worker tests still apply;
this optional joint test narrows only the client/server protocol integration
gap. If the backend bridge is absent, the test is skipped unless expressly
opted in, in which case it fails closed.

Initial paired source validation used backend [candidate 3de3a2e](https://github.com/KnowSky404/FlareMail/commit/3de3a2e58411032e8e817d91cea61e606dfd39f8)
(PR #135), fresh Worker bundle SHA-256
`6927fba0698595839901f450ee5f719be1ce9b19bba0fd8ecddbdee55c4bad01`,
Swift 6.4.4 / macOS SDK 27.3. The opt-in actual host run completed 25 frames,
one mock provider call, one confirm POST, one exact receipt GET, zero actual
provider egress, accepted and manual lineage true; one test passed. The
normal REAL_V2 suite also passed while the optional test was explicitly
skipped. This is a recorded test snapshot, not a fixed startup dependency:
recheck the current approved backend, its actual build and all gates before
subsequent runs.
