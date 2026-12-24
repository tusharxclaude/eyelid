import Foundation

/// What the app is doing right now, for the panel and the settings window.
struct ProtectionStatus: Equatable {
    enum Kind { case watching, warning, blackedOut, paused, exempt, noDisplay }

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

    var toggleDisplay: (DisplayItem.ID) -> Void = { _ in }
    var setThreshold: (TimeInterval) -> Void = { _ in }
    var setWarningStyle: (WarningStyle) -> Void = { _ in }
    var setAnimation: (BlackoutAnimation) -> Void = { _ in }
    var togglePaused: () -> Void = {}
    var toggleLaunchAtLogin: () -> Void = {}
    /// Plays a combination full screen, without changing the settings.
    var preview: (WarningStyle, BlackoutAnimation) -> Void = { _, _ in }
    var openSettings: (SettingsPage) -> Void = { _ in }
    var quit: () -> Void = {}
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, animations
    var id: String { rawValue }
}
