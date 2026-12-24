import AppKit
import QuartzCore

/// How the countdown before a blackout looks. How the picture then goes away
/// is `BlackoutAnimation`. New cases go before `off` so the menu keeps "Off"
/// last.
enum WarningStyle: String, CaseIterable {
    case notch, glow, beam, off

    static let defaultsKey = "com.oledguard.warningStyle"

    var title: String {
        switch self {
        case .notch: return "Notch Countdown"
        case .glow: return "Edge Glow"
        case .beam: return "Countdown Beam"
        case .off: return "Off"
        }
    }

    var hasGlow: Bool { self == .glow }
    var hasBeam: Bool { self == .beam }
    var hasCountdownPill: Bool { hasGlow || hasBeam }

    /// Before 0.3 the fade was part of the style ("glowAndFade", "fade");
    /// `BlackoutAnimation.resolve` picks up that half of the old choice.
    static func resolve(stored: String?) -> WarningStyle {
        switch stored {
        case "glowAndFade": return .glow
        case "fade": return .off
        default: return stored.flatMap(WarningStyle.init(rawValue:)) ?? .notch
        }
    }
}

/// Click-through, transparent overlay that must never take key status or
/// activate the app (same reasoning as ADR 0004 / `BlackoutWindow`):
/// a `.nonactivatingPanel` that refuses key and main.
final class WarningWindow: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: style.union(.nonactivatingPanel),
            backing: backingStoreType,
            defer: flag
        )
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the countdown (`WarningStyle`) and then the switch-off animation
/// (`BlackoutAnimation`) on the selected displays shortly before
/// `BlackoutController` takes over. All motion is Core Animation, started
/// once in `show`; the timer here only changes the countdown text.
final class WarningController {
    private var windows: [WarningWindow] = []
    private var contents: [OverlayContent] = []
    /// Faster than the app's one-second poll, whose drift against the
    /// deadline would make the visible countdown skip or repeat numbers.
    private var countdownTimer: Timer?

    var isShowing: Bool { !windows.isEmpty }
    var windowCount: Int { windows.count }
    var isAnyWindowKey: Bool { windows.contains { $0.isKeyWindow } }

    /// `lead` is the number of seconds until blackout when the warning
    /// starts. No-op if already showing or there is nothing to show.
    func show(on screens: [NSScreen], lead: TimeInterval, style: WarningStyle, animation: BlackoutAnimation) {
        guard windows.isEmpty, style != .off || animation != .none else { return }
        let lead = max(lead, 0.1)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        for screen in screens {
            let window = WarningWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            // One below BlackoutController's .screenSaver so blackout covers us.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

            let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            root.wantsLayer = true
            window.contentView = root

            // Its own layer rather than the view's, which AppKit may not have
            // sized yet; everything is laid out from these bounds.
            let overlay = CALayer()
            overlay.frame = CGRect(origin: .zero, size: screen.frame.size)
            root.layer?.addSublayer(overlay)
            contents.append(OverlayRenderer.install(
                style: style, animation: animation, in: overlay,
                geometry: OverlayGeometry(screen: screen), lead: lead, reduceMotion: reduceMotion
            ))

            windows.append(window)
            window.orderFrontRegardless()
        }

        guard !windows.isEmpty else { return }
        update(remaining: lead)
        let deadline = CACurrentMediaTime() + lead
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.update(remaining: deadline - CACurrentMediaTime())
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    private func update(remaining: TimeInterval) {
        for content in contents {
            content.update(remaining: remaining)
        }
    }

    static func displayedSeconds(remaining: TimeInterval) -> Int {
        max(0, Int(remaining.rounded(.up)))
    }

    /// Instant: removes all windows with no fade-out.
    func hide() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        contents.removeAll()
    }
}
