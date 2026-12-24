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
        // At least as tall as the corners need, so the path stays valid.
        let collapsedHeight = max(housing.height, 1)
        let collapsed = CGRect(
            x: bounds.midX - housing.width / 2, y: bounds.maxY - collapsedHeight,
            width: housing.width, height: collapsedHeight
        )

        let shape = CAShapeLayer()
        shape.frame = bounds
        shape.contentsScale = geometry.scale
        shape.fillColor = NSColor.black.cgColor
        shape.path = Self.notchPath(in: expanded, topRadius: Self.topRadius, bottomRadius: Self.bottomRadius)
        shape.zPosition = -1
        addSublayer(shape)

        let content = CALayer()
        content.frame = CGRect(x: expanded.minX, y: expanded.minY, width: expanded.width, height: Self.contentHeight)
        addSublayer(content)
        addRing(to: content, lead: lead, scale: geometry.scale)
        addText(to: content, scale: geometry.scale)

        if reduceMotion {
            fadeIn(self, delay: 0)
        } else {
            let grow = CASpringAnimation(keyPath: "path")
            grow.fromValue = Self.notchPath(in: collapsed, topRadius: 0, bottomRadius: collapsedHeight / 4)
            grow.toValue = shape.path
            grow.mass = 1
            grow.stiffness = 170
            grow.damping = 17
            grow.duration = grow.settlingDuration
            shape.add(grow, forKey: "grow")
            fadeIn(content, delay: 0.2)
        }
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
