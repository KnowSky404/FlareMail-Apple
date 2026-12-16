# Read-only transport boundary

Checked against the local upstream FlareMail commit
`9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46` (routes and server code,
not an authenticated live request).

- The mailbox route reads `GET /api/workspace/mailbox?folder=inbox|sent`
  with an optional opaque `cursor`; success returns `data.page` with
  message summaries, `nextCursor`, and `hasMore`.
- The body route reads `GET /api/workspace/messages/{id}/body` and returns
  `data.body` as plain text. Ignore attachment links and do not request HTML.
- Both routes use `requireWorkspaceSession`. Upstream builds that session
  from browser cookies or verified Cloudflare Access state. The checked
  implementation does not establish a supported native sign-in or token lifecycle.
  Next verify a reviewed native authorization contract, Owner identity binding,
  authorization expiry and revocation before supplying any live HTTP executor.
  Never copy browser cookies, use a service credential or weaken Access policies.
- The Swift package accepts only an injected authorized GET function. Tests use
  synthetic responses. The app does not supply an executor, follow redirects,
  store credentials or make requests to a FlareMail instance.
