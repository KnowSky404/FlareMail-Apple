# FlareMail-Apple

English | [简体中文](README.zh-CN.md)

An open-source native email client for Apple platforms, built with Swift and SwiftUI. Designed for [FlareMail](https://github.com/KnowSky404/FlareMail), a personal self-hosted email workspace powered by Cloudflare Workers.

## Status

Repository bootstrap. The native Xcode project and working mail features are not implemented yet. No production build or App Store release is available.

## Goals

- Replace the mobile browser workflow with a fast, accessible native mail experience.
- Match FlareMail's web mail workflows and retain its multi-domain, multi-address, AI and delivery management capabilities.
- Connect to a user-configured self-hosted instance without exposing provider secrets.
- Support additional mail providers through independent adapters in later releases.

| Platform / provider | Roadmap |
| --- | --- |
| iOS / FlareMail | Initial development target |
| iPadOS | Adaptive layout target; dedicated validation planned |
| macOS | Future |
| Gmail / Outlook | Future; independent provider integrations |

## Development

See [Development](docs/DEVELOPMENT.md), [Architecture](docs/ARCHITECTURE.md), [Roadmap](docs/ROADMAP.md), [Design](DESIGN.md) and [Contribution guidelines](CONTRIBUTING.md). Native builds require macOS and Xcode; Linux development alone cannot validate Apple SDK code.

## Security

Report vulnerabilities privately according to [SECURITY.md](SECURITY.md). Never attach real email content, credentials or production identifiers to public issues.

## License

[Apache License 2.0](LICENSE). The independent FlareMail server retains its own license; no server implementation code is bundled here.

Maintained by [KnowSky404](https://github.com/KnowSky404).
