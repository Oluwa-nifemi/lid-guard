# Transfer install on another Mac

The transfer bundle must be created from a matching `LidGuard.app` and local
helper package from the same signed build. The bundle script packages the pair;
it does not independently prove that they match.
It targets macOS 13 or later on Apple silicon and is signed with the originating
developer's Apple Development identity.

1. Copy and unzip the bundle on the target Mac.
2. Open `LidGuard-Helper.pkg` in macOS Installer and complete administrator approval.
3. Drag the matching `LidGuard.app` to `/Applications` and open it normally.
4. Verify normal sleep is on, then start a short session before relying on it.

This is a local development-signed, non-notarized delivery. Gatekeeper may need
an explicit user decision. It is not a Windows application or public release.
Do not manually bootstrap the daemon with `launchctl` or run `pmset` directly.
