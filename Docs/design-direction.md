# LidGuard menu-bar design direction

## Subject and job

LidGuard is a quiet Mac utility for someone who needs to leave a closed laptop running deliberately, then return it to normal sleep reliably. Its one job is to make the **actual sleep-control state** unmistakable and let the person start or end an app-owned session without turning the menu bar into a timer.

## Tokens

The palette uses semantic names rather than fixed light-only surfaces. They resolve through AppKit system colors, so contrast follows the current appearance.

| Token | Light / dark intent | Use |
| --- | --- | --- |
| `guardInk` | `.labelColor` | primary status and controls |
| `guardQuiet` | `.secondaryLabelColor` | duration and explanatory text |
| `guardSurface` | `.windowBackgroundColor` | settings and menu background material |
| `guardActive` | `.systemMint` | app-owned active state only |
| `guardExternal` | `.systemOrange` | externally disabled sleep / untracked state |
| `guardAttention` | `.systemRed` | helper failure and destructive reset affordance |

Type stays native: `.headline` for state names, `.subheadline` for action groups, `.caption` / `.caption2` for supporting state, and monospaced digits only for a remaining duration. No decorative typeface: menu-bar software should feel at home next to the system clock.

## Layout sketches

The menu is a compact status card followed by the next relevant action. Settings are a conventional Form, not a custom dashboard.

```text
┌ LidGuard ─────────────────────────────┐
│ ◐  Keeping sleep awake                │  ← state seal / signature
│    Until 14:30 · 42 min remaining     │
├ Start a session ──────────────────────┤
│ 15 min   30 min   1 hour   2 hours    │
│ Custom duration…     Until time…      │
│ Keep awake until ended                │
├───────────────────────────────────────┤
│ End Session               ⌘.          │
│ Restore Normal Sleep…                 │
│ Settings…                  ⌘,         │
│ Quit LidGuard               ⌘Q        │
└───────────────────────────────────────┘
```

## Signature element: the lid seal

The status header has a small circular `laptopcomputer` / `lock.fill` seal whose fill changes only with the authoritative state: mint for matching app ownership, orange for external disabled sleep, red for failure, and secondary gray for normal. It is a restrained visual echo of a closed-lid safety seal—not a progress ring or dashboard metric. With Reduce Motion enabled it never animates; otherwise only the transition uses the system’s short, gentle symbol effect.

## Self-critique and revision

The first instinct was a green “shield” card, a countdown ring, and oversized session buttons. That is generic security-dashboard language and would overstate the app’s authority. The revision uses one small lid seal, system materials, normal menu grouping, and text that names ownership precisely. The menu-bar title remains the icon only; time is intentionally confined to the open menu.
