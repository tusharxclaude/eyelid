import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuDelegate {
    private let idleClock: IdleClock
    private let blackout: BlackoutController
    private let warning: WarningController
    /// Top line of the menu ("Blackout in 3:12", "Exempt — mic active"),
    /// refreshed when the menu opens and on every tick while it is open.
    private var statusLineItem: NSMenuItem?
    private var isMenuOpen = false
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
    private static let availableThresholds: [TimeInterval] = [60, 300, 600, 1800]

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
        statusItem = item

        rebuildMenu()
        updateStatusItem()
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
            self, selector: #selector(rebuildMenu),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        // Common modes, so the countdowns keep running while the menu is open.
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
        defer {
            if isMenuOpen { statusLineItem?.title = statusLineText() }
        }

        let selectedScreens = selectedScreensProvider()
        guard !selectedScreens.isEmpty else {
            updateStatusItem()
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

        updateStatusItem(untilBlackout: micActive ? nil : threshold - idle)
    }

    /// Paused: greyed-out icon with the time until protection resumes.
    /// Otherwise the plain icon, plus "0:42" in the last minute before
    /// blackout.
    private func updateStatusItem(untilBlackout: TimeInterval? = nil) {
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

    /// What the top line of the menu says right now.
    func statusLineText() -> String {
        if isPaused {
            guard let pauseExpiresAt else { return "Paused" }
            return "Paused — resumes in " + Self.formatCountdown(pauseExpiresAt.timeIntervalSince(now()))
        }
        if selectedScreensProvider().isEmpty { return "No OLED display selected" }
        if micActiveProvider() { return "Exempt — mic active" }
        if blackout.isBlackedOut { return "Blacked out" }
        let remaining = idleThreshold - idleClock.idleInterval
        return "Blackout in " + Self.formatCountdown(remaining)
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        statusLineItem?.title = statusLineText()
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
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

    /// Also re-run on `NSApplication.didChangeScreenParametersNotification`
    /// (see `applicationDidFinishLaunching`) so a display attached/detached
    /// after launch shows up in "OLED Displays" without a relaunch.
    @objc private func rebuildMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let statusLine = NSMenuItem(title: statusLineText(), action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        statusLineItem = statusLine
        menu.addItem(.separator())

        menu.addItem(withTitle: "OLED Displays", action: nil, keyEquivalent: "").isEnabled = false
        for screen in NSScreen.screens {
            let name = screen.localizedName
            let menuItem = NSMenuItem(
                title: name, action: #selector(toggleDisplay(_:)), keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.state = DisplayPrefs.isSelected(screen) ? .on : .off
            menuItem.representedObject = screen
            menu.addItem(menuItem)
        }

        menu.addItem(.separator())
        menu.addItem(withTitle: "Blackout After", action: nil, keyEquivalent: "").isEnabled = false
        for threshold in Self.availableThresholds {
            let minutes = Int(threshold / 60)
            let menuItem = NSMenuItem(
                title: "\(minutes) min", action: #selector(setThreshold(_:)), keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.state = idleThreshold == threshold ? .on : .off
            menuItem.representedObject = threshold
            menu.addItem(menuItem)
        }

        menu.addItem(.separator())
        menu.addItem(
            submenuItem(
                title: "Warning Before Blackout", action: #selector(setWarningStyle(_:)),
                choices: WarningStyle.allCases.map { ($0.title, $0.rawValue) }, selected: warningStyle.rawValue
            )
        )
        menu.addItem(
            submenuItem(
                title: "Blackout Animation", action: #selector(setBlackoutAnimation(_:)),
                choices: BlackoutAnimation.allCases.map { ($0.title, $0.rawValue) },
                selected: blackoutAnimation.rawValue
            )
        )
        // With both off there is nothing to preview; no action greys it out.
        let hasPreview = warningStyle != .off || blackoutAnimation != .none
        let previewItem = NSMenuItem(
            title: "Preview Blackout", action: hasPreview ? #selector(showPreview) : nil, keyEquivalent: ""
        )
        previewItem.target = self
        menu.addItem(previewItem)

        menu.addItem(.separator())
        let launchItem = NSMenuItem(
            title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: ""
        )
        launchItem.target = self
        launchItem.state = LaunchAtLogin.isEnabled ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())
        let pauseItem = NSMenuItem(
            title: isPaused ? "Resume Blackout Now" : "Pause Blackout for 30 min",
            action: #selector(togglePaused), keyEquivalent: ""
        )
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit OLED Guard", action: #selector(quit), keyEquivalent: "q")
            .target = self

        statusItem?.menu = menu
    }

    private func submenuItem(
        title: String, action: Selector, choices: [(title: String, rawValue: String)], selected: String
    ) -> NSMenuItem {
        let submenu = NSMenu()
        for choice in choices {
            let item = NSMenuItem(title: choice.title, action: action, keyEquivalent: "")
            item.target = self
            item.state = choice.rawValue == selected ? .on : .off
            item.representedObject = choice.rawValue
            submenu.addItem(item)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func toggleDisplay(_ sender: NSMenuItem) {
        guard let screen = sender.representedObject as? NSScreen else { return }
        DisplayPrefs.toggle(screen)
        // Defensive: this menu click is itself real HID input the event
        // tap already saw, but an AX-driven click (e.g. scripted via
        // System Events) wouldn't register with the tap's hardware-source
        // filter, so a display newly opted in wouldn't get a fresh window.
        idleClock.markInputNow()
        rebuildMenu()
    }

    @objc private func setThreshold(_ sender: NSMenuItem) {
        guard let threshold = sender.representedObject as? TimeInterval else { return }
        idleThreshold = threshold
        rebuildMenu()
    }

    @objc private func setWarningStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
            let style = WarningStyle(rawValue: raw)
        else { return }
        // Pin the animation first: while none is stored, it is derived from
        // the stored style (see `BlackoutAnimation.resolve`) and would change.
        let animation = blackoutAnimation
        blackoutAnimation = animation
        warningStyle = style
        // A warning already on screen keeps its old look otherwise.
        warning.hide()
        rebuildMenu()
    }

    @objc private func setBlackoutAnimation(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
            let animation = BlackoutAnimation(rawValue: raw)
        else { return }
        blackoutAnimation = animation
        warning.hide()
        rebuildMenu()
    }

    /// Plays the current warning and animation on the selected displays (or
    /// the main one), shortened. Real input doesn't cancel it: the mouse is
    /// still moving from the click that started it.
    @objc private func showPreview() {
        previewTimer?.invalidate()
        preview.hide()
        let selected = selectedScreensProvider()
        let screens = selected.isEmpty ? [NSScreen.main].compactMap { $0 } : selected
        preview.show(on: screens, lead: Self.previewLead, style: warningStyle, animation: blackoutAnimation)
        let timer = Timer(timeInterval: Self.previewLead + 0.6, repeats: false) { [weak self] _ in
            self?.preview.hide()
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled)
        rebuildMenu()
    }

    @objc func togglePaused() {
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
        updateStatusItem()
        rebuildMenu()
    }

    /// Fires from `tick()` once `pauseExpiresAt` has passed — not a user
    /// action, so unlike the other toggles it has to rebuild the menu
    /// itself to keep the pause item from going stale.
    private func expirePause() {
        isPaused = false
        pauseExpiresAt = nil
        idleClock.markInputNow()
        pauseExpiredNotifier()
        rebuildMenu()
    }

    private func extendPause() {
        isPaused = true
        pauseExpiresAt = now().addingTimeInterval(Self.pauseDuration)
        warning.hide()
        blackout.hide()
        updateStatusItem()
        rebuildMenu()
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

    @objc private func quit() {
        NSApp.terminate(nil)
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
