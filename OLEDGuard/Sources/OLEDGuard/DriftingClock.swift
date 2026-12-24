import AppKit
import QuartzCore

/// A dim clock that wanders across a blacked-out screen. Its text is never in
/// the same place for long, so it doesn't burn in.
final class DriftingClockLayer: CATextLayer {
    private static let interval: TimeInterval = 60
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private var screenSize: CGSize = .zero
    private var timer: Timer?

    init(screenSize: CGSize, scale: CGFloat) {
        self.screenSize = screenSize
        super.init()
        let size = screenSize.height * 0.05
        fontSize = size
        font = NSFont.systemFont(ofSize: size, weight: .thin)
        foregroundColor = NSColor(white: 0.22, alpha: 1).cgColor
        alignmentMode = .center
        contentsScale = scale
        bounds = CGRect(origin: .zero, size: CGSize(width: size * 6, height: size * 1.5))
    }

    override init(layer: Any) {
        super.init(layer: layer)
        if let other = layer as? DriftingClockLayer {
            screenSize = other.screenSize
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        timer?.invalidate()
    }

    /// Shows the time and places it now, then moves it every minute.
    func start() {
        stop()
        refresh()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Centre point for a layer of `size` kept wholly inside `screen`. An
    /// oversized layer is centred. `random` picks a value in the range given.
    static func position(
        for size: CGSize,
        in screen: CGSize,
        random: (ClosedRange<CGFloat>) -> CGFloat
    ) -> CGPoint {
        let halfWidth = min(size.width, screen.width) / 2
        let halfHeight = min(size.height, screen.height) / 2
        return CGPoint(
            x: random(halfWidth...(screen.width - halfWidth)),
            y: random(halfHeight...(screen.height - halfHeight))
        )
    }

    private func refresh() {
        // Implicit animation would slide the text across the screen.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        string = Self.formatter.string(from: Date())
        self.position = Self.position(
            for: bounds.size,
            in: screenSize,
            random: { CGFloat.random(in: $0) }
        )
        CATransaction.commit()
    }
}
