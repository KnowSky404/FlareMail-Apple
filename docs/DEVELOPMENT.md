# Development

This repository currently contains documentation and development policy only. The Xcode project, test targets and CI are not yet established.

## Environment

- macOS and a stable Xcode compatible with the installed Apple SDK (verify versions with `xcodebuild -version`, `xcode-select -p`, `swift --version`).
- Git; Swift 6 language mode and Swift Package Manager are the initial direction.
- iOS 18.0 is the proposed deployment minimum; confirm it against the actual SDK.
- Linux/VPS can edit source and test portable Swift modules once present, but cannot build SwiftUI or run iOS simulators.

## Bootstrap next

Create a standard Xcode iOS App project named FlareMail with SwiftUI and Swift; include unit and UI test targets, share the scheme, set the initial version 0.1.0 and proposed bundle identifier com.knowsky404.flaremail, without hardcoding a developer team or committing signing material. Commit the project and lockfile for resolved application dependencies when applicable. Add an actual build/test workflow only when the project and scheme exist; use a macOS runner and simulator availability checks, minimal permissions, no secrets for PR tests and pinned/reviewed actions. Verify with an unsigned simulator build and test.

## Git workflow

```sh
git clone https://github.com/KnowSky404/FlareMail-Apple.git
cd FlareMail-Apple
git status --short
git fetch origin --prune
git worktree add -b feat/native-foundation ../FlareMail-Apple-native origin/main
```

Choose a unique task branch/worktree; preserve any existing work. Follow [AGENTS.md](../AGENTS.md) and [CONTRIBUTING.md](../CONTRIBUTING.md).

Once the Xcode project and scheme are established, the expected validation commands are:

```sh
xcodebuild -list -project FlareMail.xcodeproj
xcodebuild -showdestinations -project FlareMail.xcodeproj -scheme FlareMail
xcodebuild -project FlareMail.xcodeproj -scheme FlareMail \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
# Select an available simulator UDID from -showdestinations:
xcodebuild -project FlareMail.xcodeproj -scheme FlareMail \
  -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" test
```

These are planned commands, not current successful build evidence. Set SIMULATOR_UDID to an installed destination before testing. Record Xcode/SDK versions, test results and candidate SHA. Real-device, integration and release testing require separate evidence.

## Backend testing

Inspect upstream at a pinned commit. Start with mock responses and synthetic fixtures; do not assume remote Preview is isolated. Obtain explicit permission for real service connections, writes, delivery, migrations or deployment. No production credentials or personal data in fixtures, logs or screenshots.
