import AppKit
import UserNotifications

/// Why blackout is being held off.
enum Exemption: Equatable {
    case microphone
    case app(String)

    var headline: String {
        switch self {
        case .microphone: return "Exempt — mic active"
        case .app(let name): return "Exempt — \(name) keeps the display on"
        }
    }

    var statusKind: ProtectionStatus.Kind {
        switch self {
        case .microphone: return .exempt
        case .app: return .exemptByApp
        }
    }
}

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
    private let menuBarCover = MenuBarCoverController()
    private let staticDimmer = StaticAreaDimmer()
    private let hotKey = GlobalHotKey()
    private let updates = UpdateController()
    private let stats: BlackoutStats
    private var preferences: Preferences
    /// nil until the first tick has looked.
    private var wasExempt: Bool?
    private var exemption: Exemption?
    private var lastTick: Date?

    /// Set while a blackout the user asked for is starting or showing. It
    /// ignores the idle clock and exemptions and ends on real input, but not
    /// before `acceptsInputFrom`: releasing the shortcut's keys, or the mouse
    /// settling after the click, is real input too.
    private var manualBlackout: (acceptsInputFrom: Date, timer: Timer?)?

    /// Real system dependencies by default; overridable so `tick()`'s
    /// orchestration (meeting-end idle reset, pause-expiry-then-blackout
    /// ordering, show/hide edge-triggering) can run deterministically in
    /// tests instead of against live CoreAudio/AppKit/wall-clock state.
    private let micActiveProvider: () -> Bool
    private let keepAwakeAppsProvider: () -> [AppItem]
    private let selectedScreensProvider: () -> [NSScreen]
    private let now: () -> Date
    private let pauseExpiredNotifier: () -> Void

    var isBlackedOut: Bool { blackout.isBlackedOut }
    var isWarning: Bool { warning.isShowing }
    /// The text next to the menu bar icon, exposed for tests ("" or "0:42").
    private(set) var statusTitle = ""
    /// Whether the menu bar icon is greyed out, exposed for tests.
    private(set) var isStatusDimmed = false

    // The "com.oledguard" prefix predates the rename to Eyelid; changing it
    // would discard existing users' saved settings.
    private static let thresholdKey = "com.oledguard.idleThresholdSeconds"
    private static let pausedKey = "com.oledguard.isPaused"
    private static let pauseExpiresAtKey = "com.oledguard.pauseExpiresAt"
    private static let previewLead: TimeInterval = 5
    /// The menu bar shows a countdown only for the last minute — it isn't on
    /// the OLED, so it can be on screen longer than the on-display warning.
    private static let menuBarCountdownWindow: TimeInterval = 60

    /// Pause auto-expires rather than running indefinitely, so a forgotten
    /// pause can't silently leave OLED protection off forever.
    private var pauseDuration: TimeInterval { preferences.pauseLength }
    private static let manualInputGrace: TimeInterval = 1
    private static let extendPauseActionIdentifier = "com.oledguard.extendPause"
    private static let pauseExpiredCategoryIdentifier = "com.oledguard.pauseExpired"

    init(
        idleClock: IdleClock = IdleClock(),
        blackout: BlackoutController = BlackoutController(),
        warning: WarningController = WarningController(),
        micActiveProvider: @escaping () -> Bool = MeetingExemption.isMicrophoneActive,
        keepAwakeAppsProvider: @escaping () -> [AppItem] = VideoExemption.keepAwakeApps,
        selectedScreensProvider: @escaping () -> [NSScreen] = DisplayPrefs.selectedScreens,
        preferences: Preferences = .load(),
        stats: BlackoutStats = BlackoutStats(),
        now: @escaping () -> Date = Date.init,
        pauseExpiredNotifier: @escaping () -> Void = AppDelegate.postPauseExpiredNotification
    ) {
        self.idleClock = idleClock
        self.blackout = blackout
        self.warning = warning
        self.micActiveProvider = micActiveProvider
        self.keepAwakeAppsProvider = keepAwakeAppsProvider
        self.selectedScreensProvider = selectedScreensProvider
        self.preferences = preferences
        self.stats = stats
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
        item.button?.image = MenuBarIcon.make()
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item

        connectModel()
        refreshModel()
        hotKey.onPress = { [weak self] in self?.blackOutNow() }
        updateHotKey()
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

        NSApp.mainMenu = MainMenu.make(settingsTarget: self, settingsAction: #selector(openSettingsFromMenu))

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        // Common modes, so the countdowns keep running during event tracking,
        // such as dragging the settings window or its scroller.
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        updates.onChange = { [weak self] in self?.refreshUpdates() }
        updates.start()
        refreshUpdates()

        // The stored choice, not the connected screens: an unplugged monitor
        // must not open the window at every login.
        if DisplayPrefs.selectedDisplayIDs().isEmpty {
            settingsWindow.show(.general)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show(.general)
        return false
    }

    @objc private func openSettingsFromMenu() {
        settingsWindow.show(.general)
    }

    /// Overlays keep the frames of the screens they were made on, so they are
    /// rebuilt when a display is attached, detached or rearranged. The
    /// notification also comes for lesser changes, such as the Dock moving,
    /// which must not uncover the screen.
    @objc func screensChanged() {
        refreshModel()
        previewTimer?.invalidate()
        preview.hide()
        if manualBlackout != nil {
            // While still animating, the timer in `blackOutNow` finishes the job.
            if blackout.isBlackedOut, !blackout.covers(selectedOrMainScreens()) {
                blackout.hide()
                blackout.show(on: selectedOrMainScreens(), showClock: preferences.showClock)
            }
            updateStatus()
        } else {
            let screens = selectedScreensProvider()
            if !warning.covers(screens) { warning.hide() }
            if !blackout.covers(screens) { blackout.hide() }
            tick()
        }
    }

    /// Screen Recording may have been granted in System Settings meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) {
        refreshModel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stats.flush()
    }

    private func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let extendAction = UNNotificationAction(
            identifier: Self.extendPauseActionIdentifier,
            title: "Pause Again",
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
                NSLog("[Eyelid] notification authorization failed: \(error)")
            }
        }
    }

    func tick() {
        let date = now()
        if blackout.isBlackedOut, let lastTick {
            // Capped, so sleeping while blacked out doesn't count the night.
            stats.add(min(date.timeIntervalSince(lastTick), 2), at: date)
        }
        lastTick = date

        // Runs even with no display selected: the pause countdown in the
        // menu bar still has to move, and end.
        if isPaused, BlackoutPolicy.isPauseExpired(pauseExpiresAt: pauseExpiresAt, now: now()) {
            expirePause()
        }
        let selectedScreens = selectedScreensProvider()
        guard !selectedScreens.isEmpty else {
            if manualBlackout == nil {
                warning.hide()
                if blackout.isBlackedOut { endBlackout() }
            }
            updateStatus()
            return
        }

        idleClock.pollSecureInputFallback()

        updateExemption()
        if manualBlackout != nil {
            updateStatus()
            return
        }

        let idle = idleClock.idleInterval
        let threshold = idleThreshold
        let phase = BlackoutPolicy.phase(
            idleInterval: idle,
            threshold: threshold,
            warningLead: BlackoutPolicy.warningLead(forThreshold: threshold),
            isPaused: isPaused,
            isExempt: exemption != nil
        )

        switch phase {
        case .none:
            warning.cancel()
            if blackout.isBlackedOut { endBlackout() }
        case .warning(let remaining):
            if blackout.isBlackedOut { endBlackout() }
            // Lead is the time actually left, so the glow ramp and fade
            // still end on time if the warning starts mid-way (e.g. the
            // style was switched on, or a tick ran late).
            warning.show(on: selectedScreens, lead: remaining, style: warningStyle, animation: blackoutAnimation)
        case .blackout:
            if !blackout.isBlackedOut { blackout.show(on: selectedScreens, showClock: preferences.showClock) }
            // After the blackout is up, so there's no lit frame in between.
            warning.hide()
        }

        updateStatus()
    }

    private func updateExemption() {
        let keepAwakeApps = preferences.exemptVideo ? keepAwakeAppsProvider() : []
        if model.keepAwakeApps != keepAwakeApps { model.keepAwakeApps = keepAwakeApps }

        if micActiveProvider() {
            exemption = .microphone
        } else if let app = VideoExemption.blockingApp(in: keepAwakeApps, ignoring: preferences.videoIgnoredApps) {
            exemption = .app(app.name)
        } else {
            exemption = nil
        }

        let isExempt = exemption != nil
        guard isExempt != wasExempt else { return }
        if BlackoutPolicy.shouldResetIdleClockOnExemptionEnd(wasExempt: wasExempt, isExempt: isExempt) {
            idleClock.markInputNow()
        }
        NSLog("[Eyelid] exemption active: \(isExempt)")
        wasExempt = isExempt
    }

    /// Hides a blackout that has run and shows its time in the statistics.
    private func endBlackout() {
        blackout.hide()
        refreshStats()
    }

    private func refreshStats() {
        model.blackoutWeek = stats.week(endingAt: now())
        model.blackoutTotal = stats.total
    }

    // MARK: - Black out now

    func blackOutNow() {
        guard manualBlackout == nil, !blackout.isBlackedOut else { return }
        let screens = selectedOrMainScreens()
        guard !screens.isEmpty else { return }

        previewTimer?.invalidate()
        preview.hide()
        warning.hide()
        let animation = blackoutAnimation
        // The extra time lets the picture be captured before it is squeezed.
        let lead = animation.duration + (animation.needsScreenRecording ? 0.7 : 0)
        warning.show(on: screens, lead: lead, style: .off, animation: animation)
        let timer = Timer(timeInterval: lead, repeats: false) { [weak self] _ in
            guard let self, self.manualBlackout != nil else { return }
            // Looked up again: the displays may have changed during the animation.
            self.blackout.show(on: self.selectedOrMainScreens(), showClock: self.preferences.showClock)
            self.warning.hide()
            self.updateStatus()
        }
        RunLoop.main.add(timer, forMode: .common)
        manualBlackout = (now().addingTimeInterval(Self.manualInputGrace), timer)
    }

    /// Where "Black out now" and previews go: the selected displays, or else
    /// the main one.
    private func selectedOrMainScreens() -> [NSScreen] {
        let selected = selectedScreensProvider()
        return selected.isEmpty ? [NSScreen.main].compactMap { $0 } : selected
    }

    private func endManualBlackout() {
        manualBlackout?.timer?.invalidate()
        manualBlackout = nil
    }

    /// Everything that depends on the current state: menu bar icon, panel,
    /// settings, menu bar cover and static-area dimming.
    private func updateStatus() {
        let status = protectionStatus(exemption: exemption)
        if model.statusModel.status != status { model.statusModel.status = status }
        let isCountingDown = status.kind == .watching || status.kind == .warning
        updateStatusItem(
            headline: status.headline,
            untilBlackout: isCountingDown ? idleThreshold - idleClock.idleInterval : nil
        )

        let screens = selectedScreensProvider()
        menuBarCover.update(style: isPaused ? .off : preferences.menuBarCover, screens: screens)
        staticDimmer.update(
            preferences: preferences, screens: screens,
            isSuspended: isPaused || blackout.isBlackedOut || warning.isShowing || preview.isShowing
        )
    }

    /// Paused: greyed-out icon with the time until protection resumes. With no
    /// display selected the icon is greyed out too. Otherwise the plain icon,
    /// plus "0:42" in the last minute before blackout.
    private func updateStatusItem(headline: String, untilBlackout: TimeInterval?) {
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
        let isDimmed = isPaused || selectedScreensProvider().isEmpty
        isStatusDimmed = isDimmed
        guard let button = statusItem?.button else { return }
        if button.appearsDisabled != isDimmed {
            button.appearsDisabled = isDimmed
        }
        let label = "Eyelid: \(headline)"
        if button.toolTip != label {
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
    }

    static func formatCountdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    func protectionStatus(exemption: Exemption?) -> ProtectionStatus {
        if blackout.isBlackedOut {
            return ProtectionStatus(kind: .blackedOut, headline: "Blacked out", fractionLeft: nil)
        }
        if isPaused {
            guard let pauseExpiresAt else {
                return ProtectionStatus(kind: .paused, headline: "Paused", fractionLeft: nil)
            }
            let left = pauseExpiresAt.timeIntervalSince(now())
            return ProtectionStatus(
                kind: .paused, headline: "Paused — resumes in " + Self.formatCountdown(left),
                fractionLeft: min(1, max(0, left / pauseDuration))
            )
        }
        if selectedScreensProvider().isEmpty {
            return ProtectionStatus(kind: .noDisplay, headline: "No OLED display selected", fractionLeft: nil)
        }
        if let exemption {
            return ProtectionStatus(kind: exemption.statusKind, headline: exemption.headline, fractionLeft: nil)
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
        if let manualBlackout {
            guard now() >= manualBlackout.acceptsInputFrom else { return }
            endManualBlackout()
        }
        warning.cancel()
        if blackout.isBlackedOut { endBlackout() }
    }

    /// Escape key or menu item — always works, independent of the
    /// CGEventTap/Input Monitoring permission.
    @objc private func dismissBlackoutManually() {
        idleClock.markInputNow()
        endManualBlackout()
        warning.hide()
        endBlackout()
    }

    private func presentPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Input Monitoring Permission Needed"
        alert.informativeText =
            "Eyelid needs Input Monitoring access to detect real keyboard/mouse "
            + "activity (and ignore Amphetamine's synthetic cursor-jiggle). "
            + "Grant it in System Settings > Privacy & Security > Input Monitoring, "
            + "then relaunch Eyelid."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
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
        model.pause = { [weak self] in self?.pause(for: $0) }
        model.resume = { [weak self] in self?.resume() }
        model.updatePreferences = { [weak self] in self?.setPreferences($0) }
        model.requestScreenRecording = { [weak self] in self?.requestScreenRecording() }
        model.blackOutNow = { [weak self] in self?.blackOutNow() }
        model.toggleLaunchAtLogin = { [weak self] in
            self?.model.isLaunchAtLoginRefused = !LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled)
            self?.refreshModel()
        }
        model.openLoginItems = { LaunchAtLogin.openSystemSettings() }
        model.preview = { [weak self] in self?.showPreview(style: $0, animation: $1) }
        model.openSettings = { [weak self] in self?.settingsWindow.show($0) }
        model.checkForUpdates = { [weak self] in self?.updates.check() }
        model.toggleUpdateChecks = { [weak self] in
            guard let self else { return }
            self.updates.checksAutomatically.toggle()
            self.refreshUpdates()
        }
        model.quit = { NSApp.terminate(nil) }
    }

    private func refreshModel() {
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
        if model.launchAtLogin { model.isLaunchAtLoginRefused = false }
        model.preferences = preferences
        model.hasScreenRecording = ScreenCapture.isAllowed
        refreshStats()
    }

    private func refreshUpdates() {
        model.canUpdate = updates.isAvailable
        model.checksForUpdates = updates.checksAutomatically
        model.pendingUpdate = updates.pendingVersion
        statusItem?.button?.image = MenuBarIcon.make(hasUpdate: updates.pendingVersion != nil)
    }

    private func setPreferences(_ new: Preferences) {
        preferences = new
        new.save()
        updateHotKey()
        refreshModel()
        updateStatus()
    }

    private func updateHotKey() {
        guard preferences.blackoutShortcutEnabled else {
            hotKey.unregister()
            model.isShortcutUnavailable = false
            return
        }
        model.isShortcutUnavailable = !hotKey.register()
        if model.isShortcutUnavailable {
            NSLog("[Eyelid] could not register the blackout shortcut")
        }
    }

    /// macOS shows its own prompt only the first time; after that the switch
    /// has to be found in System Settings.
    private func requestScreenRecording() {
        ScreenCapture.request()
        if !ScreenCapture.isAllowed,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(url)
        }
        refreshModel()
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
        let screens = selectedOrMainScreens()
        preview.show(on: screens, lead: Self.previewLead, style: style, animation: animation)
        let timer = Timer(timeInterval: Self.previewLead + 0.6, repeats: false) { [weak self] _ in
            self?.preview.hide()
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
    }

    func pause(for length: TimeInterval) {
        if preferences.pauseLength != length {
            preferences.pauseLength = length
            preferences.save()
        }
        isPaused = true
        pauseExpiresAt = now().addingTimeInterval(length)
        endManualBlackout()
        warning.hide()
        blackout.hide()
        refreshModel()
        updateStatus()
    }

    func resume() {
        isPaused = false
        pauseExpiresAt = nil
        // Resuming shouldn't instantly re-blackout because idle time built
        // up while paused — give it a fresh idle window.
        idleClock.markInputNow()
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

    private static func postPauseExpiredNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Eyelid"
        content.body = "Pause expired — blackout protection has resumed."
        content.categoryIdentifier = pauseExpiredCategoryIdentifier
        let request = UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("[Eyelid] failed to deliver pause-expired notification: \(error)")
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
                guard let self else { return }
                self.pause(for: self.preferences.pauseLength)
            }
        }
        completionHandler()
    }
}
