# LidGuard contributor guide

LidGuard is a native macOS menu-bar app plus a root-owned LaunchDaemon helper.
Keep changes small and preserve the app/helper ownership boundary.

## Layout

- `App/`: SwiftUI menu, setup window, and app-side session model.
- `Domain/`: session duration, persistence, and recovery policy.
- `Helper/`: root helper, durable ownership/deadline record, and fixed `pmset` adapter.
- `HelperProtocol/`: NSXPC-safe shared protocol and reply class; app and helper change together.
- `Infrastructure/`: signed app XPC client and installer/status integration.
- `Installer/`: local administrator package scripts; update scripts refuse replacement while an owned record exists.

## Build and test

```sh
swift test --filter PrivilegedSleepServiceTests
xcodebuild -project LidGuard.xcodeproj -scheme LidGuard -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/lidguard-build \
  -allowProvisioningUpdates build
Scripts/verify-signed-helper-artifact.sh /private/tmp/lidguard-build/Build/Products/Release/LidGuard.app TEAMID
Scripts/verify-xpc-wire-identity.sh /private/tmp/lidguard-build/Build/Products/Release/LidGuard.app
```

Use an Apple Development team configured in Xcode. `TEAMID` is its ten-character
Team Identifier; never commit account emails, certificates, profiles, or keychain data.

## Local release workflow

Build a matching app and local helper package, then use the normal macOS Installer UI.
Do not use `launchctl` manually. Generated content belongs in `dist/` or
`/private/tmp` and is ignored. Before committing, inspect staged files for build
products, local reports, credentials, package artifacts, and Xcode user state.
