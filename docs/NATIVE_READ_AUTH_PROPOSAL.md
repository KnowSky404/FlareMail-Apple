# Native read authorization proposal

Status: design checkpoint only. No server or Apple authentication changes are
approved or implemented here. Maintain the existing offline app until both
server and client have reviewed a usable contract.

## Evidence and unresolved decision

Web main at `c655e89ef8be342c4e8fa49be99f45209bbc7076` was inspected as source,
not as a deployed service. Its
[request hook](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/src/hooks.server.ts)
checks the edge Access assertion's issuer, audience and allowed subject before
binding the configured stable Owner; local mode uses a workspace cookie. The
[workspace session route](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/src/routes/api/workspace/session/%2Bserver.ts)
returns a browser workspace snapshot, rejects local sign-in in Access mode,
and revokes the browser session on logout. The
[workspace read guard](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/src/lib/server/workspace-api.ts)
requires that request-local session. The separate
[MCP contract](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/MCP.md)
uses a different bearer audience, consent flow and scopes; it is not an Apple
session.

No native session contract was identified at that revision. The blocking
decision is whether the target Access policy permits a documented native
browser-mediated authorization journey **and** protected API reads without
copying browser cookies or excluding routes from Access. Before selecting a
provider or any route, review that flow against the target edge policy and prove
it on an isolated deployment with synthetic data. If it is unsupported, keep
the native app offline; do not treat credentials for another audience as a
fallback. Local-password mode remains out of scope for the first integration.

## First server/client boundary

1. **Identity and origin first.** Keep browser sign-in and explicit Owner
   consent in a system browser, not a credential-capturing view. Use an
   established authorization implementation with strict callback binding
   and one-time, short-lived authorization; reject replay, wrong callback,
   wrong instance and mismatched issuer/audience/Owner. The server derives
   Owner identity and capabilities. Never accept identification supplied by
   the client as authority. The test instance retains the same edge protection.
2. **Minimal read session.** A successful exchange exposes a version,
   stable opaque instance and Owner identifiers, expiry, and explicit read
   capabilities for mailbox, inbound detail and sent text. Unsupported
   protocol versions and unavailable capabilities stay unavailable; the
   app does not infer them from a successful browser login. No automatic
   background refresh in the first slice. Reauthorization and scoped sign-out
   or server revocation are explicit.
3. **Read surface.** Preserve the [observed read payloads](READ_ONLY_CONTRACT.md),
   including the distinct inbound and sent routes, subject to server-side
   Owner checks on each read. Do not globally add native credentials to the
   browser workspace middleware: grant only the needed reads, with a
   distinctly scoped authorization context. A read scope must not grant
   sending, attachments, HTML, settings or MCP access. Endpoints, token
   format and lifetime values are deliberately not set by this proposal.
4. **Apple state.** Accept only the normalized HTTPS instance authorized for
   that session; manually reject redirects and never retry across origins.
   A protected, instance/Owner-scoped credential lives in Keychain when a
   supported flow exists. Clear it, pages, cursors and selection on sign-out
   or expiry; cancel outstanding requests and discard late results. Do not
   persist mail or log credentials, query text or message bodies by default.
   Keep expiry, denial and retryable failure separate without retry loops.

## Verification and ownership

X denotes a direct dependency. 0 denotes no direct dependency. Each row is an
acceptance gate, not a result.

| Requirement | Edge/browser proof | Scoped server session | Apple state and transport | Isolated fixture acceptance |
| --- | :---: | :---: | :---: | :---: |
| N1. No Access weakening; wrong callback/issuer/audience, wrong Owner and replay fail | X | X | X | X |
| N2. Unknown version or missing read capability disables that flow | 0 | X | X | X |
| N3. Owner-scoped mailbox and both text types; foreign IDs and writes denied | 0 | X | X | X |
| N4. Expiry/revocation/redirect does not display stale rows or send credentials to another origin | X | X | X | X |
| N5. Logout and relaunch have no leftover credential, cache or mail | 0 | X | X | X |

Sequence: identify a supported edge flow for N1 before server work; prove
authorization behavior independently before Apple integration; then exercise
N2–N5 on iPhone with synthetic test mail. The only intentional loop is
revocation feedback: the server invalidates a session and the Apple app
reconciles its in-memory state. Test both ends without accepting the client's
state as an authorization decision. Each server change and live-environment
test needs separate authorization. This proposal pins source evidence only;
none of the five gates are marked as passed.
