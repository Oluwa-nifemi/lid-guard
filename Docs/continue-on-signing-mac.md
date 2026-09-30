# Continue on the signing Mac

The user asked the agent on the other laptop to pull this fix, sign a Release
build, and produce a matching transfer bundle for the new Mac.

## Current state

- Target Mac: Apple silicon, macOS 27.0.1.
- Both regular and administrator `pmset -g` omit `SleepDisabled`. The kernel
  registry reports an explicit `SleepDisabled = No` on `IOPMrootDomain`.
- The installed v3.3 helper runs, but its old text parser rejects the missing
  value. App-to-helper snapshot calls return `unavailable`.
- The fix in `Helper/PMSetAdapter.swift` reads the kernel Boolean through
  IOKit. Missing properties and non-Boolean values still fail closed.
  The fixed `pmset` write commands and session ownership rules are unchanged.
- All 63 package tests passed, including 35 helper tests. The Release build
  reached signing, which failed with `errSecInternalComponent`. The user
  reports that this Mac does not have the usable signing private key.
- The fixed app/helper have NOT been installed or live-tested. Do not claim
  compatibility, deadline restore, or physical closed-lid behavior is verified.

## Pull, build, and package

1. In the other laptop checkout, preserve any local changes. Pull `main` with
   `git pull --ff-only origin main`. Read `AGENTS.md` before continuing.
2. Use that laptop's full Xcode and working Apple Development identity.
   Use the same Team ID for the app and helper. Do not export private keys
   or weaken the helper's caller-signature requirement.
3. Run `swift test`. Build the signed Release pair using the commands in
   `README.md`. Verify both signatures and XPC wire identity with its scripts.
4. Build an UPDATE package for the new Mac, which already has the helper:

   ```sh
   Scripts/build-local-installer.sh /path/to/LidGuard.app TEAMID \
     dist/LidGuard-Helper.pkg Installer/Scripts 3.4
   Scripts/build-local-installer.sh /path/to/LidGuard.app TEAMID \
     dist/LidGuard-Helper-Update.pkg Installer/UpdateScripts 3.4
   Scripts/make-transfer-bundle.sh /path/to/LidGuard.app \
     dist/LidGuard-Helper.pkg dist/LidGuard-Compatibility-Transfer.zip \
     dist/LidGuard-Helper-Update.pkg
   ```

   The ZIP includes both packages and Raycast instructions. On the new Mac,
   install ONLY `LidGuard-Helper-Update.pkg`. Never run both packages on the
   same setup. The first-install package is for Macs without an existing helper.
5. Confirm the app's embedded helper and package payload are byte-identical.
   Send the matching app/update package or transfer ZIP back to the user.

## Finish on the new Mac

Follow `Docs/transfer-install.md` and the update package scripts. End any
owned session first. The update refuses replacement if its ownership record
exists. Do not delete that record or manually bootstrap the daemon.

After administrator approval in macOS Installer, replace the app with the
matching signed build. Quit any running old/translocated copy first. Verify
the new helper connects and reports the explicit kernel normal state.

Run a short owned session. Confirm kernel `SleepDisabled` becomes Yes, then
returns to No on stop and timed expiry. Verify durable expiry with the app
closed. Keep someone able to reopen the lid during physical testing. Leave
normal sleep restored. Preserve externally owned disabled state.

Raycast already has a local `lidguard` extension under
`~/.config/raycast/extensions/lidguard`. Its command opens `lidguard://toggle`.
Recognition and the reported Control-Space hotkey are not verified. Inspect
Raycast Settings before adding anything; do not overwrite its settings or
create duplicate commands. Test one toggle on and one toggle off, then confirm
normal kernel state. The repo also contains `RaycastScriptCommands/` if needed.

No PR was requested. Do not install Zed or Xcode here as part of this task.
