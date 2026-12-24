# Self-hosted acceptance ladder

Keep the ordinary Release, synthetic TestFlight fixture, self-hosted developer
variant, and synthetic UI-test variant distinct. The latter uses the same
SwiftUI screens as the developer variant and an injected memory-only service.
It does not link URLSession on that test path. Do not treat the first synthetic
TestFlight package as a hosted mailbox client.

| Gate | Required evidence |
| --- | --- |
| App source and privacy | Workspace routes and Worker revision pinned; auth / transport isolation review; no real credentials, mail or deployment config in fixtures or artifacts. |
| Swift fixture | Reject raw non-HTTPS, wrong host/port/path/section and stale requests; require normal sign-in, cookie-session readback, same-origin POST/DELETE and canonical origin review; reject previous-folder row taps; reset data after logout or 401. |
| iPhone simulator fixture | Open inbox and next page, scoped search/clear, archive and synthetic Sent body; change servers without bringing old mail or credentials. Use the dedicated synthetic config from [Self-hosted](SELF_HOSTED.md). |
| Real isolated server | Confirm synthetic-only instance identity, normal user sign-in, token/cookie lifetime and revocation, exact TLS certificate trust, no redirects, owner-scoped reads, and no calls to providers with real credentials. For addresses that cannot be reached, fail closed with no alternate-origin fallback. |
| Internal candidate | Verify uploadable exact signed build and privacy; obtain separate scope for upload and the internal distribution audience. Do not enable Sent body without an upstream contract that distinguishes workspace Sent from drafts. |

## Owned Web emulator

The Web repository has `scripts/e2e/start-local.ts`, invoked by its
Playwright configuration. Use only a separately checked-out Web revision,
its pinned Bun lockfile, the project-scoped Wrangler version and a fresh
persistence directory strictly under the runner's required temporary
`flaremail-e2e` prefix. The harness seeds synthetic D1/R2 and selects the
demo outbound provider; do not use a production config or share persistence
with another run. Keep the process on loopback and terminate it at the end.

The default harness serves HTTP loopback. It can help validate the Worker
request contracts, but cannot prove compatibility with the HTTPS-only
native client, the native ephemeral cookie jar or device trust requirements.
Do not weaken ATS, trust arbitrary certificates, or alter system trust to
pass this gate. For a real native connection test, use an explicit,
authorized, trusted TLS deployment containing only synthetic data.

At initial inspection the Mac had no installed Web dependencies for the
pinned revision and the required dependencies were not in the Bun cache.
A frozen anonymous registry fetch also failed DNS. Nothing was installed
from an alternate registry, and no local Worker or external PRE was started.

## Disposable native HTTPS protocol fixture

Run `python3 scripts/test_loopback_tls.py` on macOS to exercise the actual
native URLSession with an ephemeral localhost certificate and synthetic
Worker-shaped responses. The test target anchors only its own URLSession
challenge to that certificate and inherits the same redirect rejection as
the ordinary transport. It does not add certificates to Keychain, modify
ATS, or open a public tunnel; the listener binds IPv4 loopback and closes
at test completion. Unauthenticated probes, two separate cookie jars,
POST session readback, inbox, owner-wide zero-count metrics and body reads, two distinct logout
revocations, and nonfollowing of a redirect are checked without outputting
cookie values. The fixture proves transport mechanics, not real Worker D1
behavior, app installation, or integration with any hosted instance.

### Pinned Web Worker, local HTTPS (Apple Foundation)

The actual Web checkout at
`c655e89ef8be342c4e8fa49be99f45209bbc7076` can serve its existing E2E
fixtures using local Miniflare D1/R2. Use its pinned `cf 1.0.0-rc.1`
and isolated persistence, and bind only `127.0.0.1`. The stock E2E
self-signed certificate has a CA extension which is not valid as an Apple
SSL leaf; use a temporary certificate with IP SAN 127.0.0.1,
`CA:FALSE`, and `extendedKeyUsage=serverAuth` via the E2E TLS
certificate/key file variables. Never change system trust.

On an existing, seeded, disposable Web loopback (not a hosted environment)
provide its certificate in DER form to the exact scoped test:

```sh
FLAREMAIL_REAL_LOOPBACK_ORIGIN=https://127.0.0.1:<port> \
FLAREMAIL_REAL_LOOPBACK_CERT=<temporary-cert.der> \
swift test --package-path FlareMail/Core -Xswiftc -DFLAREMAIL_LOOPBACK_TLS_TEST \
  --filter actualWorkerLoopbackValidatesReadOnlyNativeLifecycle
```

This verifies normal fixture sign-in, authenticated list/search and owner-wide unread count, inbound
plain-text and envelope recipient, attachment metadata, unchanged unread
state, and local clearing after logout. A read-only aggregate over the
isolated D1 sessions confirms server-side revocation without retrieving
session values. The native task metrics assert exact HTTP methods and paths;
there is no attachment download, tracker fetch, or mailbox mutation. This local test does not verify external DNS, Cloudflare
edge behavior, installed-device TLS, or hosted deployment configuration.

### Draft save contract (test-only)

Web `c655e89` authenticates `POST /api/workspace/drafts` against the
workspace mailbox session and checks draft ownership. Updating an existing
draft uses its returned `message.sentAt` as `expectedUpdatedAt`; conflicts
return HTTP 409/`DRAFT_CONFLICT`. The Debug-only loopback contract sends only
small inline plain-text test drafts after an explicit call, never requests an
overwrite, and does not retry a lost response or adopt a conflict's revision.
The test deliberately omits recipient and sender changes, uploads, large
canonical body replacement, and sending. There is no user-facing integration
or hosted endpoint. Check with:

```sh
swift test --package-path FlareMail/Core -Xswiftc -DFLAREMAIL_LOOPBACK_DRAFT_TEST
```

With the pinned, synthetic Web worker running on validated loopback TLS,
this concrete two-session integration additionally verifies authenticated
create, owned read, an explicit second writer advancing the revision, a
stale save rejected by the real CAS, no automatic retry, and preserved
newer text. Set `FLAREMAIL_DRAFT_WORKER_ORIGIN` and
`FLAREMAIL_DRAFT_WORKER_CERT` to the loopback URL and its DER certificate
and run with both `-DFLAREMAIL_LOOPBACK_DRAFT_TEST` and
`-DFLAREMAIL_LOOPBACK_TLS_TEST`, filtering
`actualWorkerDraftConflictRetainsNewerOwnedText`. Both sessions are of the
same single synthetic Owner; this is not a cross-Owner account test.

### Explicit save UI, synthetic Debug only

`Config/DraftSaveUITest.xcconfig` deliberately combines both test flags.
The separate practice screen uses an injected in-memory transport with
the same draft contract adapter, without URLSession, hosted writes,
attachment handling or sending. The fixture simulates a second writer.
The first conflict preserves the entered text and disables saving; the
user may cancel reload or explicitly replace the form with server text and
subject. No conflict revision is silently adopted.

```sh
xcodebuild -project FlareMail.xcodeproj -scheme FlareMailFixture \
  -configuration Debug -xcconfig Config/DraftSaveUITest.xcconfig \
  -destination 'platform=iOS Simulator,id=<id>' \
  -only-testing:FlareMailFixtureUITests/SelfHostedInboxUITests/testSyntheticSaveConflictKeepsTextUntilExplicitReload \
  -parallel-testing-enabled NO test
```

### Explicit read/unread contract (test-only)

Web `c655e89` authorizes `POST /api/workspace/mailbox/mutate` using its
workspace mailbox session and constrains selection to Owner and section.
The Debug-only triage experiment sends one owned inbound Inbox ID with
`threadScope=selected` and no thread keys; its fixed session must be the
same cookie jar that fetched the row. Opening/reading never changes status.
The iOS Release candidate contains none of this test path.

Set `FLAREMAIL_TRIAGE_WORKER_ORIGIN` and `FLAREMAIL_TRIAGE_WORKER_CERT` to
a disposable, seeded loopback Worker and its DER certificate. Run the
`actualWorkerExplicitReadAndUnreadUseOwnedInboxRows` Swift test with
`-DFLAREMAIL_LOOPBACK_TLS_TEST` and `-DFLAREMAIL_LOOPBACK_TRIAGE_TEST`.
The integration checks granted transitions, readback, cross-client
provenance rejection and logout retirement. This test does not exercise
star/archive, an independent Owner account, or a hosted mailbox.

The same narrow transport also validates star, unstar and archive on an
explicitly selected inbound Inbox row. Each receipt must describe its
requested state and only an archive may contain the exact Inbox → Archive
movement. The integration checks starred listing, unstar removal,
unfiltered Inbox removal, Archive readback and stale Inbox rejection.
Web search can still include a matched archived message, so Inbox removal
is tested separately without search. The same pinned endpoint and narrow
selected-row scope now allow unarchive only from Archive. The receipt requires
an explicitly present null archivedAt and exact Archive → Inbox movement with
preserved read/star state. The real loopback test checks Archive removal, Inbox
readback, cross-client refusal and stale archived-row rejection.
Use the same local TLS setup with `FLAREMAIL_STAR_WORKER_ORIGIN` and
`FLAREMAIL_STAR_WORKER_CERT`; select
`actualWorkerExplicitStarUnstarArchiveUseOwnedInboxRows`. Before starting
that disposable fixture, append `scripts/fixtures/native-archive-second-row.sql`
to the seed in the isolated Web E2E harness: the stock deep-link fixture is
not a managed mailbox row, so the extra test-only assignment ensures there
are two independent archived inbound rows. Never apply it to a hosted D1.

### Synthetic iPhone triage controls

`Config/TriageUITest.xcconfig` is a simulator-only Debug acceptance profile.
Its `127.0.0.1` test address uses an injected in-memory transport; it never
opens a socket. A menu on each owned synthetic inbound Inbox row offers
explicit Read/Unread, Star/Unstar and Archive. It binds the chosen row,
folder, query, filter and page epoch; in-flight actions cannot be
duplicated. Apply no optimistic result: confirm only after the same-scope
response and refresh. Archive exposes only Move to Inbox after explicit confirmation; no Inbox-only
read/star actions are added there. No Delete, bulk mutation or send capability
is provided by this test profile.

### Explicit new compose with fake delivery (test-only)

For pinned Web `c655e89`, run the seeded disposable loopback Worker with
`scripts/fixtures/native-fake-delivery-wrapper.ts` copied to the isolated
checkout's `worker/` and selected as its development entrypoint. It exports
only HTTP fetch, denies all routes except test attestation/session/send,
rejects non-loopback and any configuration other than development with
the fake gateway enabled, and limits the payload to the fixed synthetic
sender/recipient, subject and text. Leave cron empty and keep production
configuration and secrets out of the process. See the TLS setup above.
No external delivery is performed.

Set `FLAREMAIL_SEND_WORKER_ORIGIN` and `FLAREMAIL_SEND_WORKER_CERT` and run
`actualWorkerFakeComposeYieldsOneReceiptForExplicitReplay` with Debug
`-DFLAREMAIL_LOOPBACK_TLS_TEST -DFLAREMAIL_LOOPBACK_DELIVERY_TEST`. The
native adapter verifies fake mode before every POST; a replay is explicit
and uses the same frozen encoded bytes and key. An acceptance receipt must
come from the fake provider and identify the authoritative managed sender,
recipient and persisted message. Web may return an existing receipt before
reevaluating changed payloads, so never attach an old key to edited content.
This does not validate reply threading, Bcc privacy, attachments, draft
conversion, real provider delivery, or any release distribution.

### Owned single-recipient fake reply

In the same disposable wrapper profile, use `FLAREMAIL_REPLY_WORKER_ORIGIN`
and `FLAREMAIL_REPLY_WORKER_CERT`, and select
`actualWorkerFakeReplyUsesOwnedEnvelopeAndThread`. The native test first
opens one pinned Owner-only inbound detail, then requires the fixture's
managed envelope sender identity, single RFC Reply-To recipient and original
message ID. The exact reply payload and exact Subject/Body of both supported
requests are independently checked by the wrapper. Bcc and Cc are not
sent by the client and the wrapper rejects either field. This is a test of
omission, not an explicit Bcc or downstream provider MIME test.

Redacted aggregate evidence for the repeatable loopback run:

| Synthetic scope | Messages | Fake attempts | Accepted fake receipts | Verified reply scope and empty Bcc | Revoked sessions |
| --- | ---: | ---: | ---: | ---: | ---: |
| Initial new-compose run, one explicitly repeated key | 1 | 1 | 1 | not applicable | 1 |
| Tightened wrapper, compose/replay plus owned reply | 2 | 2 | 2 | 1 | 2 |

Both queries were read-only on disposable D1, and the local server, data
and temporary TLS keys were removed after each run. Testing did not
contact any real outbound provider.
