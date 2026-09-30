# Transfer install on another Mac

The transfer bundle must be created from a matching `LidGuard.app` and local
helper package from the same signed build. The bundle script packages the pair;
it does not independently prove that they match.
It targets macOS 13 or later on Apple silicon and is signed with the originating
developer's Apple Development identity.

1. Copy and unzip the bundle on the target Mac.
2. If LidGuard has never been installed there, open `LidGuard-Helper.pkg` in macOS Installer. If replacing an existing helper, end any active LidGuard session first, then use `LidGuard-Helper-Update.pkg`. Complete administrator approval in Installer. Never run both packages on the same setup.
3. Copy the matching `LidGuard.app` into `/Applications` and open it. If the old app is running, quit it before replacing it. The menu-bar icon should appear; an empty cup means normal sleep, and a filled cup means an active session.
4. Verify the helper is reachable in LidGuard, start a short session, and check that normal sleep returns when it ends. Do the first closed-lid check while someone can reopen the Mac.

## Raycast command

1. In Raycast, open Settings (⌘,) → Extensions → Scripts.
2. Click **+** → **Add Script Directory** and select the extracted `RaycastScriptCommands` folder. Raycast watches that folder, so keep the extracted bundle somewhere permanent before adding it.
3. Confirm **Toggle LidGuard** appears under Script Commands. Search for that name in Raycast to run it, or assign a hotkey in the Extensions list.

The command opens `lidguard://toggle`: it starts or ends an indefinite session. It requires the installed LidGuard app and reachable helper. Confirm the menu-bar state after the first use.

This is a local development-signed, non-notarized delivery. Gatekeeper may need
an explicit user decision. It is not a Windows application or public release.
Do not manually bootstrap the daemon with `launchctl` or run `pmset` directly.
