import AppKit
import QuartzCore

/// The display an overlay is drawn for, in points. A preview passes a real
/// display's size and scales the root layer down.
struct OverlayGeometry {
    var size: CGSize
    var scale: CGFloat
    var housing: CGSize

    init(size: CGSize, scale: CGFloat, housing: CGSize = CGSize(width: 180, height: 0)) {
        self.size = size
        self.scale = scale
        self.housing = housing
    }

    init(screen: NSScreen) {
        self.init(
            size: screen.frame.size,
            scale: screen.backingScaleFactor,
            housing: NotchCountdownLayer.housingSize(
                topInset: screen.safeAreaInsets.top, screenWidth: screen.frame.width,
                leftWidth: screen.auxiliaryTopLeftArea?.width, rightWidth: screen.auxiliaryTopRightArea?.width
            )
        )
    }
}

/// The parts of an installed overlay that change while it runs.
final class OverlayContent {
    /// Set for `WarningStyle.notch`.
    let notch: NotchCountdownLayer?
    private let label: CATextLayer?
    private let format: (Int) -> String

    fileprivate init(label: CATextLayer?, notch: NotchCountdownLayer?, format: @escaping (Int) -> String) {
        self.label = label
        self.notch = notch
        self.format = format
    }

    /// Updates the countdown text: "Screen off in 7s", or "7" in the notch.
    func update(remaining: TimeInterval) {
        guard let label else { return }
        let text = format(WarningController.displayedSeconds(remaining: remaining))
        guard label.string as? String != text else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        label.string = text
        CATransaction.commit()
    }
}

/// Draws a `WarningStyle` and a `BlackoutAnimation` with layers only, so the
/// real overlay and its previews are the same drawing.
enum OverlayRenderer {
    static let amber = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.15, alpha: 1)

    private static let maxGlowOpacity: Float = 0.85
    private static let glowThickness: CGFloat = 90

    /// `root` has bounds of `geometry.size`, origin at the bottom left.
    @discardableResult
    static func install(
        style: WarningStyle, animation: BlackoutAnimation, in root: CALayer,
        geometry: OverlayGeometry, lead: TimeInterval, reduceMotion: Bool, snapshot: CGImage? = nil
    ) -> OverlayContent {
        let animation = animation.resolved(reduceMotion: reduceMotion)
        // Layers outside a view would otherwise animate each property set here.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var label: CATextLayer?
        var notch: NotchCountdownLayer?
        var format: (Int) -> String = { "\($0)" }

        if style.hasGlow {
            addGlow(to: root, lead: lead, reduceMotion: reduceMotion)
        }
        if style.hasBeam {
            // The loop visibly closes on top of a fade; any other
            // animation has to cover it to look right.
            addBeam(to: root, lead: lead, aboveBlack: animation == .fade, geometry: geometry)
        }
        if style.hasCountdownPill {
            format = { "Screen off in \($0)s" }
            let text = format(WarningController.displayedSeconds(remaining: lead))
            label = addPill(to: root, text: text, lead: lead, scale: geometry.scale)
        }
        if style == .notch {
            let layer = NotchCountdownLayer(geometry: geometry, lead: lead, reduceMotion: reduceMotion)
            root.addSublayer(layer)
            label = layer.secondsLayer
            notch = layer
        }
        BlackoutAnimator.add(animation, to: root, lead: lead, scale: geometry.scale, snapshot: snapshot)

        let content = OverlayContent(label: label, notch: notch, format: format)
        content.update(remaining: lead)
        return content
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        (font.ascender - font.descender + font.leading).rounded(.up)
    }

    /// `CATextLayer` draws from the top of its bounds, so callers size the
    /// frame to place the text vertically.
    static func configure(
        _ layer: CATextLayer, font: NSFont, color: NSColor,
        alignment: CATextLayerAlignmentMode, scale: CGFloat
    ) {
        layer.contentsScale = scale
        layer.font = font
        layer.fontSize = font.pointSize
        layer.foregroundColor = color.cgColor
        layer.alignmentMode = alignment
        layer.truncationMode = .end
    }

    private static func addGlow(to root: CALayer, lead: TimeInterval, reduceMotion: Bool) {
        let size = root.bounds.size
        let t = glowThickness
        let strong = amber.withAlphaComponent(0.55).cgColor
        let clear = amber.withAlphaComponent(0).cgColor

        let container = CALayer()
        container.frame = root.bounds
        container.opacity = 0
        root.addSublayer(container)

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
        ramp.toValue = maxGlowOpacity
        ramp.duration = lead
        ramp.timingFunction = CAMediaTimingFunction(name: .easeIn)
        ramp.fillMode = .forwards
        ramp.isRemovedOnCompletion = false
        container.add(ramp, forKey: "ramp")
        container.opacity = maxGlowOpacity

        // Slow pulse in the final ~3s, unless Reduce Motion is on.
        if !reduceMotion {
            let pulseWindow = min(3, lead)
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = maxGlowOpacity
            pulse.toValue = maxGlowOpacity * 0.6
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
    /// lead, clockwise from top-center (or from one side of the camera
    /// housing round to the other): when it closes the loop, the screen
    /// goes black. The sweep *is* the countdown, so it isn't affected by
    /// Reduce Motion (it's a progress indicator, not decoration).
    private static func addBeam(to root: CALayer, lead: TimeInterval, aboveBlack: Bool, geometry: OverlayGeometry) {
        let inset: CGFloat = 6
        let r = root.bounds.insetBy(dx: inset, dy: inset)
        // Layer coordinates are bottom-left origin, so maxY is the top edge.
        let gap = geometry.housing.height > 0 ? geometry.housing.width / 2 + inset : 0
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r.midX + gap, y: r.maxY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.midX - gap, y: r.maxY))

        // A wide, faint stroke under a thin, bright one reads as a soft
        // glow without a per-frame shadow over the whole screen.
        for (width, alpha) in [(CGFloat(18), CGFloat(0.3)), (CGFloat(4), CGFloat(0.95))] {
            let line = CAShapeLayer()
            line.frame = root.bounds
            line.contentsScale = geometry.scale
            line.path = path
            line.fillColor = nil
            line.strokeColor = amber.withAlphaComponent(alpha).cgColor
            line.lineWidth = width
            line.lineCap = .round
            line.lineJoin = .round
            line.strokeEnd = 1
            line.zPosition = BlackoutAnimator.zPosition + (aboveBlack ? 1 : -1)
            root.addSublayer(line)

            let sweep = CABasicAnimation(keyPath: "strokeEnd")
            sweep.fromValue = 0
            sweep.toValue = 1
            sweep.duration = lead
            sweep.timingFunction = CAMediaTimingFunction(name: .linear)
            line.add(sweep, forKey: "sweep")
        }
    }

    /// Returns the text layer, sized for `text` (the longest it will show).
    private static func addPill(to root: CALayer, text: String, lead: TimeInterval, scale: CGFloat) -> CATextLayer {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        let size = CGSize(width: max(textWidth + 32, 150), height: 32)

        let pill = CALayer()
        pill.frame = CGRect(
            x: (root.bounds.width - size.width) / 2,
            y: root.bounds.height - size.height - 48,
            width: size.width,
            height: size.height
        )
        pill.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        pill.cornerRadius = size.height / 2
        root.addSublayer(pill)

        let label = CATextLayer()
        configure(label, font: font, color: .white, alignment: .center, scale: scale)
        let height = lineHeight(font)
        label.frame = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        label.string = text
        pill.addSublayer(label)

        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = min(1, lead)
        pill.add(fadeIn, forKey: "fadeIn")
        return label
    }
}
