# LidGuard privileged helper: signing, registration, and live verification

## Before registration

1. Set one real Apple Developer Team ID on **both** `LidGuard` and `LidGuardPrivilegedHelper`; keep `com.lidguard.app` and `com.lidguard.privileged-helper` as the matching app/helper identifiers.
2. Build the Release configuration with normal signing enabled (the project deliberately does not disable it). Distribution requires a Developer ID Application signature and notarization for the whole daemon-bearing app bundle.
3. Archive/export the app and place the signed app in `/Applications`. Do not copy the daemon out of the app or use `launchctl`/ad-hoc scripts to install it.
4. Before registration, run `Scripts/verify-signed-helper-artifact.sh /Applications/LidGuard.app TEAMID`. It checks the **embedded** helper path, app/helper identifiers and Team IDs, embedded non-empty team ID, entitlement readability, and helper designated requirement. The helper uses `NSXPCListener.setConnectionCodeSigningRequirement`; unsigned Debug builds deliberately exit before advertising their Mach service.

## Registration and status

Only call `PrivilegedHelperRegistration.register()` after a visible, deliberate UI action. It creates `SMAppService.daemon(plistName: "com.lidguard.privileged-helper.plist")`; macOS may require administrator approval. Map statuses as follows:

- `notRegistered`: show Install/Enable.
- `requiresApproval`: direct the user to Login Items / Background Items in System Settings via `openSystemSettings()`.
- `enabled`: allow normal app-to-helper operations.
- `notFound`: treat the packaged helper/plist as unavailable and do not attempt sleep control.

When the helper executable or launch-daemon plist changes, use `prepareAndUnregisterHelper(using:)`. That asks the helper to quiesce new begins, restore only the caller-owned session, and read back normal sleep before unregistering. If normal cannot be proven, it refuses unregistration and leaves the daemon plus recovery record intact. Then replace the signed bundle and register again.

## Manual live test — isolated and reversible

Automated tests use `FakeAdapter`; they never launch the helper or call `/usr/bin/pmset`. Perform this procedure only on a disposable test Mac after a macOS-version-specific confirmation that `pmset disablesleep 1` / `0` is the correct supported setting for the target OS. The current implementation intentionally does **not** claim that confirmation.

1. Record the initial output of `pmset -g custom` manually, then register/approve the signed helper through the app UI.
2. Start one short app-owned session. Verify the app's observed state comes from the helper, and that the helper's root-owned record identifies that session.
3. Verify expiry/relaunch/reboot calls conditional restore only when the persisted app session ID equals the helper record. Create an external disabled state and verify the app labels it external and does not restore it.
4. Test the battery-cutoff path with an injected battery source where possible. It must make one conditional restore request, not repeated warnings, and must not depend on AC connection state.
5. Exercise the separately confirmed emergency Restore Normal Sleep command once, then verify normal state. Restore the test Mac to the initial state before leaving it unattended.

## Uninstall/reset

First stop an active session only through `restoreAppOwnedSession` with the exact helper-owned ID. Leave externally disabled state untouched unless the user explicitly selects the emergency restore. Then unregister the daemon, disable launch-at-login separately, quit the app, and move the app bundle to Trash. Do not delete the root helper record while an owned session is active; unregister/reset through the signed app first.
