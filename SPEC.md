# Eyelid — macOS App Spec (v1 / MVP)

Native macOS menu bar app to protect a 34" OLED ultrawide (Dell/Alienware AW3426DW) from burn-in without disrupting an always-active MS Teams session (kept awake via Amphetamine).

## Architecture

- **Form factor**: menu bar–only background agent (`LSUIElement`, no Dock icon). Not a Screen Saver (`.saver`) module — those run in a separate Space/lock context and can't manipulate other apps' windows.
- **Distribution**: direct, self-signed + notarized `.app`. Not App Store–compatible — required permissions (Accessibility, Input Monitoring) aren't sandbox-safe.
- **Permissions**: Accessibility (read/move/minimize windows) + Input Monitoring (event tap for idle clock). Requested via first-run onboarding flow that explains why each is needed. Screen Recording is optional: asked for only when the user turns on Static Area Dimming or CRT Squeeze, and nothing else depends on it (see `docs/adr/0005-screen-recording-optional-and-on-demand.md`).
- **Permission revoked mid-session**: blocking alert prompting re-grant; affected features pause until resolved.
- **Launch at login**: user choice, presented explicitly during onboarding (not silently defaulted).
- **Debug mode**: hidden, Option-click the menu bar icon → fast-forwarded timers for testing.

## Idle Detection (foundation for blackout)

- Custom idle clock, not the system's built-in idle timer (Amphetamine's "move mouse cursor" feature resets that on purpose).
- Listen-only `CGEventTap` observing all mouse/keyboard events.
- Filter out synthetic input by checking `kCGEventSourceUnixProcessID` per event — accept only events where it's `0` (real hardware); reject everything else. This is an allow-list, not a deny-list keyed to Amphetamine's PID specifically — PIDs are assigned per-launch and aren't stable across an app restart. Cross-check with `kCGEventSourceStateID` (`1` = `kCGEventSourceStateHIDSystemState` for real hardware, `0` = `kCGEventSourceStateCombinedSessionState` for `CGEventPost`-injected events) as a second, harder-to-spoof signal.
- **✅ RESOLVED via POC** (`poc/eventtap-logger/`, 2026-08-12): confirmed Amphetamine's cursor-jiggle events report `sourcePID=<Amphetamine's PID>, sourceStateID=0`; real mouse/keyboard input reports `sourcePID=0, sourceStateID=1`. The two are cleanly distinguishable — Amphetamine does not bypass the event tap via a lower-level API.

## Feature 1 — Idle Blackout

- Trigger: filtered idle clock exceeds threshold (configurable).
- Pre-blackout warning: for a lead of 10s (capped at 25% of the threshold) before the trigger, selected displays show a countdown, then the picture is taken away by an animation that ends in full black exactly at the trigger. The two are separate settings. Any real input cancels both at once (the notch folds back into the top edge, click-through, unless the animation has started); meeting exemption and Blackout Pause suppress them. The overlay is click-through and never activates the app.
  - Warning styles: Notch Countdown (default; grows out of the camera housing where there is one, draws its own notch elsewhere), Edge Glow (amber, gentle pulse in the last 3s, skipped under Reduce Motion), Countdown Beam (a glowing line traces the screen edge once over the lead), Off.
  - Blackout animations: CRT Power-Off (default), CRT Squeeze, Iris Close, Pixel Dissolve, Melt, Venetian Blinds, Warp Out, Fade to Black, None. Reduce Motion replaces all of them with the fade. CRT Squeeze squeezes the real picture and needs Screen Recording; without it, it plays the plain CRT Power-Off animation. The others are drawn with overlays only and need no Screen Recording.
  - Menu bar cover: off (default), dimmed, or black, on protected displays. It covers the menu bar strip with click-through panels and lifts while the pointer is in the strip. Pausing lifts it.
  - Static Area Dimming: off by default; needs Screen Recording. Bright areas that stay unchanged for 2, 5 or 10 min (default 5) darken by 20, 35 or 50% (default 35%), and return on change or when the pointer is nearby. Excluded apps are never dimmed. Frames are sampled at low resolution and compared in memory only; nothing is saved or sent. macOS may show its screen-recording indicator while it is on.
  - Manual Blackout: "Black out now" from the panel, or ⌃⌥⌘B (can be switched off). It ignores the idle clock and exemptions, and ends on real input after a 1 s grace, or Escape. Its animation plays before the blackout, as with the Warning.
  - Optional drifting clock on the black screen (off by default).
- Interface: clicking the menu bar icon opens a small panel (status, pause, displays, preview); the settings window holds everything else, including a gallery of live miniatures. Miniatures and the real overlay share one renderer (`OverlayRenderer`), so they cannot drift apart. The app stays an accessory (no Dock icon) while the window is open. While no display has been chosen, launching opens the settings window so one can be.
- Menu bar icon: greyed out with a countdown to resuming while Blackout Pause is on; a countdown to blackout in the last minute otherwise.
- Overlay: true black (`RGB 0,0,0`) full-screen window — zero photon emission, strictly better than any video loop.
- Scope: **user-selected OLED displays only** (manual toggle per display in prefs — no EDID-based auto-detection; macOS has no public "is this OLED" API, and a lookup table isn't worth maintaining for one monitor).
- Dismiss: any real (filtered) mouse/keyboard input → instant, no fade (OLED pixels switch near-instantly; a fade adds cost with no visual benefit). Animation exists only on the way in, in the pre-blackout warning; dismissal never animates.
- Exemptions: no blackout while an exemption holds. Once one ends, the idle clock starts fresh.
  - **Meeting exemption** — checks whether any input device, not only the system default, is actively captured (`kAudioDevicePropertyDeviceIsRunningSomewhere` via CoreAudio, a public API). Chosen over the originally-considered private `MediaRemote` framework because `MediaRemote` reports *any* media playback (e.g. a YouTube video), which is broader than "in a meeting." Mic-active is used as a proxy for "meeting in progress" rather than identifying the specific app.
  - **Video exemption** — no blackout while an app keeps the display awake for video or slides. Read from public IOKit power assertions (`PreventUserIdleDisplaySleep`, `NoDisplaySleepAssertion`, via `IOPMCopyAssertionsByProcess`). Keep-awake utilities are ignored by default (Amphetamine, KeepingYouAwake, Lungo, `caffeinate`), and the user can ignore other apps. This is not general media playback: an app counts only while it holds a display-awake assertion.
  - **Assumption to verify**: meeting apps (Teams/Zoom/etc.) keep the input device open while locally muted, for near-instant unmute — if an app instead releases the device on mute, muted meetings won't be exempted. Untested against real Teams usage.
- No notification-driven wake (system/app notification sounds already alert you).

## Feature 2 — Auto-Minimize Static Windows

- Trigger: per-window "not interacted with" timer, default 30 min, **duration configurable**.
- Action: minimize (not dim — dimming needs a synced overlay + AX observer + click-through handling; minimize is a single AX action with nothing to desync). **Dim vs. minimize is itself configurable.**
- Scope: universal (all windows, not an allow-list) — but **OLED displays only**, same as blackout. Track each window's current display; re-evaluate if dragged mid-timer.
- Exemption: any app currently using mic or camera is exempt (app-level granularity — no reliable AX signal exists to identify "the call window" specifically within a multi-window app).
- Grace period: configurable countdown warning toast before minimizing, dismissible by interacting with that window. Default on.
- Restore: manual only (Dock click / Cmd+Tab) — no auto-restore on incoming notification/badge, since re-lighting the window defeats the purpose.

## Feature 3 — Manual Override

- Menu bar "Blackout Pause" toggle: pause blackout for 15 min, 30 min, 1 h or 2 h. The last length chosen is remembered. The pause ends by itself, so protection cannot stay off forever. Pausing also lifts the menu bar cover and static area dimming.
- Global shortcut ⌃⌥⌘B for Manual Blackout (can be switched off).
- Exists regardless of how good the automatic signals (mic/camera, MediaRemote) get — guaranteed escape hatch for cases they miss (screen-share-only, clicker-driven decks, unrecognized call apps).

## Explicitly Cut (considered, rejected — keep for context)

| Idea | Why cut |
|---|---|
| Continuous window-position drift/nudge | Redundant — AW3426DW firmware already does always-on pixel shift, logo detection, pixel refresh at zero CPU/GPU cost |
| Full-screen video instead of black | Any video has non-zero average picture level; pure black is strictly better and simpler |
| EDID-based OLED auto-detection | No public "is OLED" API; lookup table of models not worth maintaining vs. a manual toggle |
| Dim (HazeOver/Isolator-style overlay) | Superseded: Static Area Dimming (Feature 1) now dims unchanging areas. Window minimize remains the Feature 2 plan |
| Mac App Store distribution | Incompatible with required Accessibility/Input Monitoring permissions |
| Auto-restore minimized windows on notification | Defeats the purpose of minimizing in the first place |

## Open Risks Requiring a POC

1. ~~**Amphetamine synthetic-input filtering**~~ — resolved, see Idle Detection section above.
2. **`MediaRemote` reliability** — private/undocumented framework; confirm it correctly reports now-playing state for your actual media sources (browser tabs, apps) and monitor for breakage across macOS updates.
