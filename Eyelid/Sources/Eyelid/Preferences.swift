import Foundation

enum MenuBarCover: String, CaseIterable, Codable {
    case off, dimmed, black

    var title: String {
        switch self {
        case .off: return "Off"
        case .dimmed: return "Dimmed"
        case .black: return "Black"
        }
    }
}

/// Settings added after the original handful in `AppDelegate`. Passed around
/// as a value; `load`/`save` are the only places that touch UserDefaults.
struct Preferences: Codable, Equatable {
    /// Treat an app keeping the display awake (video, slides) like a meeting.
    var exemptVideo = true
    /// Bundle identifiers, or process names for command-line tools, whose
    /// keep-awake requests don't count.
    var videoIgnoredApps = Preferences.keepAwakeUtilities

    var menuBarCover = MenuBarCover.off

    /// Needs Screen Recording permission, like `BlackoutAnimation.crtSqueeze`.
    var dimStaticAreas = false
    /// How much darker, 0...1.
    var staticDimStrength = 0.35
    /// Seconds unchanged before an area dims.
    var staticDimDelay: TimeInterval = 300
    /// Bundle identifiers whose windows are never dimmed.
    var staticDimExcludedApps: [String] = []

    var blackoutShortcutEnabled = true
    var pauseLength: TimeInterval = 30 * 60
    var showClock = false

    static let keepAwakeUtilities = [
        "com.if.Amphetamine", "info.marcel-dierkes.KeepingYouAwake", "com.sindresorhus.Lungo", "caffeinate",
    ]
    static let pauseLengths: [TimeInterval] = [15 * 60, 30 * 60, 60 * 60, 120 * 60]
    static let dimStrengths: [Double] = [0.2, 0.35, 0.5]
    static let dimDelays: [TimeInterval] = [120, 300, 600]

    private static let key = "com.oledguard.preferences"

    init() {}

    /// Missing keys keep their defaults, so adding a setting never resets
    /// the ones already saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exemptVideo = try c.decodeIfPresent(Bool.self, forKey: .exemptVideo) ?? exemptVideo
        videoIgnoredApps = try c.decodeIfPresent([String].self, forKey: .videoIgnoredApps) ?? videoIgnoredApps
        menuBarCover = try c.decodeIfPresent(MenuBarCover.self, forKey: .menuBarCover) ?? menuBarCover
        dimStaticAreas = try c.decodeIfPresent(Bool.self, forKey: .dimStaticAreas) ?? dimStaticAreas
        staticDimStrength = try c.decodeIfPresent(Double.self, forKey: .staticDimStrength) ?? staticDimStrength
        staticDimDelay = try c.decodeIfPresent(TimeInterval.self, forKey: .staticDimDelay) ?? staticDimDelay
        staticDimExcludedApps =
            try c.decodeIfPresent([String].self, forKey: .staticDimExcludedApps) ?? staticDimExcludedApps
        blackoutShortcutEnabled =
            try c.decodeIfPresent(Bool.self, forKey: .blackoutShortcutEnabled) ?? blackoutShortcutEnabled
        pauseLength = try c.decodeIfPresent(TimeInterval.self, forKey: .pauseLength) ?? pauseLength
        showClock = try c.decodeIfPresent(Bool.self, forKey: .showClock) ?? showClock
    }

    static func load(from defaults: UserDefaults = .standard) -> Preferences {
        guard let data = defaults.data(forKey: key) else { return Preferences() }
        return (try? JSONDecoder().decode(Preferences.self, from: data)) ?? Preferences()
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
