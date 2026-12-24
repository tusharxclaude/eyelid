# Screen Recording is optional and requested only by the feature that needs it

Static Area Dimming and the CRT Squeeze animation have to read the screen's pixels, which needs Screen Recording. Blackout itself does not. We ask for Screen Recording only when the user turns on one of those features, never at launch. Static Area Dimming compares tiny frames in memory and never saves or sends them. The core blackout, the warning, the exemptions and the menu bar cover must never depend on Screen Recording being granted.

## Considered Options

- **Other ways to see pixels** — rejected: no public API reads the screen's contents without Screen Recording.
- **Make Screen Recording mandatory at launch** — rejected: the core blackout needs only Input Monitoring. Asking everyone for screen capture to enable two optional features is a poor trade, and users who refuse would lose the core app.
- **Ask only when a feature that needs it is turned on** — chosen. Settings show the permission state and an "Allow Screen Recording" button beside the feature.

## Consequences

- A feature that needs Screen Recording is shown as locked until it is granted, and the core features work without it.
- macOS prompts only once; after that the user enables the switch in System Settings. The app may need reopening after the grant.
- macOS may show its screen-recording indicator while Static Area Dimming is on.
