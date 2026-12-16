# Read-only transport boundary

Checked against the local upstream FlareMail commit
`9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46` (routes and server code,
not an authenticated live request).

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
- The fixture boundary models `GET /api/workspace/messages/{id}/body` and
  decodes `data.body` as plain text. This is not a universal detail route:
  the [current pinned API documentation](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/API.md)
  separates inbound text through the owned `/detail` route from workspace
  sent text through `/body`. Model and verify both envelopes before any live
  integration. Ignore attachment links and do not request HTML.
- Both routes use `requireWorkspaceSession`. Upstream builds that session
  from browser cookies or verified Cloudflare Access state. The checked
  implementation does not establish a supported native sign-in or token lifecycle.
  Next verify a reviewed native authorization contract, Owner identity binding,
  authorization expiry and revocation before supplying any live HTTP executor.
  Never copy browser cookies, use a service credential or weaken Access policies.
- The Swift package accepts only an injected authorized GET function. Tests use
  synthetic responses. The app does not supply an executor, follow redirects,
  store credentials or make requests to a FlareMail instance.
