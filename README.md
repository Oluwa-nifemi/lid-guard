# LidGuard

LidGuard is a macOS menu-bar utility for temporary closed-lid sessions. A
matching root helper owns the system-wide sleep setting, records timed-session
deadlines durably, and restores normal sleep when they expire—even if the app
has exited.

## What works

- Preset, custom, until-time, and indefinite sessions.
- A visible **Restore Normal Sleep** recovery action.
- Durable timed expiry with helper-side retry after an unconfirmed restore.
- External-state detection: LidGuard does not claim or silently reset a setting
  it did not start.
- Optional best-effort idle-awake behavior that does not bypass Lock Screen,
  FileVault, MDM, or lid-password policy.

The current local v3.1 helper was live-tested by starting a 60-second session,
stopping the app, and observing the helper restore normal sleep at deadline.

## Requirements and limitations

- macOS 13+; the current distributable is built for Apple silicon.
- A local Apple Development signing identity is needed to build on another Mac.
- The local package is administrator-installed, development-signed, and **not
  notarized**. Expect normal macOS/Gatekeeper approval prompts.
- This is a macOS utility, not a Windows application.
- Physical closed-lid behavior remains hardware/policy dependent and must be
  tested on the target Mac. LidGuard does not weaken its lock/password policy.

## Build locally

Open `LidGuard.xcodeproj`, choose your Apple Development Personal Team for both
targets, then build Release:

```sh
xcodebuild -project LidGuard.xcodeproj -scheme LidGuard -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/lidguard-build \
  -allowProvisioningUpdates build
swift test --filter PrivilegedSleepServiceTests
```

Replace `TEAMID` below with the ten-character Team Identifier displayed by
Xcode for your signing team:

```sh
Scripts/verify-signed-helper-artifact.sh /private/tmp/lidguard-build/Build/Products/Release/LidGuard.app TEAMID
Scripts/verify-xpc-wire-identity.sh /private/tmp/lidguard-build/Build/Products/Release/LidGuard.app
Scripts/build-local-installer.sh /private/tmp/lidguard-build/Build/Products/Release/LidGuard.app TEAMID \
  dist/LidGuard-Local-Installer.pkg Installer/Scripts 1.0
```

For a helper update, use `Installer/UpdateScripts`; it intentionally refuses
replacement while an owned session record exists. Use macOS Installer for the
package—never manual `launchctl` commands.

## Transfer bundle

To create an untracked bundle from an app and helper package produced by the
same signed build (the bundle script does not independently match them):

```sh
Scripts/make-transfer-bundle.sh /path/to/LidGuard.app /path/to/LidGuard-Helper.pkg \
  dist/LidGuard-Transfer.zip
```

See [Docs/transfer-install.md](Docs/transfer-install.md) for target-Mac steps,
and [Docs/local-development.md](Docs/local-development.md) for development and
test guidance.
