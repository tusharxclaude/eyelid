<img src="docs/images/icon.png" alt="Eyelid app icon: a closed eyelid with three lashes" width="128">

# Eyelid

Your Mac stays awake. Your OLED gets to close its eyes.

Eyelid is a macOS menu bar app that protects an OLED display from burn-in by blacking it out when you step away.

[![CI](https://github.com/tusharxclaude/oled-protection/actions/workflows/ci.yml/badge.svg)](https://github.com/tusharxclaude/oled-protection/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<img src="docs/images/menu.png" alt="Eyelid menu bar panel, showing the time until blackout, a pause button, a switch for each display, and buttons to preview or start a blackout" width="280">

## The story

We are in the era of long-running agents. You give one a task, walk away, and it works for hours. The last thing you want is for your Mac to fall asleep halfway through.

So you install an app like Amphetamine. The Mac stays awake and the agent keeps going. But now the screen never rests either. Your screen saver does not start, because as far as macOS can tell, someone is still there. The same terminal, menu bar and Dock sit in the same place all night.

On an OLED display, that is how burn-in happens.

Eyelid comes to the rescue. When you step away, it turns your OLED fully black, so its pixels are off. It does not put your Mac to sleep, so with Amphetamine running, your agents, downloads and builds carry on. Touch the mouse or a key and everything is back at once.

It works alongside Amphetamine because it only counts real mouse and keyboard input, not the fake movement that keep-awake apps create. It also knows when to stay out of the way: it will not black out the screen while your mic is in use on a call, or while you are watching a video.

## Features

- **Idle blackout** — after a configurable idle threshold, blacks out your selected OLED display(s) with true black (zero photon emission), dismissed instantly by any real keyboard/mouse input or the Escape key.
- **Pre-blackout warning** — for the last 10 seconds, a notch drops from the top of each selected display with a countdown ring. Any real input cancels it. Prefer something else? Pick Edge Glow, Countdown Beam, or Off in the gallery.
- **Blackout animations** — the picture goes out like an old CRT television (or Iris Close, Pixel Dissolve, Melt, Venetian Blinds, Warp Out, Fade to Black, None). CRT Squeeze squeezes the real picture, and needs Screen Recording; without it, it plays the plain CRT animation. Pick one in **Settings → Animations**, a gallery where each plays under the pointer and can be tried full screen. Reduce Motion always gets the plain fade.
- **Meeting exemption** — suppresses blackout while any input device is actively captured (a proxy for "in a call"), so it won't fire mid-meeting even if you're not typing.
- **Video exemption** — suppresses blackout while an app keeps the display awake for video or slides (public IOKit power assertions). Keep-awake utilities such as Amphetamine are ignored by default, and you can ignore other apps. When an exemption ends, the idle clock starts fresh.
- **Menu bar cover** — optionally covers the menu bar on your selected displays, black or dimmed. It lifts while the pointer is over it. Off by default.
- **Static area dimming** — off by default. Bright areas that stay unchanged for 2, 5 or 10 minutes darken by 20, 35 or 50%, and return when they change or the pointer comes near. Excluded apps are never dimmed. It needs Screen Recording; frames are compared in memory and never saved or sent. macOS may show its screen-recording indicator while it is on.
- **Black out now** — blacks out at once from the panel or with ⌃⌥⌘B (you can switch the shortcut off). It ignores exemptions and ends on real input after a 1-second grace, or with Escape.
- **Optional clock and screen time** — a drifting clock can be shown on the black screen (off by default). Screen time saved is shown in total and for the last 7 days, and is stored only on this Mac.
- **Real-input filtering** — distinguishes genuine hardware input from synthetic/injected events (e.g. cursor-jiggler utilities), so those tools can't defeat the protection they're meant to bypass.
- **Per-display selection** — choose which displays get blackout protection; multi-monitor setups with a mix of OLED and non-OLED panels are supported.
- **Blackout Pause** — suspends protection for 15 min, 30 min, 1 h or 2 h (your last choice is remembered), or until you resume it. Pausing also lifts the menu bar cover and static area dimming. While paused, the menu bar icon is greyed out and counts down to when protection resumes.
- **Liquid Glass** — on macOS 26 and later, the panel, sidebar and controls are the system's own glass. Earlier versions keep the plain dark look.
- **Launch at login**, configurable idle thresholds, and a menu bar status item — no Dock icon.

See [SPEC.md](SPEC.md) for the full design spec (including cut/future ideas) and [CONTEXT.md](CONTEXT.md) for the project's domain vocabulary.

## Install

Download the latest build from [Releases](https://github.com/tusharxclaude/eyelid/releases), unzip, and move `Eyelid.app` to `/Applications`.

The app is not notarized by Apple, so macOS Gatekeeper will block the first launch. Allow it once:

- **macOS 15 or later:** try to open the app, dismiss the warning, then click **Open Anyway** in **System Settings → Privacy & Security**.
- **macOS 13 and 14:** right-click the app and choose **Open**.

On first launch, Eyelid needs **Input Monitoring** permission to detect real keyboard/mouse activity (this is what lets it tell your actual input apart from a synthetic cursor-jiggler). Grant it in **System Settings → Privacy & Security → Input Monitoring**, then relaunch.

No display is protected until you choose one, so Eyelid opens Settings at launch until you have.

### Updates

Eyelid can check for new versions and install them. It asks before it starts checking on its own, and you can change that or check by hand in **Settings → General → Updates**. When an update is waiting, a dot appears on the menu bar icon.

Version 0.3.0 and earlier can't update themselves. Download the new version once, replace the old app, and grant Input Monitoring again: remove the old Eyelid entry from the list first if switching it on has no effect. Later updates should keep the permission.

### Upgrading from OLED Guard

Eyelid is the new name for OLED Guard. Quit OLED Guard and delete `OLEDGuard.app` before opening Eyelid, so you don't run both. Your settings carry over. You may need to grant Input Monitoring again, and check that **Launch at Login** is still on.

Screen Recording is optional. Only Static Area Dimming and the CRT Squeeze animation need it, and macOS asks for it only when you turn one of them on. Blackout works without it. See [docs/adr/0005-screen-recording-optional-and-on-demand.md](docs/adr/0005-screen-recording-optional-and-on-demand.md).

## Build from source

Requires Xcode 26 or later. The app itself runs on macOS 13+.

```bash
git clone https://github.com/tusharxclaude/oled-protection.git
cd oled-protection/Eyelid
./build.sh
```

This produces `Eyelid.app` in that directory, ready to run. Builds from source don't update themselves.

## Development

```bash
cd Eyelid
swift build   # build
swift test    # run the test suite
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Security

See [SECURITY.md](SECURITY.md) for how to report a vulnerability.

## License

[MIT](LICENSE)
