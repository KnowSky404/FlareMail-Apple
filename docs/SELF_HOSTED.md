# Self-hosted internal build

The local opt-in configuration is `Config/SelfHostedInternal.xcconfig`. Do
not use it for the standard Release or the synthetic fixture-only channel.
This work is not yet validated against a real server or approved for upload.

- Enter an exact HTTPS service origin (optionally a port), with no path,
  query, username or password in the address. Confirm the displayed normalized
  origin before the sign-in fields become available. No request is sent during
  review, and changing address discards the reviewed origin. The local build keeps
  the address, password and session only in app memory. It does not import
  browser cookies, retain credentials or follow redirects.
- The local account flow uses a new ephemeral session for every connection.
  Switching address requires retiring the old connection, clearing its inbox
  and selected text, and creating a new transport. Server-side logout
  confirmation can fail; the UI still removes local access and identifies
  an unconfirmed server logout.
- Inbox, Archive and Sent use independent folder pages and cursors. Search is
  explicitly submitted through the Web `q` contract for the selected folder;
  parsing and indexing belong to the server. The local UI fixture matches
  only its synthetic subjects. Inbox and Archive also submit the existing
  `all/unread/starred` filter with a fresh cursor scope. Filtering does not mark
  mail read or modify stars. Sent supports All and Needs attention, using the
  Web `attention` filter rather than reclassifying delivery on-device. A server
  that explicitly rejects this filter leaves the scoped results unavailable;
  All messages loads only if the user selects it. Inbox
  category is not yet supported.
- Inbound plain-text details and the actual envelope recipient (from the
  server, not inferred from the visual To address) use the inbound-only route.
  Attachment names and byte counts from that detail response can be shown, up
  to 32 entries. Labels are bounded and control characters neutralized;
  download URLs and inline IDs are ignored and no bytes are fetched. Sent shows
  a list, but body access is disabled for real connections. The upstream
  shared body handler can fall back to a draft and does not return a source
  discriminator. Only the synthetic UI fixture exercises sent bodies.
  No sending, composing, mailbox flag mutations, attachment fetch, HTML,
  link following, system login or background networking is included.

Contract source inspected: Web commit `c655e89ef8be342c4e8fa49be99f45209bbc7076`,
specifically `src/routes/api/workspace/session/+server.ts` (status, ordinary
password, re-read and revocation), `src/hooks.server.ts` and
`src/lib/server/auth/csrf.ts` (same-origin `Origin` for POST/DELETE), and
`src/routes/api/workspace/mailbox/+server.ts` and
`src/routes/api/workspace/messages/[id]/detail/+server.ts` (GETs guarded by
the existing Owner-bound server session). This does not verify that any
particular deployment matches that source. The client state is never a
source of authority for the server's Owner ID.

Verify using injected responses first. Before the first network test, check
the intended isolated PRE endpoint and Owner fixture, the URLSession cookie
handling with the exact server deployment, and the full UI lifecycle. Do not
test with real mail, production credentials, or any unintended recipient.

The same SwiftUI screen can be exercised without URLSession by using the
separate `Config/SelfHostedUITest.xcconfig`. This configuration accepts only
the fixed synthetic hosts in the XCTest and injects an in-memory service.

```sh
xcodebuild -project FlareMail.xcodeproj -scheme FlareMailFixture \
  -xcconfig Config/SelfHostedUITest.xcconfig \
  -destination 'platform=iOS Simulator,id=<disposable simulator ID>' \
  -only-testing:FlareMailFixtureUITests/SelfHostedInboxUITests \
  -parallel-testing-enabled NO test
```


### Offline compose practice

Only the SelfHostedUITest build exposes Practice drafting. It uses the bundled
sender and plain-text From/To/Cc/Bcc/subject/message fields; its bare-address
subset mirrors the Web draft field limits and permits incomplete drafts.
Display names, identity selection, HTML, attachments, server draft persistence
and sending are not supported. Cancel discards the in-memory form and no
request or success notification is produced. The connected build and normal
Release do not include the practice editor.
