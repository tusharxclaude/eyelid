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

    /// AppKit may otherwise move a window down to clear the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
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
    /// Windows whose notch is folding away after a cancel. No longer part of
    /// the warning.
    private var retracting: [WarningWindow] = []
    /// When the blackout animation starts to cover the screen.
    private var animationStart: CFTimeInterval = 0
    /// Snapshot work still to happen for `crtSqueeze`.
    private var snapshotTimers: [Timer] = []
    /// Changes on `hide`, so that a late snapshot is dropped.
    private var generation = 0

    /// Seconds before the animation at which the picture is taken: late
    /// enough to be current, early enough to arrive.
    private static let snapshotHeadStart: TimeInterval = 0.6

    var isShowing: Bool { !windows.isEmpty }
    var windowCount: Int { windows.count }

    func covers(_ screens: [NSScreen]) -> Bool {
        windows.map(\.frame) == screens.map(\.frame)
    }
    var isAnyWindowKey: Bool { windows.contains { $0.isKeyWindow } }

    /// `lead` is the number of seconds until blackout when the warning
    /// starts. No-op if already showing or there is nothing to show.
    func show(on screens: [NSScreen], lead: TimeInterval, style: WarningStyle, animation: BlackoutAnimation) {
        guard windows.isEmpty, style != .off || animation != .none else { return }
        endRetraction()
        let lead = max(lead, 0.1)
        animationStart = CACurrentMediaTime() + lead - animation.duration
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Without permission the animation is installed now and draws `crt`.
        let wantsSnapshot =
            animation.resolved(reduceMotion: reduceMotion).needsScreenRecording && ScreenCapture.isAllowed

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
                style: style, animation: wantsSnapshot ? BlackoutAnimation.none : animation, in: overlay,
                geometry: OverlayGeometry(screen: screen), lead: lead, reduceMotion: reduceMotion
            ))
            if wantsSnapshot {
                addSqueeze(for: screen, to: overlay, lead: lead)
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

    /// Adds `crtSqueeze` to `overlay` once the snapshot is in, or `crt` if it
    /// isn't by the time the animation has to start.
    private func addSqueeze(for screen: NSScreen, to overlay: CALayer, lead: TimeInterval) {
        let generation = self.generation
        let deadline = CACurrentMediaTime() + lead
        let start = lead - BlackoutAnimation.crtSqueeze.duration
        var isAdded = false
        let add: (CGImage?) -> Void = { [weak self, weak overlay] snapshot in
            guard !isAdded, let self, generation == self.generation, let overlay else { return }
            isAdded = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            BlackoutAnimator.add(
                .crtSqueeze, to: overlay, lead: max(deadline - CACurrentMediaTime(), 0.01),
                scale: screen.backingScaleFactor, snapshot: snapshot
            )
            CATransaction.commit()
        }
        schedule(after: max(0, start - Self.snapshotHeadStart)) {
            ScreenCapture.snapshot(of: screen, completion: add)
        }
        // A very short lead still leaves the snapshot a moment.
        schedule(after: max(start - 0.05, min(0.3, lead / 2))) {
            add(nil)
        }
    }

    private func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in action() }
        RunLoop.main.add(timer, forMode: .common)
        snapshotTimers.append(timer)
    }

    private func update(remaining: TimeInterval) {
        for content in contents {
            content.update(remaining: remaining)
        }
    }

    static func displayedSeconds(remaining: TimeInterval) -> Int {
        max(0, Int(remaining.rounded(.up)))
    }

    /// For a cancelled warning: the notch folds back into the top edge.
    /// Anything that covers or tints the screen still goes at once.
    func cancel() {
        let isFoldable = CACurrentMediaTime() < animationStart
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let folding = isFoldable ? Array(zip(windows, contents)).filter { $0.1.notch != nil } : []
        for (window, content) in folding {
            guard let notch = content.notch else { continue }
            windows.removeAll { $0 === window }
            retracting.append(window)
            // Removing a layer would otherwise fade it out.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in notch.superlayer?.sublayers ?? [] where layer !== notch {
                layer.removeFromSuperlayer()
            }
            CATransaction.commit()
            notch.retract { [weak self, weak window] in
                window?.orderOut(nil)
                self?.retracting.removeAll { $0 === window }
            }
        }
        hide()
    }

    private func endRetraction() {
        retracting.forEach { $0.orderOut(nil) }
        retracting.removeAll()
    }

    /// Instant: removes all windows with no fade-out.
    func hide() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        snapshotTimers.forEach { $0.invalidate() }
        snapshotTimers.removeAll()
        generation += 1
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        contents.removeAll()
    }
}
