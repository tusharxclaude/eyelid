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
    let glowLayer = CALayer()
    let countdownLabel = NSTextField(labelWithString: "")
    let pill = NSVisualEffectView()
    var notch: NotchCountdownView?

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
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the countdown (`WarningStyle`) and then the switch-off animation
/// (`BlackoutAnimation`) on the selected displays shortly before
/// `BlackoutController` takes over. All motion is Core Animation, started
/// once in `show`; the timer here only changes the label text.
final class WarningController {
    private var windows: [WarningWindow] = []
    /// Faster than the app's one-second poll, whose drift against the
    /// deadline would make the visible countdown skip or repeat numbers.
    private var countdownTimer: Timer?

    var isShowing: Bool { !windows.isEmpty }
    var windowCount: Int { windows.count }
    var isAnyWindowKey: Bool { windows.contains { $0.isKeyWindow } }

    private static let maxGlowOpacity: Float = 0.85
    private static let glowThickness: CGFloat = 90

    /// `lead` is the number of seconds until blackout when the warning
    /// starts. No-op if already showing or there is nothing to show.
    func show(on screens: [NSScreen], lead: TimeInterval, style: WarningStyle, animation: BlackoutAnimation) {
        guard windows.isEmpty, style != .off || animation != .none else { return }
        let lead = max(lead, 0.1)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let animation = animation.resolved(reduceMotion: reduceMotion)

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

            if style.hasGlow {
                configureGlow(in: window, root: root, lead: lead)
            }
            if style.hasBeam {
                // The loop visibly closes on top of a fade; any other
                // animation has to cover it to look right.
                configureBeam(root: root, lead: lead, aboveBlack: animation == .fade)
            }
            if style.hasCountdownPill {
                configurePill(in: window, root: root, lead: lead)
            }
            if style == .notch {
                let notch = NotchCountdownView(screen: screen, lead: lead, reduceMotion: reduceMotion)
                root.addSubview(notch)
                window.notch = notch
            }
            if let layer = root.layer {
                BlackoutAnimator.add(animation, to: layer, lead: lead, scale: screen.backingScaleFactor)
            }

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

    /// Updates the countdown text: "Screen off in 7s", or "7" in the notch.
    private func update(remaining: TimeInterval) {
        let seconds = Self.displayedSeconds(remaining: remaining)
        for window in windows {
            let label = window.notch?.secondsLabel ?? window.countdownLabel
            let text = window.notch == nil ? "Screen off in \(seconds)s" : "\(seconds)"
            if label.stringValue != text { label.stringValue = text }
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
            window.contentView?.layer?.sublayers?.forEach { $0.removeAllAnimations() }
            window.orderOut(nil)
        }
        windows.removeAll()
    }

    // MARK: - Layers

    private func configureGlow(in window: WarningWindow, root: NSView, lead: TimeInterval) {
        let size = root.bounds.size
        let t = Self.glowThickness
        let amber = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.15, alpha: 1)
        let strong = amber.withAlphaComponent(0.55).cgColor
        let clear = amber.withAlphaComponent(0).cgColor

        let container = window.glowLayer
        container.frame = root.bounds
        container.opacity = 0
        root.layer?.addSublayer(container)

        // Layer coordinates are bottom-left origin; gradients run from the
        // screen edge (strong) inward (clear).
        let edges: [(CGRect, CGPoint, CGPoint)] = [
            (CGRect(x: 0, y: size.height - t, width: size.width, height: t), CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)),
            (CGRect(x: 0, y: 0, width: size.width, height: t), CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)),
            (CGRect(x: 0, y: 0, width: t, height: size.height), CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)),
            (CGRect(x: size.width - t, y: 0, width: t, height: size.height), CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5)),
        ]
        for (frame, start, end) in edges {
            let gradient = CAGradientLayer()
            gradient.frame = frame
            gradient.colors = [strong, clear]
            gradient.startPoint = start
            gradient.endPoint = end
            container.addSublayer(gradient)
        }

        // Ramp 0 -> max over the whole lead, held at the end value.
        let ramp = CABasicAnimation(keyPath: "opacity")
        ramp.fromValue = 0
        ramp.toValue = Self.maxGlowOpacity
        ramp.duration = lead
        ramp.timingFunction = CAMediaTimingFunction(name: .easeIn)
        ramp.fillMode = .forwards
        ramp.isRemovedOnCompletion = false
        container.add(ramp, forKey: "ramp")
        container.opacity = Self.maxGlowOpacity

        // Slow pulse in the final ~3s, unless Reduce Motion is on.
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let pulseWindow = min(3, lead)
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = Self.maxGlowOpacity
            pulse.toValue = Self.maxGlowOpacity * 0.6
            pulse.duration = 0.75
            pulse.autoreverses = true
            pulse.repeatCount = Float(pulseWindow / 1.5)
            pulse.beginTime = CACurrentMediaTime() + lead - pulseWindow
            // No backwards fill: before it begins, the ramp must stay in
            // control, or the glow would jump straight to full opacity.
            container.add(pulse, forKey: "pulse")
        }
    }

    /// A glowing line that traces the screen edge exactly once over the
    /// lead, clockwise from top-center: when it closes the loop, the screen
    /// goes black. The sweep *is* the countdown, so it isn't affected by
    /// Reduce Motion (it's a progress indicator, not decoration).
    private func configureBeam(root: NSView, lead: TimeInterval, aboveBlack: Bool) {
        let amber = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.15, alpha: 1)
        let inset: CGFloat = 6
        let r = root.bounds.insetBy(dx: inset, dy: inset)
        // Layer coordinates are bottom-left origin, so maxY is the top edge.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r.midX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.closeSubpath()

        // A wide, faint stroke under a thin, bright one reads as a soft
        // glow without a per-frame shadow over the whole screen.
        for (width, alpha) in [(CGFloat(18), CGFloat(0.3)), (CGFloat(4), CGFloat(0.95))] {
            let line = CAShapeLayer()
            line.frame = root.bounds
            line.path = path
            line.fillColor = nil
            line.strokeColor = amber.withAlphaComponent(alpha).cgColor
            line.lineWidth = width
            line.lineCap = .round
            line.lineJoin = .round
            line.strokeEnd = 1
            line.zPosition = BlackoutAnimator.zPosition + (aboveBlack ? 1 : -1)
            root.layer?.addSublayer(line)

            let sweep = CABasicAnimation(keyPath: "strokeEnd")
            sweep.fromValue = 0
            sweep.toValue = 1
            sweep.duration = lead
            sweep.timingFunction = CAMediaTimingFunction(name: .linear)
            line.add(sweep, forKey: "sweep")
        }
    }

    private func configurePill(in window: WarningWindow, root: NSView, lead: TimeInterval) {
        let pill = window.pill
        pill.material = .hudWindow
        pill.blendingMode = .behindWindow
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 16
        pill.layer?.masksToBounds = true

        let label = window.countdownLabel
        label.stringValue = "Screen off in \(Int(lead.rounded(.up)))s"
        label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.sizeToFit()

        let size = NSSize(width: max(label.frame.width + 32, 150), height: 32)
        pill.frame = NSRect(
            x: (root.bounds.width - size.width) / 2,
            y: root.bounds.height - size.height - 48,
            width: size.width,
            height: size.height
        )
        label.frame = NSRect(
            x: 0, y: (size.height - label.frame.height) / 2,
            width: size.width, height: label.frame.height
        )
        pill.addSubview(label)
        root.addSubview(pill)

        pill.wantsLayer = true
        pill.layer?.opacity = 1
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = min(1, lead)
        pill.layer?.add(fadeIn, forKey: "fadeIn")
    }
}
