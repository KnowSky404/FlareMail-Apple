# Development

The repository includes a SwiftUI iPhone demo and a local Swift package with Swift Testing coverage.

## Environment

- macOS and a stable Xcode compatible with the installed Apple SDK (verify versions with `xcodebuild -version`, `xcode-select -p`, `swift --version`).
- Git and a Swift 6 toolchain.
- An iPhone simulator running iOS 18.0 or later for the app.
- Linux can run the portable Swift package tests. Use Xcode on macOS for the app build and simulator checks.

## Run and test the demo

Open `FlareMail.xcodeproj`, choose the shared `FlareMail` scheme and an iPhone simulator, then run the app. Open a sample message and use the system Back button to return to the inbox. Both screens show the offline demo notice.

```sh
swift test --package-path FlareMail/Core
xcodebuild -list -project FlareMail.xcodeproj
xcodebuild -project FlareMail.xcodeproj -scheme FlareMail \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The first command runs the package tests independently of the app. If a managed workspace prevents SwiftPM from starting its nested manifest sandbox, retry with `--disable-sandbox --manifest-cache none` for this local package.

Record the Swift and Xcode versions, simulator OS and candidate SHA when verifying a build. Hosted version checks cover release metadata only; hosted Xcode builds, UI automation, physical-device and integration tests remain deferred.

## Git workflow

```sh
git clone https://github.com/KnowSky404/FlareMail-Apple.git
cd FlareMail-Apple
git status --short
git fetch origin --prune
git worktree add -b feat/native-foundation ../FlareMail-Apple-native origin/main
```

Choose a unique task branch/worktree; preserve any existing work. Follow [AGENTS.md](../AGENTS.md), [CONTRIBUTING.md](../CONTRIBUTING.md), [coordination](COORDINATION.md) and the [release policy](RELEASE.md).

## Backend testing

Inspect upstream at a pinned commit. Start with mock responses and synthetic fixtures; do not assume remote Preview is isolated. Obtain explicit permission for real service connections, writes, delivery, migrations or deployment. No production credentials or personal data in fixtures, logs or screenshots.
