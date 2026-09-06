# Local development

## Build and test

From the repository root:

```sh
swift test --scratch-path /private/tmp/lidguard-tests

xcodebuild -project LidGuard.xcodeproj -scheme LidGuard -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$PWD/dist/DerivedData" build
```

The Debug configuration deliberately has signing disabled. Its app bundle is produced at `dist/DerivedData/Build/Products/Debug/LidGuard.app`; `dist/LidGuard-Debug.app` is the local handoff copy when present. Debug builds are for source and UI development only. Do not register or install their embedded helper.

The build embeds these structural inputs without activating them:

- `Contents/Library/LaunchDaemons/LidGuardPrivilegedHelper`
- `Contents/Library/LaunchDaemons/com.lidguard.privileged-helper.plist`

The helper exits before advertising its Mach service when the required signed-client metadata is absent, so an unsigned Debug bundle cannot control sleep.

## Behaviour and limits

LidGuard supports app-owned 15-minute, 30-minute, one-hour, two-hour, custom, until-time, and indefinite sessions. It restores only its exact owned session on end, expiry, and recovery, and leaves an externally disabled state untouched. The battery cutoff defaults to 10%, has no AC-power requirement, and can end an owned session once with an optional notification.

The optional lock-prevention prompt/default is intentionally limited. **Always prevent locking** selects a best-effort, process-owned idle-awake assertion; **Allow locking** does not; **Ask every time** prompts at session start. An assertion ends with the app/session and is recreated best-effort after relaunch. It cannot bypass manual Lock Screen, lid password policy, MDM, FileVault, or other security policy.

## Signing and helper approval

For a real install, set one Apple Developer Team on both targets, build and sign a Release app with that identity, notarize the complete bundle, then verify the embedded artifact before registration:

```sh
Scripts/verify-signed-helper-artifact.sh /Applications/LidGuard.app YOUR_TEAM_ID
```

Only after that verification should a person use the app's visible install/enable action. macOS may ask for administrator approval and show the service in Login Items / Background Items. Full details, including coordinated replacement and uninstall/reset, are in [helper-install-and-signing.md](helper-install-and-signing.md).

## Local administrator installer

For a local utility, the reviewed `SMAppService` daemon path requires notarization. The alternative local package installs the already signed helper as a standard administrator-owned LaunchDaemon; it does not invoke `SMAppService`.

Build the signed Release app, then create the package without installing it:

```sh
Scripts/build-local-installer.sh /path/to/LidGuard.app VNZLG43PQ9 \
  dist/LidGuard-Local-Installer.pkg
```

The package payload is limited to `/Library/PrivilegedHelperTools/LidGuardPrivilegedHelper` and `/Library/LaunchDaemons/com.lidguard.privileged-helper.plist`. Its normal LaunchDaemon plist uses an absolute `Program` path and the existing Mach service. Open the reviewed package through macOS Installer and approve its administrator prompt. This package intentionally supports **first installation only**: it refuses to replace a loaded helper, rather than risk changing an active or unknown session. Do not use `launchctl` manually.

## Explicit live one-minute helper test

After a separately reviewed signed app is installed with the local helper, `open -a LidGuard --args --test-one-minute` runs one bounded end-to-end test through the existing `LidGuardMenuModel` and authenticated helper. It first uses the app's emergency restore path to establish normal sleep, starts one custom 60-second session with automatic locking allowed, waits with a five-second margin, and records whether normal sleep was observed before explicit cleanup. It then always uses the same emergency restore path and an authoritative refresh before quitting; if normal sleep cannot be confirmed, it logs the failure and leaves the app running for recovery. It accepts no duration, command, or arbitrary power-setting arguments. Use it only when the user has explicitly approved resetting the current sleep-disabled state and testing a real session.


## Reversible live validation (manual, separate from automated checks)

Do this only on a disposable test Mac, after confirming that the target macOS/hardware supports the documented `pmset disablesleep` behavior. Automated validation must never run `pmset`, register the helper, change lock settings, or perform a closed-lid test.

1. Record the initial power configuration manually and keep the test Mac recoverable.
2. Install the signed app and explicitly approve its helper through the app. Start one short owned session and verify its active/external state.
3. Check expiry, relaunch recovery, battery-cutoff completion, notification, and manual Lock Screen behavior. Confirm the optional idle-awake choice is disclosed and does not defeat manual locking or lid-password policy.
4. Use the app's emergency **Restore Normal Sleep** only for an intentional recovery test; verify normal state afterward.
5. End any app-owned session, unregister through the app's coordinated flow, disable launch-at-login if enabled, and remove the test bundle. Do not manually delete the helper record while a session is active.

This procedure is a manual external gate, not a claim that the local Debug artifact is release-ready.
