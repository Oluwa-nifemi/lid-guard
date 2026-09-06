# LidGuard build conventions

1. Target the installed macOS/Xcode toolchain and Apple Silicon; document any narrower deployment target explicitly.
2. Use native Swift and SwiftUI/AppKit APIs; do not introduce Electron or third-party dependencies without approval.
3. Keep the app menu-bar-only by default, with no persistent Dock icon.
4. Use domain names that describe sleep control directly: session, duration, expiry, sleep state, and helper authorization.
5. Treat `SleepDisabled` as external system state; never infer it solely from UI state.
6. Timed sessions must restore normal lid sleep at expiry, including after app relaunch or machine reboot.
7. Indefinite sessions remain explicit and visibly active; do not invent a hidden timeout.
8. Battery cutoff is configurable, defaults to 10%, and ends the session without repeated warnings.
9. Do not require AC power or end a session merely because power is disconnected.
10. Keep privileged code minimal: fixed, validated operations only; never accept arbitrary commands or shell fragments.
11. Preserve a pre-existing externally disabled state and label it accurately rather than claiming app ownership.
12. Prefer small value types, protocols only at real boundaries, and testable pure session-policy logic.
13. Keep menu-bar status visually clear without a countdown in the menu-bar title.
14. Support dark mode, keyboard navigation, accessibility labels, and reduced motion in polished UI.
15. Never change the host Mac's power settings during automated tests or build validation.
16. This is a personal local utility: use proportional security, protecting fixed privileged operations and state integrity without enterprise-grade policy layers or speculative abstractions.
