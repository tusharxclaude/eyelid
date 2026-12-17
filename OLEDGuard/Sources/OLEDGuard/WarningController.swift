import AppKit
import QuartzCore

/// How the pre-blackout warning looks. `off` shows nothing at all.
/// New cases go before `off` so the menu keeps "Off" last.
enum WarningStyle: String, CaseIterable {
    case glowAndFade, glow, beam, fade, off

    var title: String {
        switch self {
        case .glowAndFade: return "Edge Glow + Fade"
        case .glow: return "Edge Glow"
        case .beam: return "Countdown Beam"
        case .fade: return "Fade to Black"
        case .off: return "Off"
        }
    }

    var hasGlow: Bool { self == .glowAndFade || self == .glow }
    var hasBeam: Bool { self == .beam }
    var hasFade: Bool { self == .glowAndFade || self == .beam || self == .fade }
    var hasCountdownPill: Bool { hasGlow || hasBeam }
}

/// Click-through, transparent overlay that must never take key status or
/// activate the app (same reasoning as ADR 0004 / `BlackoutWindow`):
/// a `.nonactivatingPanel` that refuses key and main.
final class WarningWindow: NSPanel {
    let glowLayer = CALayer()
    let fadeLayer = CALayer()
    let countdownLabel = NSTextField(labelWithString: "")
    let pill = NSVisualEffectView()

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

/// Shows a gentle warning (edge glow, countdown pill, fade to black) on the
/// selected displays shortly before `BlackoutController` takes over. All
/// ramps are Core Animation animations started once in `show`, so there is
/// no per-tick drawing; `update(remaining:)` only changes the label text.
final class WarningController {
    private var windows: [WarningWindow] = []

    var isShowing: Bool { !windows.isEmpty }
    var windowCount: Int { windows.count }
    var isAnyWindowKey: Bool { windows.contains { $0.isKeyWindow } }

    private static let maxGlowOpacity: Float = 0.85
    private static let maxFadeDuration: TimeInterval = 2.5
    private static let glowThickness: CGFloat = 90

    /// `lead` is the number of seconds until blackout when the warning
    /// starts. No-op if already showing or `style == .off`.
    func show(on screens: [NSScreen], lead: TimeInterval, style: WarningStyle) {
        guard windows.isEmpty, style != .off else { return }
        let lead = max(lead, 0.1)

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
                configureBeam(root: root, lead: lead)
            }
            if style.hasCountdownPill {
                configurePill(in: window, root: root, lead: lead)
            }
            if style.hasFade {
                configureFade(in: window, root: root, lead: lead)
            }

            windows.append(window)
            window.orderFrontRegardless()
        }
    }

    /// Updates the countdown label, e.g. "Screen off in 7s".
    func update(remaining: TimeInterval) {
        let text = "Screen off in \(max(0, Int(remaining.rounded(.up))))s"
        for window in windows where window.countdownLabel.stringValue != text {
            window.countdownLabel.stringValue = text
        }
    }

    /// Instant: removes all windows with no fade-out.
    func hide() {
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
    private func configureBeam(root: NSView, lead: TimeInterval) {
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
            // Above the fade layer, so the loop visibly closes on an
            // already-black screen right before blackout takes over.
            line.zPosition = 1001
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

    private func configureFade(in window: WarningWindow, root: NSView, lead: TimeInterval) {
        let duration = min(Self.maxFadeDuration, lead)
        let layer = window.fadeLayer
        layer.frame = root.bounds
        layer.backgroundColor = NSColor.black.cgColor
        layer.opacity = 1
        // Above the glow and the pill.
        layer.zPosition = 1000
        root.layer?.addSublayer(layer)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        fade.beginTime = CACurrentMediaTime() + lead - duration
        fade.fillMode = .backwards
        layer.add(fade, forKey: "fade")
    }
}
