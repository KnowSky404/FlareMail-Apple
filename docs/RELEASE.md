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
  --candidate-tag "v$(cat VERSION)" --info-plist /path/to/FlareMail.app/Info.plist
```

That command is read-only and checks the proposed tag against the locally
fetched native release line. Run it again against current release history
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
