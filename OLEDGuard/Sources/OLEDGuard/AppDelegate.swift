import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let idleClock: IdleClock
    private let blackout: BlackoutController
    private let warning: WarningController
    let model = AppModel()
    private lazy var panel = PanelController(model: model)
    private lazy var settingsWindow = SettingsWindowController(model: model)
    /// Separate from `warning`, which `tick()` hides whenever the idle clock
    /// isn't in its warning phase.
    private let preview = WarningController()
    private var previewTimer: Timer?
    private var pollTimer: Timer?
    private var statusItem: NSStatusItem?
    private var lastKnownMicActive: Bool?

    /// Real system dependencies by default; overridable so `tick()`'s
    /// orchestration (meeting-end idle reset, pause-expiry-then-blackout
    /// ordering, show/hide edge-triggering) can run deterministically in
    /// tests instead of against live CoreAudio/AppKit/wall-clock state.
    private let micActiveProvider: () -> Bool
    private let selectedScreensProvider: () -> [NSScreen]
    private let now: () -> Date
    private let pauseExpiredNotifier: () -> Void

    var isBlackedOut: Bool { blackout.isBlackedOut }
    var isWarning: Bool { warning.isShowing }
    /// The text next to the menu bar icon, exposed for tests ("" or "0:42").
    private(set) var statusTitle = ""
    /// Whether the menu bar icon is greyed out, exposed for tests.
    private(set) var isStatusDimmed = false

    private static let thresholdKey = "com.oledguard.idleThresholdSeconds"
    private static let pausedKey = "com.oledguard.isPaused"
    private static let pauseExpiresAtKey = "com.oledguard.pauseExpiresAt"
    private static let previewLead: TimeInterval = 5
    /// The menu bar shows a countdown only for the last minute — it isn't on
    /// the OLED, so it can be on screen longer than the on-display warning.
    private static let menuBarCountdownWindow: TimeInterval = 60

    /// Pause auto-expires rather than running indefinitely, so a forgotten
    /// pause can't silently leave OLED protection off forever.
    private static let pauseDuration: TimeInterval = 30 * 60
    private static let extendPauseActionIdentifier = "com.oledguard.extendPause"
    private static let pauseExpiredCategoryIdentifier = "com.oledguard.pauseExpired"

    init(
        idleClock: IdleClock = IdleClock(),
        blackout: BlackoutController = BlackoutController(),
        warning: WarningController = WarningController(),
        micActiveProvider: @escaping () -> Bool = MeetingExemption.isMicrophoneActive,
        selectedScreensProvider: @escaping () -> [NSScreen] = DisplayPrefs.selectedScreens,
        now: @escaping () -> Date = Date.init,
        pauseExpiredNotifier: @escaping () -> Void = AppDelegate.postPauseExpiredNotification
    ) {
        self.idleClock = idleClock
        self.blackout = blackout
        self.warning = warning
        self.micActiveProvider = micActiveProvider
        self.selectedScreensProvider = selectedScreensProvider
        self.now = now
        self.pauseExpiredNotifier = pauseExpiredNotifier
        super.init()
    }

    private var idleThreshold: TimeInterval {
        get {
            let stored = UserDefaults.standard.double(forKey: Self.thresholdKey)
            return stored > 0 ? stored : 300
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.thresholdKey) }
    }

    private var isPaused: Bool {
        get { UserDefaults.standard.bool(forKey: Self.pausedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.pausedKey) }
    }

    private var warningStyle: WarningStyle {
        get { .resolve(stored: UserDefaults.standard.string(forKey: WarningStyle.defaultsKey)) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: WarningStyle.defaultsKey) }
    }

    private var blackoutAnimation: BlackoutAnimation {
        get {
            .resolve(
                stored: UserDefaults.standard.string(forKey: BlackoutAnimation.defaultsKey),
                storedStyle: UserDefaults.standard.string(forKey: WarningStyle.defaultsKey)
            )
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: BlackoutAnimation.defaultsKey) }
    }

    private var pauseExpiresAt: Date? {
        get { UserDefaults.standard.object(forKey: Self.pauseExpiresAtKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.pauseExpiresAtKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // A template image, so the system tints it for light/dark menu bars.
        let icon = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "OLED Guard")
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item

        connectModel()
        refreshModel()
        updateStatus()
        setUpNotifications()

        idleClock.onRealInput = { [weak self] in
            DispatchQueue.main.async { self?.handleRealInput() }
        }
        blackout.onEscape = { [weak self] in
            DispatchQueue.main.async { self?.dismissBlackoutManually() }
        }

        guard idleClock.start() else {
            presentPermissionAlert()
            return
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshModel),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        // Common modes, so the countdowns keep running during event tracking,
        // such as dragging the settings window or its scroller.
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let extendAction = UNNotificationAction(
            identifier: Self.extendPauseActionIdentifier,
            title: "Extend 30 more minutes",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.pauseExpiredCategoryIdentifier,
            actions: [extendAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])

        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                NSLog("[OLEDGuard] notification authorization failed: \(error)")
            }
        }
    }

    func tick() {
        // Runs even with no display selected: the pause countdown in the
        // menu bar still has to move, and end.
        if isPaused, BlackoutPolicy.isPauseExpired(pauseExpiresAt: pauseExpiresAt, now: now()) {
            expirePause()
        }
        let selectedScreens = selectedScreensProvider()
        guard !selectedScreens.isEmpty else {
            updateStatus()
            return
        }

        idleClock.pollSecureInputFallback()

        let micActive = micActiveProvider()
        if micActive != lastKnownMicActive {
            if BlackoutPolicy.shouldResetIdleClockOnMeetingEnd(
                previousMicActive: lastKnownMicActive, currentMicActive: micActive
            ) {
                idleClock.markInputNow()
            }
            NSLog("[OLEDGuard] meeting exemption active: \(micActive)")
            lastKnownMicActive = micActive
        }

        let idle = idleClock.idleInterval
        let threshold = idleThreshold
        let phase = BlackoutPolicy.phase(
            idleInterval: idle,
            threshold: threshold,
            warningLead: BlackoutPolicy.warningLead(forThreshold: threshold),
            isPaused: isPaused,
            isMicActive: micActive
        )

        switch phase {
        case .none:
            warning.hide()
            if blackout.isBlackedOut { blackout.hide() }
        case .warning(let remaining):
            if blackout.isBlackedOut { blackout.hide() }
            // Lead is the time actually left, so the glow ramp and fade
            // still end on time if the warning starts mid-way (e.g. the
            // style was switched on, or a tick ran late).
            warning.show(on: selectedScreens, lead: remaining, style: warningStyle, animation: blackoutAnimation)
        case .blackout:
            if !blackout.isBlackedOut { blackout.show(on: selectedScreens) }
            // After the blackout is up, so there's no lit frame in between.
            warning.hide()
        }

        updateStatus(isMicActive: micActive)
    }

    /// Everything that shows the current state: menu bar, panel, settings.
    private func updateStatus(isMicActive: Bool? = nil) {
        let status = protectionStatus(isMicActive: isMicActive ?? micActiveProvider())
        if model.statusModel.status != status { model.statusModel.status = status }
        let isCountingDown = status.kind == .watching || status.kind == .warning
        updateStatusItem(untilBlackout: isCountingDown ? idleThreshold - idleClock.idleInterval : nil)
    }

    /// Paused: greyed-out icon with the time until protection resumes.
    /// Otherwise the plain icon, plus "0:42" in the last minute before
    /// blackout.
    private func updateStatusItem(untilBlackout: TimeInterval?) {
        var title = ""
        if isPaused {
            if let pauseExpiresAt {
                title = Self.formatCountdown(pauseExpiresAt.timeIntervalSince(now()))
            }
        } else if let untilBlackout, untilBlackout > 0, untilBlackout <= Self.menuBarCountdownWindow {
            title = Self.formatCountdown(untilBlackout)
        }
        if title != statusTitle {
            statusTitle = title
            statusItem?.button?.title = title
        }
        isStatusDimmed = isPaused
        if let button = statusItem?.button, button.appearsDisabled != isPaused {
            button.appearsDisabled = isPaused
        }
    }

    static func formatCountdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    func protectionStatus(isMicActive: Bool) -> ProtectionStatus {
        if isPaused {
            guard let pauseExpiresAt else {
                return ProtectionStatus(kind: .paused, headline: "Paused", fractionLeft: nil)
            }
            let left = pauseExpiresAt.timeIntervalSince(now())
            return ProtectionStatus(
                kind: .paused, headline: "Paused — resumes in " + Self.formatCountdown(left),
                fractionLeft: min(1, max(0, left / Self.pauseDuration))
            )
        }
        if selectedScreensProvider().isEmpty {
            return ProtectionStatus(kind: .noDisplay, headline: "No OLED display selected", fractionLeft: nil)
        }
        if isMicActive {
            return ProtectionStatus(kind: .exempt, headline: "Exempt — mic active", fractionLeft: nil)
        }
        if blackout.isBlackedOut {
            return ProtectionStatus(kind: .blackedOut, headline: "Blacked out", fractionLeft: nil)
        }
        let left = idleThreshold - idleClock.idleInterval
        return ProtectionStatus(
            kind: warning.isShowing ? .warning : .watching, headline: "Blackout in " + Self.formatCountdown(left),
            fractionLeft: min(1, max(0, left / idleThreshold))
        )
    }

    @objc private func togglePanel() {
        guard let button = statusItem?.button else { return }
        refreshModel()
        updateStatus()
        panel.toggle(relativeTo: button)
    }

    private func handleRealInput() {
        warning.hide()
        if blackout.isBlackedOut {
            blackout.hide()
        }
    }

    /// Escape key or menu item — always works, independent of the
    /// CGEventTap/Input Monitoring permission.
    @objc private func dismissBlackoutManually() {
        idleClock.markInputNow()
        warning.hide()
        blackout.hide()
    }

    private func presentPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Input Monitoring Permission Needed"
        alert.informativeText =
            "OLED Guard needs Input Monitoring access to detect real keyboard/mouse "
            + "activity (and ignore Amphetamine's synthetic cursor-jiggle). "
            + "Grant it in System Settings > Privacy & Security > Input Monitoring, "
            + "then relaunch OLED Guard."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Quit")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        {
            NSWorkspace.shared.open(url)
        }
        NSApp.terminate(nil)
    }

    private func connectModel() {
        model.toggleDisplay = { [weak self] in self?.toggleDisplay(id: $0) }
        model.setThreshold = { [weak self] in
            self?.idleThreshold = $0
            self?.refreshModel()
            self?.updateStatus()
        }
        model.setWarningStyle = { [weak self] in self?.setWarningStyle($0) }
        model.setAnimation = { [weak self] in
            self?.blackoutAnimation = $0
            self?.warning.hide()
            self?.refreshModel()
        }
        model.togglePaused = { [weak self] in self?.togglePaused() }
        model.toggleLaunchAtLogin = { [weak self] in
            LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled)
            self?.refreshModel()
        }
        model.preview = { [weak self] in self?.showPreview(style: $0, animation: $1) }
        model.openSettings = { [weak self] in self?.settingsWindow.show($0) }
        model.quit = { NSApp.terminate(nil) }
    }

    /// Also run on `NSApplication.didChangeScreenParametersNotification`
    /// (see `applicationDidFinishLaunching`) so a display attached/detached
    /// after launch shows up without a relaunch.
    @objc private func refreshModel() {
        model.displays = NSScreen.screens.compactMap { screen in
            guard let id = screen.displayID else { return nil }
            let size = screen.frame.size
            return DisplayItem(
                id: Int(id), name: screen.localizedName,
                resolution: "\(Int(size.width)) × \(Int(size.height))",
                aspectRatio: size.width / max(size.height, 1), isSelected: DisplayPrefs.isSelected(screen)
            )
        }
        model.threshold = idleThreshold
        model.warningStyle = warningStyle
        model.animation = blackoutAnimation
        model.isPaused = isPaused
        model.launchAtLogin = LaunchAtLogin.isEnabled
    }

    private func toggleDisplay(id: Int) {
        guard let screen = NSScreen.screens.first(where: { $0.displayID.map { Int($0) } == id }) else { return }
        DisplayPrefs.toggle(screen)
        // Defensive: this click is itself real HID input the event tap
        // already saw, but an AX-driven click (e.g. scripted via System
        // Events) wouldn't register with the tap's hardware-source filter,
        // so a display newly opted in wouldn't get a fresh window.
        idleClock.markInputNow()
        refreshModel()
        updateStatus()
    }

    private func setWarningStyle(_ style: WarningStyle) {
        // Pin the animation first: while none is stored, it is derived from
        // the stored style (see `BlackoutAnimation.resolve`) and would change.
        let animation = blackoutAnimation
        blackoutAnimation = animation
        warningStyle = style
        // A warning already on screen keeps its old look otherwise.
        warning.hide()
        refreshModel()
    }

    /// Plays a warning and animation on the selected displays (or
    /// the main one), shortened. Real input doesn't cancel it: the mouse is
    /// still moving from the click that started it.
    private func showPreview(style: WarningStyle, animation: BlackoutAnimation) {
        previewTimer?.invalidate()
        preview.hide()
        let selected = selectedScreensProvider()
        let screens = selected.isEmpty ? [NSScreen.main].compactMap { $0 } : selected
        preview.show(on: screens, lead: Self.previewLead, style: style, animation: animation)
        let timer = Timer(timeInterval: Self.previewLead + 0.6, repeats: false) { [weak self] _ in
            self?.preview.hide()
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
    }

    func togglePaused() {
        isPaused.toggle()
        if isPaused {
            pauseExpiresAt = now().addingTimeInterval(Self.pauseDuration)
            warning.hide()
            blackout.hide()
        } else {
            pauseExpiresAt = nil
            // Resuming shouldn't instantly re-blackout because idle time
            // built up while paused — give it a fresh idle window.
            idleClock.markInputNow()
        }
        refreshModel()
        updateStatus()
    }

    /// Fires from `tick()` once `pauseExpiresAt` has passed — not a user
    /// action, so it has to refresh the model itself.
    private func expirePause() {
        isPaused = false
        pauseExpiresAt = nil
        idleClock.markInputNow()
        pauseExpiredNotifier()
        refreshModel()
    }

    private func extendPause() {
        isPaused = true
        pauseExpiresAt = now().addingTimeInterval(Self.pauseDuration)
        warning.hide()
        blackout.hide()
        refreshModel()
        updateStatus()
    }

    private static func postPauseExpiredNotification() {
        let content = UNMutableNotificationContent()
        content.title = "OLED Guard"
        content.body = "Pause expired after 30 minutes — blackout protection has resumed."
        content.categoryIdentifier = pauseExpiredCategoryIdentifier
        let request = UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("[OLEDGuard] failed to deliver pause-expired notification: \(error)")
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == Self.extendPauseActionIdentifier {
            DispatchQueue.main.async { [weak self] in
                self?.extendPause()
            }
        }
        completionHandler()
    }
}
