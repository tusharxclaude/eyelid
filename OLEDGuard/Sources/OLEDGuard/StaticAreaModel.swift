import Foundation

/// Which parts of a display have stayed the same for long enough to dim. A
/// grid in row-major order with row 0 at the top; points and rects are
/// normalised to the display, also with a top-left origin.
struct StaticAreaModel {
    static let defaultColumns = 48
    /// Smaller luminance differences are capture noise, not change.
    static let changeThreshold: Float = 0.02
    /// Darker cells barely wear the panel.
    static let brightnessThreshold: Float = 0.35
    /// In cells.
    static let pointerRadius = 3.0

    let columns: Int
    let rows: Int

    private var luminance: [Float]
    /// The value at the last change, so that a slow drift adds up.
    private var reference: [Float]
    private var changedAt: [TimeInterval]
    private var hasFrame = false

    var cellCount: Int { columns * rows }

    init(columns: Int, rows: Int) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        let count = self.columns * self.rows
        luminance = Array(repeating: 0, count: count)
        reference = luminance
        changedAt = Array(repeating: 0, count: count)
    }

    /// Roughly square cells.
    init(displaySize: CGSize, columns: Int = StaticAreaModel.defaultColumns) {
        let ratio = displaySize.width > 0 ? Double(displaySize.height / displaySize.width) : 1
        self.init(columns: columns, rows: Int((Double(columns) * ratio).rounded()))
    }

    mutating func update(luminance frame: [Float], at time: TimeInterval) {
        guard frame.count == cellCount else { return }
        for index in frame.indices where !hasFrame || abs(frame[index] - reference[index]) > Self.changeThreshold {
            reference[index] = frame[index]
            changedAt[index] = time
        }
        luminance = frame
        hasFrame = true
    }

    func dimmed(at time: TimeInterval, delay: TimeInterval) -> [Bool] {
        (0..<cellCount).map {
            hasFrame && luminance[$0] > Self.brightnessThreshold && time - changedAt[$0] >= delay
        }
    }

    /// How dark to draw each cell: `strength` where dimmed, except near the
    /// pointer and over excluded rects.
    func alphas(
        at time: TimeInterval, delay: TimeInterval, strength: Float,
        pointer: CGPoint?, excluded: [CGRect]
    ) -> [Float] {
        let width = 1 / Double(columns)
        let height = 1 / Double(rows)
        return dimmed(at: time, delay: delay).enumerated().map { index, isDimmed in
            guard isDimmed else { return 0 }
            let column = index % columns
            let row = index / columns
            if let pointer {
                let dx = Double(column) + 0.5 - Double(pointer.x) * Double(columns)
                let dy = Double(row) + 0.5 - Double(pointer.y) * Double(rows)
                if dx * dx + dy * dy <= Self.pointerRadius * Self.pointerRadius { return 0 }
            }
            let cell = CGRect(x: Double(column) * width, y: Double(row) * height, width: width, height: height)
            return excluded.contains { $0.intersects(cell) } ? 0 : strength
        }
    }
}
