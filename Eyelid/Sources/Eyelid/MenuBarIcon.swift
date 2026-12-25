import AppKit

/// The app icon's closed lid and lashes, redrawn as lines: the icon's own
/// proportions turn to mush at menu bar size. A template image, so macOS
/// colours it for the menu bar and greys it out with `appearsDisabled`.
enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let path = NSBezierPath()
            path.lineWidth = 1.7
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: 1.8, y: 12.2))
            path.curve(
                to: NSPoint(x: 16.2, y: 12.2),
                controlPoint1: NSPoint(x: 6.5, y: 7.6), controlPoint2: NSPoint(x: 11.5, y: 7.6)
            )
            for (from, to) in [
                (NSPoint(x: 9, y: 8.7), NSPoint(x: 9, y: 5.2)),
                (NSPoint(x: 5, y: 9.8), NSPoint(x: 3.7, y: 6.8)),
                (NSPoint(x: 13, y: 9.8), NSPoint(x: 14.3, y: 6.8)),
            ] {
                path.move(to: from)
                path.line(to: to)
            }
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Eyelid"
        return image
    }
}
