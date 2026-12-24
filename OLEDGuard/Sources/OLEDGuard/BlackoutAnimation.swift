import AppKit
import QuartzCore

/// How the picture disappears at the very end of the Warning. Independent of
/// `WarningStyle`, which is how the countdown before it looks.
enum BlackoutAnimation: String, CaseIterable {
    case crt, iris, dissolve, fade, none

    static let defaultsKey = "com.oledguard.blackoutAnimation"

    var title: String {
        switch self {
        case .crt: return "CRT Power-Off"
        case .iris: return "Iris Close"
        case .dissolve: return "Pixel Dissolve"
        case .fade: return "Fade to Black"
        case .none: return "None"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .crt: return 1.1
        case .iris: return 1.2
        case .dissolve: return 1.8
        case .fade: return 2.5
        case .none: return 0
        }
    }

    /// Everything but the plain fade moves or flashes, so Reduce Motion
    /// swaps it for the fade.
    func resolved(reduceMotion: Bool) -> BlackoutAnimation {
        reduceMotion && self != .none ? .fade : self
    }

    /// Before 0.3 the fade was part of the warning style. With no animation
    /// stored yet, an explicitly chosen old style keeps what it did then.
    static func resolve(stored: String?, storedStyle: String?) -> BlackoutAnimation {
        if let animation = stored.flatMap(BlackoutAnimation.init(rawValue:)) { return animation }
        switch storedStyle {
        case "glowAndFade", "beam", "fade": return .fade
        case "glow", "off": return .none
        default: return .crt
        }
    }
}

/// Builds the layers for a `BlackoutAnimation`. Every variant follows the
/// same contract: invisible until `lead - duration`, fully black at `lead`,
/// and black from then on (the layers' model values are the end state), so
/// a late poll tick never uncovers the screen before the real blackout.
/// Drawn entirely with overlays; nothing reads the screen's contents, so no
/// Screen Recording permission is needed.
enum BlackoutAnimator {
    static let zPosition: CGFloat = 1000

    static func add(_ animation: BlackoutAnimation, to root: CALayer, lead: TimeInterval, scale: CGFloat) {
        guard animation != .none else { return }
        let duration = min(animation.duration, lead)
        let begin = CACurrentMediaTime() + lead - duration

        let container = CALayer()
        container.frame = root.bounds
        container.zPosition = zPosition
        root.addSublayer(container)

        switch animation {
        case .crt: addCRT(to: container, begin: begin, duration: duration)
        case .iris: addIris(to: container, begin: begin, duration: duration, scale: scale)
        case .dissolve: addDissolve(to: container, begin: begin, duration: duration)
        case .fade: addFade(to: container, begin: begin, duration: duration)
        case .none: break
        }
    }

    /// The picture brightens and is squeezed to a white-hot horizontal line,
    /// the line shrinks to a dot, and the dot dies out.
    private static func addCRT(to container: CALayer, begin: TimeInterval, duration: TimeInterval) {
        let size = container.bounds.size
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        let flash = CALayer()
        flash.frame = container.bounds
        flash.backgroundColor = NSColor.white.cgColor
        flash.opacity = 0
        container.addSublayer(flash)
        animate(flash, "opacity", values: [0, 0.35, 0], times: [0, 0.35, 0.5], begin: begin, duration: duration)

        for isTop in [true, false] {
            let shutter = CALayer()
            // The halves overlap by a point so no seam shows between them.
            shutter.frame = CGRect(
                x: 0, y: isTop ? center.y - 0.5 : 0, width: size.width, height: center.y + 0.5
            )
            shutter.backgroundColor = NSColor.black.cgColor
            container.addSublayer(shutter)
            let travel = (center.y + 1) * (isTop ? 1 : -1)
            animate(
                shutter, "transform.translation.y", values: [travel, 0, 0], times: [0, 0.4, 1],
                begin: begin, duration: duration, timing: .easeIn
            )
        }

        // Wide and faint under thin and bright reads as phosphor glow.
        for (height, alpha) in [(CGFloat(26), CGFloat(0.22)), (CGFloat(10), CGFloat(0.4)), (CGFloat(3), CGFloat(1))] {
            let line = CALayer()
            line.bounds = CGRect(x: 0, y: 0, width: size.width, height: height)
            line.position = center
            line.cornerRadius = height / 2
            line.backgroundColor = NSColor(calibratedRed: 0.88, green: 0.95, blue: 1, alpha: alpha).cgColor
            line.opacity = 0
            container.addSublayer(line)
            animate(
                line, "opacity", values: [0, 0, 1, 1, 0], times: [0, 0.3, 0.4, 0.72, 0.8],
                begin: begin, duration: duration
            )
            animate(
                line, "transform.scale.x", values: [1, 1, 0.004, 0.004], times: [0, 0.42, 0.75, 1],
                begin: begin, duration: duration, timing: .easeInEaseOut
            )
        }

        let dot = CAGradientLayer()
        dot.type = .radial
        dot.bounds = CGRect(x: 0, y: 0, width: 56, height: 56)
        dot.position = center
        dot.colors = [
            NSColor.white.cgColor,
            NSColor(calibratedRed: 0.75, green: 0.9, blue: 1, alpha: 0.45).cgColor,
            NSColor(calibratedRed: 0.75, green: 0.9, blue: 1, alpha: 0).cgColor,
        ]
        dot.locations = [0, 0.25, 1]
        dot.startPoint = CGPoint(x: 0.5, y: 0.5)
        dot.endPoint = CGPoint(x: 1, y: 1)
        dot.opacity = 0
        container.addSublayer(dot)
        animate(
            dot, "opacity", values: [0, 0, 1, 0], times: [0, 0.65, 0.76, 1],
            begin: begin, duration: duration
        )
        animate(
            dot, "transform.scale", values: [1, 1, 0.2], times: [0, 0.76, 1],
            begin: begin, duration: duration
        )
    }

    /// A circular opening that closes on the middle of the screen.
    private static func addIris(to container: CALayer, begin: TimeInterval, duration: TimeInterval, scale: CGFloat) {
        let bounds = container.bounds
        func path(radius: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addEllipse(
                in: CGRect(x: bounds.midX - radius, y: bounds.midY - radius, width: radius * 2, height: radius * 2)
            )
            return path
        }
        let iris = CAShapeLayer()
        iris.frame = bounds
        iris.contentsScale = scale
        iris.fillColor = NSColor.black.cgColor
        iris.fillRule = .evenOdd
        iris.path = path(radius: 0.01)
        container.addSublayer(iris)

        let open = path(radius: hypot(bounds.width, bounds.height) / 2 + 1)
        // Pauses on a small circle before snapping shut, as in old cartoons.
        let peek = path(radius: bounds.height * 0.08)
        animate(
            iris, "path", values: [open, peek, peek, path(radius: 0.01)], times: [0, 0.6, 0.8, 1],
            begin: begin, duration: duration, timing: .easeInEaseOut
        )
    }

    /// Square blocks switch off in random order.
    private static func addDissolve(to container: CALayer, begin: TimeInterval, duration: TimeInterval) {
        let size = container.bounds.size
        let rows = 12
        let side = size.height / CGFloat(rows)
        guard side > 0 else { return }
        let columns = Int((size.width / side).rounded(.up))
        let blockDuration = duration * 0.15

        for index in 0..<(rows * columns) {
            let block = CALayer()
            // A point of overlap so no grid lines show between blocks.
            block.frame = CGRect(
                x: CGFloat(index % columns) * side, y: CGFloat(index / columns) * side,
                width: side + 1, height: side + 1
            )
            block.backgroundColor = NSColor.black.cgColor
            container.addSublayer(block)
            let delay = Double.random(in: 0...(duration - blockDuration))
            animate(block, "opacity", values: [0, 1], times: [0, 1], begin: begin + delay, duration: blockDuration)
        }
    }

    private static func addFade(to container: CALayer, begin: TimeInterval, duration: TimeInterval) {
        container.backgroundColor = NSColor.black.cgColor
        animate(container, "opacity", values: [0, 1], times: [0, 1], begin: begin, duration: duration)
    }

    /// `.backwards` fill holds the first value until `begin`; afterwards the
    /// layer's own (black) model value applies.
    private static func animate(
        _ layer: CALayer, _ keyPath: String, values: [Any], times: [Double],
        begin: TimeInterval, duration: TimeInterval, timing: CAMediaTimingFunctionName = .linear
    ) {
        // Core Animation wants key times to span 0...1; hold the last value.
        var values = values
        var times = times
        if let lastTime = times.last, lastTime < 1, let lastValue = values.last {
            values.append(lastValue)
            times.append(1)
        }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: timing), count: values.count - 1)
        animation.beginTime = begin
        animation.duration = duration
        animation.fillMode = .backwards
        layer.add(animation, forKey: keyPath)
    }
}
