# Read-only transport boundary

The [Web baseline](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/API.md)
recorded in [Web parity](WEB_PARITY.md) agrees on the two text routes.
The pinned GitHub route sources at `c655e89` confirm the inbound ID prefix and
the nested and top-level body envelopes, including inbound recipient metadata.
Local contract checks also used FlareMail main
`9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46`. Recheck the deployment before integration. The app supplies no HTTP
executor or credentials. Package tests inject synthetic GET responses.

## Checked reads

- The Swift read boundary models `GET /api/workspace/mailbox` for
  `folder=inbox`, `folder=sent`, and `folder=archive`. The upstream parser
  defaults the section from `folder` and resolves `folder=archive` to the
  archive section of the inbox. Success returns `data.page` with message
  summaries, `nextCursor`, and `hasMore`.
- The boundary sends nonblank search text as `q`. The pinned parser also
  accepts `query` and binds the opaque `cursor` to the same folder, section,
  query, and other filters. The server uses its own search grammar and FTS5
  projection. Offline search uses plain-text matching over sample metadata and
  previews. [API documentation](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/docs/API.md#mailbox-search) · [Route](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/routes/api/workspace/mailbox/%2Bserver.ts) · [Query parser](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/lib/server/workspace/mailbox-query.ts)
- Only `ok: true` with the expected `data` payload succeeds. The
  [mail types](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/lib/domain/mail/types.ts)
  and [page builder](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/lib/server/workspace/mailbox.ts)
  distinguish page section from row folder. Archive rows retain `folder=inbox`.
  Inbox and archive may include workspace rows whose text remains unsupported.

| Summary from this client | GET under `/api/workspace/messages/` | Decoded fields |
| --- | --- | --- |
| Inbound, inbox row, `email:<key>` | [`email%3A<key>/detail`](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/routes/api/workspace/messages/%5Bid%5D/detail/%2Bserver.ts) | `data.detail.body`, `envelopeRecipient` and optional `recipientAddressId` within detail |
| Workspace, sent row | [`<id>/body`](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/routes/api/workspace/messages/%5Bid%5D/body/%2Bserver.ts) | `data.body` |

Keys use the client's conservative 1–128 ASCII letters, digits, underscore
and hyphen allowlist. The detail `messageId` is a mail header. Use the row ID
for routing and the envelope recipient independently of MIME To and Delivered-To.
The local body handler can also resolve drafts. Swift accepts sent rows only.
Neither path falls back to the other, loads HTML or follows attachment URLs.

## Offline session outcomes

The [hook](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/src/hooks.server.ts)
establishes Web workspace state using cookies or verified Cloudflare Access
identity. All three routes require a workspace session. Native authorization
and capabilities are explicit fixture inputs. No native login or capability
endpoint is established by this evidence.

- Check the exact HTTPS origin, Owner, expiry and requested capability before
  dispatch and after suspension. Only this client's rows may open text.
- Signed out, expired or 401 yields `authorizationRequired`. A 401 or explicit
  invalidation retires the client. Denial, a scope mismatch or 403 yields
  `authorizationDenied`. Unsupported sessions, missing capabilities and
  unmodeled row types yield `unsupported`.
- Transient connectivity errors and 408/429/500/502/503/504 yield
  `retryableFailure`. No automatic retry. Cancellation, other transport
  failures, 404, unexpected statuses including redirects and malformed
  successes stay distinct.

## Before enabling live reads

1. Review a supported native flow upstream, including version and capability
   negotiation, callback binding, expiry and revocation. If absent, keep live
   reads unsupported and request upstream work. Never copy Safari cookies,
   repurpose MCP or service credentials, or weaken edge policy.
2. With separate authorization on an isolated fixture instance, verify on
   iPhone that both edge and Worker enforce the intended Owner and origin.
   Exercise sign-in, cancellation, paging, both text routes, foreign IDs,
   redirects, expiry, 403 and revocation without login or retry loops.
3. On logout, revocation or instance change, invalidate the client, cancel
   work and reject late results. Verify removal of scoped Keychain entries,
   session state, URL caches, pages, cursors, searches, selections and text
   before switching accounts and after relaunch. Check logs and persistent
   storage for secrets and mail. These integration checks remain pending.

## Offline presentation prototype

The package also has an in-memory presentation coordinator for
synthetic sessions. It clears previously displayed text on selection or
folder changes, ignores superseded responses, and clears rows, selection
and text on sign-out or when a read reports an expired session. A signed-out
instance is retired. In the existing Inbox's Mailbox menu, **Try read-only
demo** opens a separate sheet using bundled synthetic Inbox and Sent payloads.
Opening a row exercises the actual package read contract. **End demo session**
clears the sheet; close and reopen it to start a new fixture session. The
original offline mailbox and search are unchanged. No live executor is supplied.
