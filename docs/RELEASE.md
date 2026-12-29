# Native release policy

This repository has one release unit: the FlareMail iPhone app. Its public
contract covers supported iOS versions, supported account and inbox behavior,
privacy and local state expectations, and compatibility with the documented
FlareMail API. The local Swift package is bundled, not published separately.
The Worker/Web repository is a different release unit.

[VERSION](../VERSION) is the single authoritative version, parsed as strict
SemVer 2.0.0. Both Xcode configurations project its numeric core into
`MARKETING_VERSION` / `CFBundleShortVersionString`. Prerelease and build
metadata remain in the source version and proposed Git tag (`v<VERSION>`);
they are not Apple marketing-version fields. Apple's positive integer build
number (`CURRENT_PROJECT_VERSION` / `CFBundleVersion`) is separate; check the
distribution channel's latest build before allocating a number. Updating this
policy does not bump either version or grant release authority.

Review the highest-impact change manually since the previous stable release.
Before 1.0.0, bump minor and reset patch for breaking changes, features or
deprecations; bump patch for compatible fixes alone. From 1.0.0, breaking
changes bump major, compatible features/deprecations bump minor, and fixes
alone bump patch. Document any migration, rollback and changes to the public
contract. Prereleases rank before the corresponding stable version; numerical
identifiers compare numerically and metadata does not affect precedence.
Never overwrite or retag published history. Unknown historical tags block
preflight pending explicit reconciliation.

Routine local and CI checks verify source metadata and the validation tests:

```sh
python3 scripts/release_preflight.py
python3 -B -m unittest discover -s scripts -p 'test_release_preflight.py'
```

There is no release publishing workflow or established tagged/changelog
history at adoption. Before an authorized candidate, fetch trustworthy
complete tags (`git fetch --tags origin`), review current distribution history
and notes for the exact source version, and check a real built bundle:

```sh
python3 scripts/release_preflight.py \
  --candidate-tag "v$(cat VERSION)" --ordinary-app /path/to/FlareMail.app
```

That ordinary-bundle command is read-only and checks the proposed tag against
the locally fetched native release line plus its version and exact required-reason
manifest. `--info-plist` remains a version-only check; internal profiles use
their dedicated artifact gates. The app-private appearance preference requires
`CA92.1` (UserDefaults) in every profile. InternalFeature and InternalOutbound also declare
`C617.1` for container files and `3B52.1` for files selected by the user.
See [file privacy and artifact checks](FILE_PRIVACY.md). This is not App Store privacy approval. Run it again against current release history
before publication; it cannot reserve a version or query App Store Connect.
The read-only `Version checks` workflow may also validate a proposed tag on
`main` against complete Git history. CI has no distribution credentials and
does not validate a signed artifact or allocate a build number. Required status checks and authorized distribution
workflow remain owner decisions.

DEV uses local fixtures and mock data. PRE refers to acceptance of a specific
integrated candidate, not a required suffix or a deployment on every push.
Record the source SHA/tree, build inputs, artifact digest, authorized isolated
device/environment and acceptance. A changed integrated candidate requires new
evidence where affected. PRO/App Store distribution requires explicit Owner
authorization, signing and independent release/security review. An unsigned
simulator build does not prove device acceptance. Never use real mail or
production credentials to validate a candidate without separate authorization.

## First internal TestFlight milestone

The offline sample app is useful for checking the archive and signing pipeline,
but is not a mailbox beta. The first tester build should support signing in
with the isolated PRE instance's normal account, reading its synthetic inbox
and a message, signing out, and confirming a subsequent relaunch cannot
display the retired session's data. Reuse verified native candidate source
rather than assuming it is on main. Verify rejection of expired sessions,
including late responses, and no production fallback. Do not use live mail,
restore a browser session, or include sending or other mailbox writes in this
candidate.

Record the exact native SHA and PRE server SHA, the authorized isolated
environment, clean and relaunch results, and code/security review outcomes.
Keep unsigned build, signed distribution archive, Apple processing and tester
installation as separate evidence. The artifact must not bundle a real
credential, live mail or private development configuration. Check the exact
archive's privacy report against its actual behavior and resolve any export
compliance question before tester distribution.

Check the existing App Store Connect record and bundle ID, current highest
build number, valid distribution identity and matching distribution profile.
For this first build choose Xcode's TestFlight Internal Only distribution,
and verify the intended testers and any automatically distributed groups
before upload. This route does not permit public or external testing. See
[Apple's internal tester guide](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/).
A successful upload is not verification of installation; record the private
tester acceptance separately.

Use the existing opt-in `Config/SelfHostedInternal.xcconfig` with the
ordinary `FlareMail` scheme and Release configuration to produce the
**real read-only self-hosted candidate**. This is distinct from normal Release
and both synthetic profiles. It requires reviewing an explicitly entered HTTPS
origin before asking for ordinary account credentials; there is no embedded
server. The candidate rejects redirects and uses an isolated ephemeral cookie
store. Its only writes are the session login and logout operations. The real
authenticated Sent text fallback is excluded from this build, as is synthetic
draft practice. Server authorization remains authoritative.

```sh
xcodebuild -project FlareMail.xcodeproj -scheme FlareMail -configuration Release \
  -xcconfig Config/SelfHostedInternal.xcconfig \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath <local-output> \
  CODE_SIGNING_ALLOWED=NO build
python3 scripts/release_preflight.py --self-hosted-app <local-output>/Build/Products/Release-iphonesimulator/FlareMail.app \
  --private-host-denylist <external-local-file>
```

All self-hosted, internal-feature and internal-outbound artifact checks
require a local file outside the repository with one literal ASCII DNS
hostname per line (including every prior private test or PRE hostname).
Keep this file private and untracked; never put its contents in a command
line, PR, log, fixture or release artifact. Missing, empty or invalid files
fail closed; executable strings, imported symbols and raw bundle resources are checked
without revealing excluded values. Generic fixture sentinels remain built in.
Use synthetic `.invalid` hostnames only for synthetic test runs. The version-only
preflight does not require this file. This check cannot infer whether the
operator's private list is complete.

The binary preflight is a sentinel check, not a comprehensive credential
scanner or permission proof. For distribution, also inspect the exact source
configuration and archive and record protected, same-origin transport, no
unexpected services or entitlements, test-account authorization, and the
release gates above. Native transport has passed real-worker local HTTPS
verification (see [acceptance](SELF_HOSTED_ACCEPTANCE.md)); this does not
establish a hosted interop run or physical iPhone acceptance.

For the synthetic UI smoke test only, run Xcode with
`-xcconfig Config/FixtureInternal.xcconfig`. The normal build does not select
this screen. Enter the fixture credentials shown on screen, open the bundled
inbox message, then sign out. This path never connects to a server. Do not
upload the fixture-only artifact as the first usable internal mailbox build;
it verifies neither the authenticated hosted transport nor device acceptance.

Run the dedicated UI smoke without adding it to the normal application scheme:

```sh
xcodebuild -project FlareMail.xcodeproj -scheme FlareMailFixture \
  -configuration Debug -xcconfig Config/FixtureInternal.xcconfig \
  -destination 'platform=iOS Simulator,id=<disposable simulator ID>' \
  -only-testing:FlareMailFixtureUITests/PREInboxFixtureUITests \
  -parallel-testing-enabled NO test
```

The native AppIcon adapts the owner-approved [Web favicon](https://github.com/KnowSky404/FlareMail/blob/9e0dbaac2a0724c13f33dc9f776c5d6d468a7d46/static/favicon.svg):
the original mark geometry is unchanged. The default icon is an opaque warm-white tile
with deep orange; the dark variant uses a brighter orange mark and transparent background so
iOS can provide the Home Screen appearance. The in-app mark is a template with semantic
color. [Apple asset catalog guidance](https://developer.apple.com/documentation/xcode/configuring-your-app-icon)
defines the system selector; the app's theme preference does not override the system's icon choice.
To regenerate both variants and the template image:

```sh
ASSET=FlareMail/Resources/Assets.xcassets
swift scripts/render_app_icon.swift "$ASSET/AppIcon.appiconset/AppIcon.png"
swift scripts/render_app_icon.swift "$ASSET/AppIcon.appiconset/AppIcon-Dark.png" --dark
cp "$ASSET/AppIcon.appiconset/AppIcon-Dark.png" "$ASSET/FlareMailMark.imageset/Mark.png"
```

## R4 · Release fixture isolation, revision 2

The native release lead owns one change (C2/R3) on the reviewed #103 tree.
Only compilation boundaries, localization resources and artifact
validation change. Preserve the #103 reader, real HTTPS setup, mailbox
permissions, outbound interlock, version and signing. No server changes.

* **R4-1** Keep the ordinary offline mailbox, sample identities and read demo.
  Only this product ships the separate OfflineDemoUI table. Online profiles
  exclude that catalog from the resource build. Keep shared actions in
  Localizable. Omit the synthetic login service and FixtureUI table from every
  iOS Release. The SwiftPM host suite and dedicated Debug simulator fixtures
  must still work, including Chinese UI on both the offline and test screens.
* **R4-2** Exclude the offline mailbox and bundled transport from all three
  online Release profiles. Inspect each actual app, including embedded
  resources, for fixture code, demonstration payloads, test-only labels and
  private hosts. Preserve normal translations, the address review screen,
  profile-specific permissions and the exact privacy manifest.
* **R4-3** Reject contaminated packages without printing excluded hosts or
  file contents. Test both positive and negative controls. Repeat checks on
  the signed archive and exported app before distribution. An unsigned local
  pass does not establish signing, deployment or device acceptance.
