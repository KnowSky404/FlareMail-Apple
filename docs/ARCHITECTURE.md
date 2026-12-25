# Architecture

The offline demo is implemented. The server integration and distribution sections below describe proposed work.

## Offline demo

The iPhone app uses one SwiftUI navigation stack. [FlareMailCore](../FlareMail/Core/Package.swift) supplies an immutable inbox of bundled synthetic messages, newest-first sorting and plain-text previews. Both screens consume these values directly. The local package has no remote dependencies and owns its Swift Testing suite. The app has no provider, credential storage, network client, mail cache, or HTML renderer.

Search stays within the selected demo folder. Every whitespace-separated term must match a case-insensitive substring of the sender name, sender address, subject, or the plain-text preview of up to 160 characters. Clearing the query restores the unfiltered list in newest-first order. Retry reloads the current folder and query. Only the latest load can publish results.

## Boundaries

FlareMail-Apple is an independent Swift/SwiftUI application. It communicates with the user's configured FlareMail HTTPS endpoint. The existing Worker owns mail receipt, sending, storage, identity management, AI and authorization. The App does not access D1/R2, Resend, Cloudflare management APIs or MaaS directly. Server repository: [FlareMail](https://github.com/KnowSky404/FlareMail). Upstream API reference: [docs/API.md](https://github.com/KnowSky404/FlareMail/blob/main/docs/API.md).

Target source layout (create directories when there is real code):

| Path | Responsibility |
| --- | --- |
| FlareMail/App | Entry, navigation, lifecycle |
| FlareMail/Core | Provider-neutral models, networking, auth contracts, cache |
| FlareMail/Providers/FlareMail | API DTOs, mapping, provider-specific operations |
| FlareMail/Features | Mailbox, reader, composer, identities, settings |
| FlareMail/Platform | Keychain, WebKit, notifications, sharing |
| FlareMail/Resources | Localization and approved branding |
| FlareMail/Core/Tests | Portable inbox unit tests |
| FlareMailTests / FlareMailUITests | Future contract and UI tests |

Keep provider-neutral interfaces small and driven by actual usage; declare capabilities per provider. FlareMail domain management, routing, delivery state, AI and Telegram remain separate typed extensions. Future Gmail and Microsoft Graph adapters need independent OAuth, sync and semantic mapping; do not force every provider into FlareMail's domain model. No placeholder adapters presented as supported.

## Native authentication

Upstream's browser Cookie/Cloudflare Access/CSRF model is not automatically compatible with URLSession. Evaluate authorization code + PKCE with ASWebAuthenticationSession, short-lived scoped access tokens and rotating/revocable refresh credentials, using Keychain. Both local and Access modes must preserve Owner mapping; prove that edge policy and Worker authorization protect every native route, including attachments. Exact endpoints and token design must be reviewed upstream; do not assume they exist. Avoid service tokens in distributed apps, broad edge bypasses and sharing MCP tokens. Explicit logout/revocation and auth expiry preserve unsent edits safely without replaying mutations.

## Data and rendering

Server is authoritative. Scope IDs by instance, Owner and provider, use cursor pagination, and distinguish stale cache from live data. Start with memory/limited metadata cache; no persistent message bodies or attachments until a separate Data Protection and retention design is approved. Draft conflict and send idempotency must follow upstream contracts. Do not automatically retry uncertain send/delete operations.

The internal P4-H reader projects an explicitly requested server-sanitized document to inert SwiftUI text. It creates no browser, imports no styles or attributes and cannot fetch resources. Any future full HTML renderer would require a restricted WKWebView and verified upstream sanitization; disable script execution and external navigation inside the reader, block remote resources by default, validate attachment/CID ownership and sizes, and open external links only through deliberate user action. Use native plain text where appropriate. Test malicious HTML, tracking images, redirects and account switching.

## Notifications and distribution

APNs requires device registration, revocation, privacy-safe payloads, retry and verified provider transport. Silent pushes and background refresh are best-effort. For publicly distributed clients, never distribute APNs private keys to self-hosted operators; evaluate a minimal privacy-preserving relay separately. No real delivery or deployment is authorized by this document.

The demo project sets `com.knowsky404.flaremail`, version 0.1.0 and an iOS 18.0 deployment minimum. App Store readiness requires real-device testing, review/demo access, privacy disclosures and independent signing/release authorization.

For the fixture-only mailbox and plain-text HTTP boundary, see [Read-only transport](READ_ONLY_CONTRACT.md).
