import Foundation

/// What the app is doing right now, for the panel and the settings window.
struct ProtectionStatus: Equatable {
    enum Kind { case watching, warning, blackedOut, paused, exempt, exemptByApp, noDisplay }

    var kind: Kind
    /// "Blackout in 3:12", "Paused — resumes in 29:12", ...
    var headline: String
    /// How much of the current countdown is left, 1...0; nil without one.
    var fractionLeft: Double?
}

/// Published once a second. Kept apart from `AppModel` so the ticking
/// countdown redraws only the views that show it, not the gallery.
final class StatusModel: ObservableObject {
    @Published var status = ProtectionStatus(kind: .noDisplay, headline: "", fractionLeft: nil)
}

struct DisplayItem: Identifiable, Equatable {
    /// CGDirectDisplayID.
    let id: Int
    let name: String
    /// "3440 × 1440"
    let resolution: String
    /// Width over height, for drawing a miniature.
    let aspectRatio: Double
    let isSelected: Bool
}

/// Settings as the SwiftUI views see them. Views read the published values
/// and call the closures; `AppDelegate` owns the behaviour, fills the
/// closures in, and refreshes the values after every change.
final class AppModel: ObservableObject {
    static let thresholds: [TimeInterval] = [60, 300, 600, 1800]

    let statusModel = StatusModel()

    @Published var displays: [DisplayItem] = []
    @Published var threshold: TimeInterval = 300
    @Published var warningStyle: WarningStyle = .notch
    @Published var animation: BlackoutAnimation = .crt
    @Published var isPaused = false
    @Published var launchAtLogin = false
    /// macOS refused the last change to `launchAtLogin`.
    @Published var isLaunchAtLoginRefused = false
    /// The shortcut is on but macOS refused to register it.
    @Published var isShortcutUnavailable = false
    @Published var preferences = Preferences()
    /// Whether macOS has granted Screen Recording.
    @Published var hasScreenRecording = false
    /// Apps keeping the display awake right now, ignored ones included.
    @Published var keepAwakeApps: [AppItem] = []
    /// Seconds of blackout per day, oldest first, ending today: 7 entries.
    @Published var blackoutWeek: [DaySeconds] = []
    @Published var blackoutTotal: TimeInterval = 0
    /// False in builds from source, which don't update themselves.
    @Published var canUpdate = false
    @Published var checksForUpdates = false
    /// The version of an update the user hasn't seen yet.
    @Published var pendingUpdate: String?

    var toggleDisplay: (DisplayItem.ID) -> Void = { _ in }
    var setThreshold: (TimeInterval) -> Void = { _ in }
    var setWarningStyle: (WarningStyle) -> Void = { _ in }
    var setAnimation: (BlackoutAnimation) -> Void = { _ in }
    /// Pauses for the given length, which also becomes the default.
    var pause: (TimeInterval) -> Void = { _ in }
    var resume: () -> Void = {}
    var updatePreferences: (Preferences) -> Void = { _ in }
    var requestScreenRecording: () -> Void = {}
    var blackOutNow: () -> Void = {}
    var toggleLaunchAtLogin: () -> Void = {}
    var openLoginItems: () -> Void = {}
    /// Plays a combination full screen, without changing the settings.
    var preview: (WarningStyle, BlackoutAnimation) -> Void = { _, _ in }
    var openSettings: (SettingsPage) -> Void = { _ in }
    var checkForUpdates: () -> Void = {}
    var toggleUpdateChecks: () -> Void = {}
    var quit: () -> Void = {}
}

struct AppItem: Identifiable, Equatable {
    /// Bundle identifier, or process name when there is none.
    let id: String
    let name: String
}

struct DaySeconds: Identifiable, Equatable {
    /// Start of the day, local time.
    let day: Date
    let seconds: TimeInterval
    var id: Date { day }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, animations, protection
    var id: String { rawValue }
}
