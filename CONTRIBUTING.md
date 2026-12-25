# Contributing to Eyelid

Thanks for considering a contribution.

## Reporting bugs / requesting features

Open a [GitHub issue](https://github.com/tusharxclaude/oled-protection/issues). Include your macOS version, display setup (which display is OLED, whether it's the built-in panel or external), and steps to reproduce for bugs.

## Development setup

Requires Xcode 26 or later. The app itself runs on macOS 13+.

```bash
git clone https://github.com/tusharxclaude/oled-protection.git
cd oled-protection/Eyelid
swift build
swift test
```

`./build.sh` produces a runnable `Eyelid.app` for manual testing. Use it to check anything visual: a plain `swift build` can record the wrong SDK version, and macOS then draws the app without Liquid Glass (see [ADR 0006](docs/adr/0006-liquid-glass-from-system-controls.md)).

## Making changes

1. Fork the repo and create a branch off `main`.
2. Keep changes focused — a PR should do one thing.
3. Add or update tests under `Eyelid/Tests/EyelidTests` for any behavior change.
4. Make sure `swift build` and `swift test` pass (CI runs both on every PR).
5. Open a pull request describing the change and why it's needed.

## Releasing (maintainer)

Once, before the first release with updates: run `scripts/setup-release-signing.sh`, back up the keys it creates, and commit `Info.plist`.

For each release:

1. Raise both `CFBundleShortVersionString` and `CFBundleVersion` in `Eyelid/Resources/Info.plist`. Sparkle compares the second one.
2. Merge to `main`, then push a matching tag, such as `v0.4.0`. The release workflow builds, signs and publishes it with its appcast.

Every release marked "latest" on GitHub needs its `appcast.xml`, as that is where Eyelid looks for updates.

## Design context

Before proposing a significant change, skim [SPEC.md](SPEC.md) (feature spec, including ideas that were deliberately cut and why) and [CONTEXT.md](CONTEXT.md) (domain vocabulary) — several design choices (e.g. why blackout uses pure black instead of a video loop, why the meeting exemption checks mic-active rather than any media playback) were made deliberately and are documented there. The [docs/adr/](docs/adr) directory has additional architecture decision records for less obvious implementation choices.

## Code style

Follow the conventions already in the codebase (see `Eyelid/Sources/Eyelid/`) — dependency injection via initializer defaults for testability, and comments only where they explain a non-obvious *why*.
