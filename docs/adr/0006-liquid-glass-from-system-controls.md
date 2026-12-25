# Liquid Glass comes from system controls, and content stays opaque

On macOS 26 and later the panel, the settings sidebar and the buttons, menus and segmented controls are the system's own, which are Liquid Glass or drawn to match it. Cards, gallery tiles and the page background stay plain dark fills: Apple's guidelines keep glass to controls and navigation floating above content, and an OLED app gains from near-black content. macOS 13 to 15 keep the look they had.

## Considered Options

- **`glassEffect` on our own cards and buttons** — rejected: it puts glass in the content layer and, inside the panel, glass on glass.
- **Replace the popover with our own glass `NSPanel`** — rejected: `NSPopover` is already glass, and a custom panel would need its own shadow, corners, dismissal and key-window handling.
- **System controls, with one glass button floating over the hovered gallery tile** — chosen.

## Consequences

- The binary must record the macOS 26 SDK or later. macOS picks an app's look from that number, and SwiftPM in Swift 6.4 records the deployment target (13.0) instead, so `build.sh` writes the real version into the binary with `vtool` and fails if it is missing. Builds need Xcode 26.
- The panel puts a 60% dark tint over the popover's glass. Without it the amber and secondary text disappear over bright or warm wallpapers.
- System controls put white labels on the tint, so filled controls use the darker `Theme.accentFill` rather than `Theme.accent`.
- `backgroundExtensionEffect` is not used behind the sidebar: it mirrors the backdrop's gradients and leaves visible seams.
- The notch countdown stays black, because it imitates the camera housing.
- The app icon is `Resources/AppIcon.icon`, opened with Icon Composer, and `build.sh` compiles it. The lid and lashes are white in the tinted and clear appearances: those go by brightness, so black shapes would vanish into the background.
- Gallery tiles are frozen frames that play only under the pointer. Thirteen loops at once took about half a CPU core in the window server for as long as the page was open; frozen, they take none.
