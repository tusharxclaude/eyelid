# OLED Guard

Menu bar app that protects an OLED display from burn-in by blacking it out when idle, without disrupting an active meeting.

## Language

**Blackout**:
The true-black, full-screen overlay shown on a user-selected OLED display once it's been idle past the idle threshold. Dismissed instantly by real input or an Exemption starting. A Manual Blackout ignores the Blackout Policy, but still ends on real input.
_Avoid_: screensaver, dim, overlay (when the overlay itself, not the act of showing it, is meant — see BlackoutController's role)

**Idle threshold**:
The configurable duration of no real input after which a display becomes eligible for blackout.
_Avoid_: timeout, idle timer (the system's built-in idle timer is explicitly not used — see SPEC.md Idle Detection)

**Real input**:
Mouse or keyboard input verified as hardware-sourced (not synthetic, e.g. Amphetamine's cursor-jiggle) via CGEventTap source-PID/source-state checks. Resets the idle clock and dismisses an active blackout.
_Avoid_: user input, activity (too broad — includes synthetic input, which real input explicitly excludes)

**Exemption**:
A condition that suppresses the Blackout Policy while it holds: the Meeting exemption or the Video exemption. Once one ends, the idle clock starts fresh.
_Avoid_: exception, whitelist

**Meeting exemption**:
An Exemption for a meeting presumed in progress, approximated by any input-capable audio device being actively captured. Not "media is playing" — a narrower condition, chosen deliberately (see SPEC.md Feature 1).
_Avoid_: media exemption, mic check (the exemption is the domain condition; mic-active is just its current signal)

**Video exemption**:
An Exemption for an app keeping the display awake for video or slides, read from public power assertions. Keep-awake utilities such as Amphetamine are ignored by default.
_Avoid_: media exemption, playback exemption (it is not media playback)

**Menu Bar Cover**:
Black or dimmed panels over the menu bar strip of protected displays, lifted while the pointer is in the strip. Off by default.
_Avoid_: menu bar hider, overlay (see Blackout)

**Static Area Dimming**:
Optional darkening of bright areas that stay unchanged for a set time, returning when they change or the pointer comes near. Needs Screen Recording.
_Avoid_: dim (on its own, ambiguous with Blackout), screensaver

**Manual Blackout**:
A Blackout the user starts at once, from the panel or ⌃⌥⌘B. Ignores the idle clock and Exemptions; ends on real input after a 1 s grace, or Escape.
_Avoid_: forced blackout, instant blackout

**Blackout Policy**:
The decision of whether blackout should currently be showing, given idle interval, idle threshold, pause state, and meeting exemption. A pure decision, independent of which displays exist or how the overlay is drawn.
_Avoid_: blackout logic, tick (tick is the poll loop that evaluates the policy, not the policy itself)

**Blackout Pause**:
A persistent override that suppresses the Blackout Policy from showing blackout on any display, until explicitly turned off. Distinct from dismissing an active blackout — pause also prevents the *next* one from triggering.
_Avoid_: pause (ambiguous alone — always say "Blackout Pause"), snooze

**Warning**:
The phase shortly before a Blackout, lasting a fixed lead (10s, capped at 25% of the idle threshold), during which selected displays show a countdown in the chosen warning style and end with the Blackout Animation. Real input cancels it instantly; the meeting exemption and Blackout Pause suppress it.
_Avoid_: alert, notification, prewarning (the warning is a phase of the idle clock, not a message)

**Blackout Animation**:
How the picture disappears in the last moments of the Warning (e.g. CRT Power-Off), reaching full black exactly when the Blackout begins. Chosen independently of the warning style.
_Avoid_: transition, fade (the fade is one of the animations)

**Dismiss**:
Ending an already-showing blackout for that one instance — via real input, an Exemption starting, or the Escape key — without affecting whether blackout can trigger again afterward. Dismiss is always instant: the Blackout Animation belongs only to the Warning on the way into blackout, never to dismissal.
_Avoid_: exit, close, hide (hide is the overlay window's mechanic, not the domain action)
