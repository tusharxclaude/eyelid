import AppKit
import QuartzCore
import SwiftUI

/// A miniature of one `BlackoutAnimation` or `WarningStyle`, drawn by the same
/// `OverlayRenderer` as the real overlay. A frozen frame until it is played:
/// a gallery of loops keeps the window server busy all the time.
struct AnimationTileView: NSViewRepresentable {
    enum Subject: Equatable {
        case animation(BlackoutAnimation)
        case warning(WarningStyle)
    }

    let subject: Subject
    let isPlaying: Bool

    func makeNSView(context: Context) -> AnimationTileNSView {
        AnimationTileNSView(subject: subject, isPlaying: isPlaying)
    }

    func updateNSView(_ view: AnimationTileNSView, context: Context) {
        view.configure(subject: subject, isPlaying: isPlaying)
    }

    static func dismantleNSView(_ view: AnimationTileNSView, coordinator: ()) {
        view.tearDown()
    }
}

final class AnimationTileNSView: NSView {
    private static let desktopSize = CGSize(width: 960, height: 600)
    private static let warningLead: TimeInterval = 5
    /// Long enough on the desktop and short enough on black that a glance at
    /// the gallery doesn't find mostly black tiles.
    private static let desktopRest: TimeInterval = 1.8
    /// Before the first loop, which should answer the pointer quickly.
    private static let firstDesktopRest: TimeInterval = 0.3
    private static let hold: TimeInterval = 0.4

    private var subject: AnimationTileView.Subject
    private var isPlaying: Bool

    /// The virtual desktop, scaled to fit the tile.
    private let host = CALayer()
    private var overlayRoot: CALayer?
    private var content: OverlayContent?
    private var timers: [Timer] = []
    private var isActive = false

    init(subject: AnimationTileView.Subject, isPlaying: Bool) {
        self.subject = subject
        self.isPlaying = isPlaying
        super.init(frame: .zero)

        // Layer-hosting, so the layer exists right away.
        layer = CALayer()
        wantsLayer = true
        layer?.cornerRadius = Theme.cardRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        withoutActions {
            host.anchorPoint = .zero
            host.bounds = CGRect(origin: .zero, size: Self.desktopSize)
            host.position = .zero
            host.masksToBounds = true
            host.contents = Self.desktopImage
            layer?.addSublayer(host)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timers.forEach { $0.invalidate() }
        NotificationCenter.default.removeObserver(self)
    }

    /// Clicks belong to the SwiftUI button around the tile.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let scale = max(bounds.width / Self.desktopSize.width, bounds.height / Self.desktopSize.height)
        withoutActions {
            host.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: window
            )
        }
        refresh()
    }

    @objc private func occlusionChanged() {
        refresh()
    }

    func configure(subject: AnimationTileView.Subject, isPlaying: Bool) {
        guard subject != self.subject || isPlaying != self.isPlaying else { return }
        self.subject = subject
        self.isPlaying = isPlaying
        stop()
        refresh()
    }

    func tearDown() {
        stop()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Loop

    /// Runs only while the window can be seen.
    private func refresh() {
        let visible = window?.occlusionState.contains(.visible) == true
        if visible && !isActive {
            isActive = true
            if isPlaying {
                startCycle(desktopRest: Self.firstDesktopRest)
            } else {
                showStill()
            }
        } else if !visible && isActive {
            stop()
        }
    }

    private func stop() {
        isActive = false
        cancelTimers()
        clearOverlay()
    }

    private func lead(desktopRest: TimeInterval = desktopRest) -> TimeInterval {
        switch subject {
        case .animation(let animation): return animation.duration + desktopRest
        case .warning: return Self.warningLead
        }
    }

    private func startCycle(desktopRest: TimeInterval = desktopRest) {
        cancelTimers()
        clearOverlay()
        let lead = self.lead(desktopRest: desktopRest)
        installOverlay(lead: lead)

        switch subject {
        case .warning:
            content?.update(remaining: lead)
            let deadline = CACurrentMediaTime() + lead
            schedule(after: 0.2, repeats: true) { view in
                view.content?.update(remaining: max(0, deadline - CACurrentMediaTime()))
            }
        case .animation(let animation):
            // "None" draws nothing, so cut to black the way the blackout would.
            if animation == .none {
                schedule(after: lead) { $0.cutToBlack() }
            }
        }
        schedule(after: lead + Self.hold) { $0.startCycle() }
    }

    /// One representative frame, frozen.
    private func showStill() {
        clearOverlay()
        let lead = self.lead()
        installOverlay(lead: lead)

        let elapsed: TimeInterval
        switch subject {
        case .animation(let animation):
            elapsed = lead - animation.duration + animation.duration * animation.stillFraction
        case .warning:
            // Part way through, so the countdown still shows.
            elapsed = lead * 0.6
            content?.update(remaining: lead - elapsed)
        }
        let time = CACurrentMediaTime() + elapsed
        // Commit first, so animations without a begin time get one before
        // the clock stops.
        CATransaction.flush()
        withoutActions {
            host.speed = 0
            host.timeOffset = time
        }
    }

    private func installOverlay(lead: TimeInterval) {
        let style: WarningStyle
        let animation: BlackoutAnimation
        switch subject {
        case .animation(let value): (style, animation) = (.off, value)
        case .warning(let value): (style, animation) = (value, .none)
        }
        withoutActions {
            let root = CALayer()
            root.frame = CGRect(origin: .zero, size: Self.desktopSize)
            host.addSublayer(root)
            overlayRoot = root
            content = OverlayRenderer.install(
                style: style,
                animation: animation,
                in: root,
                geometry: OverlayGeometry(size: Self.desktopSize, scale: window?.backingScaleFactor ?? 2),
                lead: lead,
                reduceMotion: false,
                snapshot: animation.needsScreenRecording ? Self.desktopImage : nil
            )
        }
    }

    private func cutToBlack() {
        withoutActions {
            overlayRoot?.backgroundColor = NSColor.black.cgColor
        }
    }

    private func clearOverlay() {
        withoutActions {
            host.speed = 1
            host.timeOffset = 0
            overlayRoot?.removeFromSuperlayer()
        }
        overlayRoot = nil
        content = nil
    }

    private func schedule(
        after delay: TimeInterval, repeats: Bool = false, _ action: @escaping (AnimationTileNSView) -> Void
    ) {
        let timer = Timer(timeInterval: delay, repeats: repeats) { [weak self] _ in
            guard let self else { return }
            action(self)
        }
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    private func cancelTimers() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: - Mock desktop

    /// One picture shared by every tile, which also stands in for the screen
    /// capture `crtSqueeze` squeezes.
    private static let desktopImage: CGImage? = {
        let desktop = CALayer()
        let size = AnimationTileNSView.desktopSize
        desktop.frame = CGRect(origin: .zero, size: size)
        AnimationTileNSView.drawDesktop(in: desktop)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Int(size.width / 2), height: Int(size.height / 2),
                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        // Half size is still sharper than a tile on a Retina display.
        context.scaleBy(x: 0.5, y: 0.5)
        desktop.render(in: context)
        return context.makeImage()
    }()

    /// Layer coordinates are bottom-left origin.
    private static func drawDesktop(in host: CALayer) {
        let size = desktopSize

        func box(_ frame: CGRect, _ color: NSColor, radius: CGFloat = 0, in parent: CALayer) {
            let layer = CALayer()
            layer.frame = frame
            layer.backgroundColor = color.cgColor
            layer.cornerRadius = radius
            parent.addSublayer(layer)
        }
        func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
        }

        let wallpaper = CAGradientLayer()
        wallpaper.frame = CGRect(origin: .zero, size: size)
        wallpaper.colors = [
            rgb(0.24, 0.10, 0.28).cgColor, rgb(0.72, 0.32, 0.30).cgColor, rgb(0.97, 0.70, 0.40).cgColor,
        ]
        wallpaper.startPoint = CGPoint(x: 0, y: 0)
        wallpaper.endPoint = CGPoint(x: 1, y: 1)
        host.addSublayer(wallpaper)

        // Menu bar.
        box(CGRect(x: 0, y: size.height - 26, width: size.width, height: 26), rgb(0, 0, 0, 0.35), in: host)
        for x in [CGFloat(16), 52, 104, 148, 820, 852, 884] {
            box(CGRect(x: x, y: size.height - 17, width: x < 800 ? 30 : 20, height: 8), rgb(1, 1, 1, 0.8), radius: 4, in: host)
        }

        // Two windows.
        for frame in [CGRect(x: 90, y: 190, width: 480, height: 320), CGRect(x: 460, y: 130, width: 410, height: 290)] {
            let window = CALayer()
            window.frame = frame
            window.backgroundColor = rgb(0.96, 0.94, 0.92).cgColor
            window.cornerRadius = 12
            window.masksToBounds = true
            window.borderWidth = 1
            window.borderColor = rgb(0, 0, 0, 0.2).cgColor
            host.addSublayer(window)

            box(CGRect(x: 0, y: frame.height - 34, width: frame.width, height: 34), rgb(0.86, 0.83, 0.81), in: window)
            let lights = [rgb(1, 0.37, 0.34), rgb(1, 0.74, 0.18), rgb(0.16, 0.79, 0.25)]
            for (i, color) in lights.enumerated() {
                box(CGRect(x: 14 + CGFloat(i) * 20, y: frame.height - 23, width: 12, height: 12), color, radius: 6, in: window)
            }
            for (i, width) in [CGFloat(0.8), 0.62, 0.72, 0.45, 0.68].enumerated() {
                box(
                    CGRect(x: 24, y: frame.height - 74 - CGFloat(i) * 32, width: (frame.width - 48) * width, height: 12),
                    rgb(0.3, 0.27, 0.3, 0.35), radius: 6, in: window
                )
            }
        }

        // Dock.
        let dock = CGRect(x: (size.width - 420) / 2, y: 12, width: 420, height: 66)
        box(dock, rgb(1, 1, 1, 0.28), radius: 18, in: host)
        let icons = [
            rgb(0.25, 0.55, 0.95), rgb(0.30, 0.75, 0.45), rgb(0.95, 0.65, 0.20),
            rgb(0.90, 0.35, 0.40), rgb(0.60, 0.40, 0.85), rgb(0.20, 0.70, 0.75),
        ]
        for (i, color) in icons.enumerated() {
            box(CGRect(x: dock.minX + 18 + CGFloat(i) * 67, y: dock.minY + 9, width: 48, height: 48), color, radius: 11, in: host)
        }
    }
}
