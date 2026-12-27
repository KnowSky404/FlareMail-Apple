# P0 · File privacy and composition acceptance, revision 1

C3 / R3. Apple lead owns build configuration, privacy manifests, release checks, regression tests and documentation. Joint verifier owns only the disposable local Worker harness. Independent reviewer checks the exact diff. Freeze Apple a3522f1198a4057d569eb377c54d28762bccaec905c891d408c6d4a6b9239441 and Web 162607dd55e42255a58ecf8c0a9a5ec639943c4e (schema 50). No Swift behavior, entitlements, transport, signing, sending or production changes.

## P0-M · Match declarations to actual use

[Apple API categories](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) list fstat, fstatat and lstat. Apply the [approved reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) by file scope.

| Target profile | Resource | Required reasons |
| --- | --- | --- |
| Ordinary and SelfHostedInternal | Standard | CA92.1 |
| InternalFeature and InternalOutbound | Files | CA92.1, C617.1, 3B52.1 |

- CA92.1 covers the app-only appearance setting in FlareMailApp.
- C617.1 covers private temporary file and directory checks in ExportLease, including regular-file, owner, inode, size and cleanup checks. InternalOutboundLedger also checks the identity of its app-owned interlock before removal.
- 3B52.1 covers the user-selected Files URL in DraftFileImport. Under coordinated security-scoped access, the importer checks the type, size, identity and modification/change times to detect replacement or changes during a bounded read. These times stay local. The user separately confirms uploading the attachment and its byte count.

## P0-B · Inspect actual products

Build all four Release app profiles separately, unsigned, with one job. Check the version and identifier, ATS, flags, exactly one regular top-level manifest, exact arrays, actual Mach-O imports and action markers. The shared identity directory is required for composition and file validation. Only InternalOutbound may contain the send route. Check its payload type, confirmation, receipt and outbound interlock together with the source guards. Swift may inline the short route literal, so reject it in other profiles when present and never infer permission from its absence. Reject fixture markers. Repeat against the final archive and examine its privacy report before distribution.

## P0-J · Joint synthetic acceptance

Exercise new draft creation, confirmed source-to-draft, draft file changes and single-file export on the frozen schema with synthetic identities and session cookies. Require receipt lookup without replay and explicit export confirmation. Separate Worker, Swift transport and simulator UI evidence. Use a disposable loopback server with external access and Miniflare metadata discovery disabled. Keep real Files providers, lock-screen protection, actual service access, signed artifacts and TestFlight outside this run.
