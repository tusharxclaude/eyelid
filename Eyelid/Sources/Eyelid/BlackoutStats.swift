import Foundation

/// Seconds of blackout per day, kept in UserDefaults for the week chart and
/// the running total.
final class BlackoutStats {
    private static let key = "com.oledguard.blackoutStats"
    private static let retainedDays = 30
    /// Writes are batched: a blackout accrues over hours, so a per-event
    /// write to defaults would be wasted I/O.
    private static let writeInterval: TimeInterval = 60

    private struct Stored: Codable {
        var total: TimeInterval
        /// Keyed "yyyy-MM-dd" in the calendar's time zone.
        var days: [String: TimeInterval]
    }

    private let defaults: UserDefaults
    private let calendar: Calendar
    private var stored: Stored
    /// Seconds added since the last write.
    private var unsaved: TimeInterval = 0

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
        if let data = defaults.data(forKey: BlackoutStats.key),
            let decoded = try? JSONDecoder().decode(Stored.self, from: data)
        {
            stored = decoded
        } else {
            stored = Stored(total: 0, days: [:])
        }
    }

    var total: TimeInterval { stored.total }

    func add(_ seconds: TimeInterval, at date: Date) {
        guard seconds > 0 else { return }
        stored.total += seconds
        stored.days[dayKey(for: date), default: 0] += seconds
        prune(endingAt: date)
        unsaved += seconds
        if unsaved >= Self.writeInterval {
            flush()
        }
    }

    /// Seven entries, oldest first, ending on the day of `date`; days with
    /// no blackout are zero.
    func week(endingAt date: Date) -> [DaySeconds] {
        let today = calendar.startOfDay(for: date)
        return (0..<7).map { (offset: Int) -> DaySeconds in
            let day = calendar.date(byAdding: .day, value: offset - 6, to: today) ?? today
            return DaySeconds(day: day, seconds: stored.days[dayKey(for: day)] ?? 0)
        }
    }

    func flush() {
        guard unsaved > 0 else { return }
        unsaved = 0
        defaults.set(try? JSONEncoder().encode(stored), forKey: BlackoutStats.key)
    }

    private func dayKey(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Drops days before the retained window. Zero-padded keys sort as
    /// strings, so a plain comparison finds the cutoff.
    private func prune(endingAt date: Date) {
        let today = calendar.startOfDay(for: date)
        guard let oldest = calendar.date(byAdding: .day, value: 1 - Self.retainedDays, to: today) else { return }
        let cutoff = dayKey(for: oldest)
        stored.days = stored.days.filter { $0.key >= cutoff }
    }
}
