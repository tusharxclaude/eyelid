# Update through Sparkle, signed with a self-signed certificate

Eyelid updates itself with Sparkle 2. The release workflow puts the app and an `appcast.xml` on the GitHub release, and the app reads the feed from `releases/latest/download/appcast.xml`. Releases are signed with a self-signed certificate kept in GitHub secrets, and each update carries an EdDSA signature that Sparkle checks before installing.

macOS ties the Input Monitoring grant to the app's signing requirement. For ad-hoc signing that is the hash of one build, so every update would lose the grant and leave Eyelid unable to run. For a self-signed certificate it is the bundle identifier plus that certificate, which the next build also meets.

## Considered Options

- **Developer ID and notarization**: removes the Gatekeeper block on first launch, and is what most comparable apps use. Not now, as it costs $99 a year.
- **Apple Development certificate**: free, but its name contains the maintainer's email address, which every download would expose.
- **Ad-hoc signing**: Sparkle accepts it, but the grant is lost on every update.
- **Our own updater**: we would have to handle verification, replacing the app and relaunching.
- **Appcast on GitHub Pages**: allows a beta feed, but adds a second thing to deploy.

## Consequences

- The first launch of a downloaded copy is still blocked by Gatekeeper.
- Losing the certificate costs every user their grant at the next update. Losing the EdDSA key as well cuts them off from updates. Both need a backup outside GitHub, which never shows secrets again.
- Moving to Developer ID later changes the requirement, so users grant Input Monitoring once more. Keep the EdDSA key through that move, and turn on the hardened runtime, which notarization requires.
- Builds from source have no feed. An update would replace them with an app of another identity.
- Sparkle's XPC services are removed, since only sandboxed apps need them.
- Without a Dock icon, Sparkle's window for a scheduled update is easy to miss, so the menu bar icon and the panel announce it (Sparkle calls these gentle reminders).
