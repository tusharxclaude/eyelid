import AppKit
import QuartzCore

/// A black "notch" that springs out of the top edge of the screen with a
/// draining ring, the seconds left, and how to cancel. On a display with a
/// camera housing it grows out of the real notch and keeps its content below
/// it; on any other display it draws its own.
final class NotchCountdownLayer: CALayer {
    let secondsLayer = CATextLayer()

    static let contentHeight: CGFloat = 60
    private static let minimumWidth: CGFloat = 270
    private static let ringDiameter: CGFloat = 40
    private static let topRadius: CGFloat = 10
    private static let bottomRadius: CGFloat = 22
    /// Transparent room around the shape for the spring's overshoot.
    private static let overshoot: CGFloat = 40
    /// How far the shape reaches past the top of the screen, which keeps its
    /// outline off the edge.
    private static let bleed: CGFloat = 2
    private static let retractDuration: TimeInterval = 0.36

    private let shape = CAShapeLayer()
    private let content = CALayer()
    private var collapsedPath: CGPath?

    /// Size of the camera housing; zero height on displays without one.
    static func housingSize(topInset: CGFloat, screenWidth: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?) -> CGSize {
        guard topInset > 0, let leftWidth, let rightWidth else { return CGSize(width: 180, height: 0) }
        return CGSize(width: screenWidth - leftWidth - rightWidth, height: topInset)
    }

    static func expandedSize(housing: CGSize) -> CGSize {
        CGSize(width: max(minimumWidth, housing.width + 60), height: housing.height + contentHeight)
    }

    init(geometry: OverlayGeometry, lead: TimeInterval, reduceMotion: Bool) {
        super.init()
        let housing = geometry.housing
        let size = Self.expandedSize(housing: housing)
        frame = CGRect(
            x: (geometry.size.width - size.width) / 2 - Self.overshoot,
            y: geometry.size.height - size.height - Self.overshoot,
            width: size.width + Self.overshoot * 2,
            height: size.height + Self.overshoot
        )

        let expanded = CGRect(x: Self.overshoot, y: Self.overshoot, width: size.width, height: size.height)
        let collapsed = Self.collapsedRect(housing: housing, in: bounds)
        let collapsedPath = Self.notchPath(
            in: collapsed, topRadius: 0, bottomRadius: min(10, (collapsed.height - Self.bleed) / 3)
        )
        self.collapsedPath = collapsedPath

        shape.frame = bounds
        shape.contentsScale = geometry.scale
        shape.fillColor = NSColor.black.cgColor
        // Black on a dark wallpaper would otherwise have no edge.
        shape.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        shape.lineWidth = 1
        shape.shadowColor = NSColor.black.cgColor
        shape.shadowOpacity = 0.5
        shape.shadowRadius = 10
        shape.shadowOffset = CGSize(width: 0, height: -2)
        shape.path = Self.notchPath(
            in: CGRect(x: expanded.minX, y: expanded.minY, width: expanded.width, height: expanded.height + Self.bleed),
            topRadius: Self.topRadius, bottomRadius: Self.bottomRadius
        )
        shape.zPosition = -1
        addSublayer(shape)

        content.frame = CGRect(x: expanded.minX, y: expanded.minY, width: expanded.width, height: Self.contentHeight)
        addSublayer(content)
        addRing(to: content, lead: lead, scale: geometry.scale)
        addText(to: content, scale: geometry.scale)

        if reduceMotion {
            fadeIn(self, delay: 0)
        } else {
            let grow = CASpringAnimation(keyPath: "path")
            grow.fromValue = collapsedPath
            grow.toValue = shape.path
            grow.mass = 1
            grow.stiffness = 170
            grow.damping = 17
            grow.duration = grow.settlingDuration
            shape.add(grow, forKey: "path")
            // The edge shows only once the shape has left the housing.
            animateEdge(from: 0, to: 1, duration: 0.3)
            fadeIn(content, delay: 0.2)
        }
    }

    /// Where the notch starts and ends: tucked just inside the camera
    /// housing, whose rounded corners would show an exact copy, or a sliver
    /// at the top edge where there is no housing.
    static func collapsedRect(housing: CGSize, in bounds: CGRect) -> CGRect {
        let width = housing.width - 2
        let height = max(housing.height - 1, 1)
        return CGRect(x: bounds.midX - width / 2, y: bounds.maxY - height, width: width, height: height + bleed)
    }

    /// Folds back into the top edge, and calls `completion` when gone.
    func retract(completion: @escaping () -> Void) {
        guard let collapsedPath else { return completion() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(completion)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = content.presentation()?.opacity ?? content.opacity
        fade.toValue = 0
        fade.duration = 0.12
        content.opacity = 0
        content.add(fade, forKey: "fadeIn")

        let fold = CABasicAnimation(keyPath: "path")
        fold.fromValue = shape.presentation()?.path ?? shape.path
        fold.toValue = collapsedPath
        fold.duration = Self.retractDuration
        fold.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.1, 1)
        shape.path = collapsedPath
        shape.add(fold, forKey: "path")

        animateEdge(from: 1, to: 0, duration: Self.retractDuration)
        shape.strokeColor = NSColor.clear.cgColor
        shape.shadowOpacity = 0
        CATransaction.commit()
    }

    private func animateEdge(from: CGFloat, to: CGFloat, duration: TimeInterval) {
        let stroke = CABasicAnimation(keyPath: "strokeColor")
        stroke.fromValue = NSColor.white.withAlphaComponent(0.16 * from).cgColor
        stroke.toValue = NSColor.white.withAlphaComponent(0.16 * to).cgColor
        stroke.duration = duration
        shape.add(stroke, forKey: "edge")
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = 0.5 * from
        shadow.toValue = 0.5 * to
        shadow.duration = duration
        shape.add(shadow, forKey: "shadow")
    }

    /// Core Animation makes presentation copies through this.
    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Outward-flaring top corners and rounded bottom ones (origin at the
    /// bottom left). Always the same sequence of elements, which is what
    /// lets Core Animation interpolate between two sizes.
    static func notchPath(in rect: CGRect, topRadius t: CGFloat, bottomRadius b: CGFloat) -> CGPath {
        let left = rect.minX + t
        let right = rect.maxX - t
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - t), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.minY + b))
        path.addQuadCurve(to: CGPoint(x: left + b, y: rect.minY), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: right - b, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.minY + b), control: CGPoint(x: right, y: rect.minY))
        path.addLine(to: CGPoint(x: right, y: rect.maxY - t))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    private static func ringFrame() -> CGRect {
        CGRect(x: 26, y: (contentHeight - ringDiameter) / 2, width: ringDiameter, height: ringDiameter)
    }

    /// Drains clockwise from the top over the lead and turns red for the
    /// last three seconds. It is the countdown itself, so it runs under
    /// Reduce Motion too.
    private func addRing(to content: CALayer, lead: TimeInterval, scale: CGFloat) {
        let frame = Self.ringFrame()
        let path = CGMutablePath()
        path.addArc(
            center: CGPoint(x: frame.midX, y: frame.midY), radius: frame.width / 2 - 2,
            startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true
        )
        let amber = OverlayRenderer.amber.cgColor
        let red = NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.23, alpha: 1).cgColor

        func ring(color: CGColor) -> CAShapeLayer {
            let ring = CAShapeLayer()
            ring.frame = content.bounds
            ring.contentsScale = scale
            ring.path = path
            ring.fillColor = nil
            ring.strokeColor = color
            ring.lineWidth = 3
            ring.lineCap = .round
            content.addSublayer(ring)
            return ring
        }
        _ = ring(color: NSColor.white.withAlphaComponent(0.15).cgColor)
        let progress = ring(color: red)
        progress.strokeEnd = 0

        let drain = CABasicAnimation(keyPath: "strokeEnd")
        drain.fromValue = 1
        drain.toValue = 0
        drain.duration = lead
        progress.add(drain, forKey: "drain")

        let redAt = max(0, lead - 3)
        if redAt > 0 {
            let warm = CAKeyframeAnimation(keyPath: "strokeColor")
            warm.values = [amber, amber, red]
            warm.keyTimes = [0, NSNumber(value: max(0, redAt - 0.4) / redAt), 1]
            warm.duration = redAt
            progress.add(warm, forKey: "warm")
        }
    }

    private func addText(to content: CALayer, scale: CGFloat) {
        let ring = Self.ringFrame()
        let secondsFont = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        let secondsHeight = OverlayRenderer.lineHeight(secondsFont)
        OverlayRenderer.configure(secondsLayer, font: secondsFont, color: .white, alignment: .center, scale: scale)
        secondsLayer.frame = CGRect(
            x: ring.minX, y: ring.midY - secondsHeight / 2, width: ring.width, height: secondsHeight
        )
        content.addSublayer(secondsLayer)

        let textX = ring.maxX + 14
        let width = content.bounds.width - textX - 20
        let title = CATextLayer()
        title.string = "Screen turning off"
        OverlayRenderer.configure(
            title, font: .systemFont(ofSize: 13, weight: .semibold), color: .white, alignment: .left, scale: scale
        )
        title.frame = CGRect(x: textX, y: ring.midY, width: width, height: 18)
        content.addSublayer(title)

        let hint = CATextLayer()
        hint.string = "Move the mouse to cancel"
        OverlayRenderer.configure(
            hint, font: .systemFont(ofSize: 11), color: NSColor.white.withAlphaComponent(0.6),
            alignment: .left, scale: scale
        )
        hint.frame = CGRect(x: textX, y: ring.midY - 17, width: width, height: 16)
        content.addSublayer(hint)
    }

    private func fadeIn(_ layer: CALayer, delay: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.beginTime = CACurrentMediaTime() + delay
        fade.duration = 0.25
        fade.fillMode = .backwards
        layer.add(fade, forKey: "fadeIn")
    }
}
