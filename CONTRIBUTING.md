# Contributing

Contributions to FlareMail-Apple are welcome. See [README](README.md), [AGENTS.md](AGENTS.md), [DESIGN.md](DESIGN.md) and [development guide](docs/DEVELOPMENT.md).

- Discuss large changes in an issue first. Keep PRs focused and use an independent worktree/branch from a verified base.
- Use Swift/SwiftUI and native platform frameworks by default. Explain new dependencies, compatibility changes and provider-specific behavior.
- Include relevant tests, macOS build evidence and screenshots with synthetic data for UI changes. Clearly mark unavailable verification.
- Update affected docs and localization; do not advertise planned features as implemented.
- Never include credentials, real emails, private attachment content or production identifiers. Report vulnerabilities via [SECURITY.md](SECURITY.md).

PRs require review of the current head and disposition of security findings before authorized merge. Do not force-push shared branches or merge without approval. Contributions are offered under the repository's [Apache-2.0 license](LICENSE); respect third-party licenses and do not copy AGPL server implementation code into this client.
