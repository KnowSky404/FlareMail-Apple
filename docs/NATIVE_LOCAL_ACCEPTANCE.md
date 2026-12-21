# Native mailbox acceptance in an isolated local workspace

Source evidence: [FlareMail c655e89](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076).
Its [local config](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/cloudflare.local.json)
uses local D1/R2, local authentication and fake services. Its
[development guide](https://github.com/KnowSky404/FlareMail/blob/c655e89ef8be342c4e8fa49be99f45209bbc7076/docs/DEVELOPMENT.md)
documents migration, Owner bootstrap and synthetic inbound mail. This is not
the deployed Preview and does not establish a supported native sign-in flow.

## Fixture setup

1. Check out that revision in a disposable directory. Follow its pinned tool
   and lockfile requirements. Use its checked-in local configuration and a
   new private `FLAREMAIL_STATE_DIR` for all migration, bootstrap, preview and
   fixture commands. Do not inherit production settings or credentials.
2. Migrate local state and bootstrap a fixture Owner. Bind the Worker preview
   to loopback only (`FLAREMAIL_DEV_HOST=127.0.0.1`), never the documented
   all-interfaces example. Use a unique port and stop the process on exit.
3. Seed synthetic address and message data using the documented inbound
   fixture route and verify the browser's Owner-only read baseline. Use only
   the fake outbound provider if later testing writes. Do not attach a real
   mail account, production resource, public tunnel or Preview.

## Gate before using the native client

The upstream auth hook resolves workspace sessions from browser cookies or
verified Cloudflare Access. The separate MCP OAuth grant is not a native
workspace grant. Prove the standalone native credential exchange, transport
and server enforcement before replacing the existing injected test transport;
do not copy browser cookies, ship local passwords, or widen Access rules.

| Check | Expected result |
| --- | --- |
| Synthetic Owner sign-in and scoped GET | Inbox and selected detail match seeded fixture; no write capability. |
| Wrong Owner or origin, missing or revoked grant | Request denied; no mailbox content crosses the boundary. |
| Expiry during a delayed result | No mail body appears; reauthentication required. |
| Logout and a fresh session | Previous requests and rows are discarded; only fresh scoped rows can be read. |

The Swift fixture covers the client lifecycle independently, without network
or real credentials. Integration acceptance requires an upstream native grant
in a disposable environment; neither this checklist nor the browser baseline
constitutes a live native auth result.
