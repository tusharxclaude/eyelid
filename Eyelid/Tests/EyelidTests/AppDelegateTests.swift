import AppKit
import XCTest

@testable import Eyelid

/// A settable stand-in for wall-clock time, so tests can simulate elapsed
/// idle time and pause-expiry deadlines deterministically.
private final class TestClock {
    var current: Date

    init(_ date: Date = Date()) { current = date }

    func now() -> Date { current }

    func advance(by seconds: TimeInterval) {
        current = current.addingTimeInterval(seconds)
    }
}

final class AppDelegateTests: XCTestCase {
    // AppDelegate's threshold/pause state lives in UserDefaults.standard
    // under these keys (mirroring the private constants in AppDelegate.swift
    // — same convention DisplayPrefsTests uses for DisplayPrefs' key).
    private let thresholdKey = "com.oledguard.idleThresholdSeconds"
    private let pausedKey = "com.oledguard.isPaused"
    private let pauseExpiresAtKey = "com.oledguard.pauseExpiresAt"
    private let warningStyleKey = WarningStyle.defaultsKey
    private let animationKey = BlackoutAnimation.defaultsKey

    private var savedValues: [String: Any?] = [:]
    /// Keeps test blackouts out of the real statistics.
    private let statsDefaults = UserDefaults(suiteName: "com.oledguard.tests.appdelegate")!

    override func setUp() {
        super.setUp()
        for key in [thresholdKey, pausedKey, pauseExpiresAtKey, warningStyleKey, animationKey] {
            savedValues[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        statsDefaults.removePersistentDomain(forName: "com.oledguard.tests.appdelegate")
        for key in [thresholdKey, pausedKey, pauseExpiresAtKey, warningStyleKey, animationKey] {
            if let value = savedValues[key] ?? nil {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func requireScreens() throws -> [NSScreen] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw XCTSkip("No screens available in this environment")
        }
        return screens
    }

    private func makeDelegate(
        clock: TestClock,
        micActive: @escaping () -> Bool,
        screens: [NSScreen],
        idleClock: IdleClock? = nil,
        warning: WarningController = WarningController(),
        keepAwakeApps: @escaping () -> [AppItem] = { [] },
        screensProvider: (() -> [NSScreen])? = nil
    ) -> AppDelegate {
        AppDelegate(
            idleClock: idleClock ?? IdleClock(now: clock.now),
            blackout: BlackoutController(),
            warning: warning,
            micActiveProvider: micActive,
            keepAwakeAppsProvider: keepAwakeApps,
            selectedScreensProvider: screensProvider ?? { screens },
            preferences: Preferences(),
            stats: BlackoutStats(defaults: statsDefaults),
            now: clock.now,
            pauseExpiredNotifier: {}  // avoid touching UNUserNotificationCenter in tests
        )
    }

    func testTickDoesNothingWhenNoDisplaysSelected() {
        let clock = TestClock()
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: [])

        delegate.tick()

        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testTickBlacksOutAfterIdleThresholdWithoutMeeting() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens)

        clock.advance(by: 5)
        delegate.tick()

        XCTAssertTrue(delegate.isBlackedOut)
    }

    func testTickStaysLitWhenMicActiveDespiteIdleTime() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        let delegate = makeDelegate(clock: clock, micActive: { true }, screens: screens)

        clock.advance(by: 100)
        delegate.tick()

        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testTickResetsIdleClockExactlyWhenMeetingEndsSoLongMeetingDoesNotInstantlyBlackOut() throws {
        // Regression case for the AppDelegate.swift:98-107 wiring: idle time
        // that accumulated *during* a long meeting shouldn't count once the
        // meeting ends — the idle clock should get a fresh window instead of
        // instantly blacking out on the tick right after the call ends.
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        var micActive = true
        let delegate = makeDelegate(clock: clock, micActive: { micActive }, screens: screens)

        delegate.tick()  // establishes lastKnownMicActive = true, no blackout (mic active)
        clock.advance(by: 1000)  // long meeting; idle clock never touched during it
        micActive = false
        delegate.tick()  // meeting ends this tick

        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testTickAppliesPauseExpiryBeforeBlackoutCheckInTheSameTick() throws {
        // Regression case for AppDelegate.swift:94-96: pause expiry and the
        // blackout check happen in the same tick. Expiry gives the idle
        // clock a fresh window (same as manually resuming), so idle time
        // accrued *before* expiry shouldn't cause an immediate blackout.
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        UserDefaults.standard.set(true, forKey: pausedKey)
        UserDefaults.standard.set(clock.now(), forKey: pauseExpiresAtKey)
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens)

        clock.advance(by: 10)  // idle for 10s, well past the 5s threshold
        delegate.tick()  // pause is already expired as of `now()`

        XCTAssertFalse(UserDefaults.standard.bool(forKey: pausedKey))
        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testTickHidesBlackoutOnceRealInputArrives() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        let idleClock = IdleClock(now: clock.now)
        let delegate = AppDelegate(
            idleClock: idleClock,
            blackout: BlackoutController(),
            micActiveProvider: { false },
            keepAwakeAppsProvider: { [] },
            selectedScreensProvider: { screens },
            preferences: Preferences(),
            stats: BlackoutStats(defaults: statsDefaults),
            now: clock.now,
            pauseExpiredNotifier: {}
        )

        clock.advance(by: 5)
        delegate.tick()
        XCTAssertTrue(delegate.isBlackedOut)

        idleClock.markInputNow()
        delegate.tick()

        XCTAssertFalse(delegate.isBlackedOut)
    }

    // MARK: - Video exemption

    func testAppKeepingDisplayAwakeHoldsOffBlackoutUntilItStops() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        var apps = [AppItem(id: "com.apple.Safari", name: "Safari")]
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens, keepAwakeApps: { apps })

        delegate.tick()
        clock.advance(by: 100)
        delegate.tick()
        XCTAssertFalse(delegate.isBlackedOut)

        apps = []
        delegate.tick()
        XCTAssertFalse(delegate.isBlackedOut, "a finished film should give a fresh idle window")

        clock.advance(by: 5)
        delegate.tick()
        XCTAssertTrue(delegate.isBlackedOut)
    }

    func testKeepAwakeUtilityDoesNotHoldOffBlackout() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        let amphetamine = AppItem(id: "com.if.Amphetamine", name: "Amphetamine")
        let delegate = makeDelegate(
            clock: clock, micActive: { false }, screens: screens, keepAwakeApps: { [amphetamine] }
        )

        clock.advance(by: 5)
        delegate.tick()

        XCTAssertTrue(delegate.isBlackedOut)
    }

    // MARK: - Black out now

    func testBlackOutNowIsNotUndoneByTheIdleClock() throws {
        let screens = try requireScreens()
        UserDefaults.standard.set(BlackoutAnimation.none.rawValue, forKey: animationKey)
        let delegate = makeDelegate(clock: TestClock(), micActive: { true }, screens: screens)

        delegate.blackOutNow()
        let shown = expectation(description: "blackout shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { shown.fulfill() }
        wait(for: [shown], timeout: 2)
        XCTAssertTrue(delegate.isBlackedOut)

        delegate.tick()
        XCTAssertTrue(delegate.isBlackedOut)

        delegate.pause(for: 60)
        XCTAssertFalse(delegate.isBlackedOut)
    }

    // MARK: - Pre-blackout warning

    func testWarningStartsInLastTenSecondsOfOneMinuteThresholdAndBlackoutReplacesIt() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
        let warning = WarningController()
        defer { warning.hide() }
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens, warning: warning)

        clock.advance(by: 49)
        delegate.tick()
        XCTAssertFalse(delegate.isWarning)
        XCTAssertFalse(delegate.isBlackedOut)

        clock.advance(by: 1)
        delegate.tick()
        XCTAssertTrue(delegate.isWarning)
        XCTAssertFalse(delegate.isBlackedOut)

        clock.advance(by: 10)
        delegate.tick()
        XCTAssertTrue(delegate.isBlackedOut)
        XCTAssertFalse(delegate.isWarning)
    }

    func testRealInputDuringWarningCancelsWarningAndBlackout() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
        let idleClock = IdleClock(now: clock.now)
        let warning = WarningController()
        defer { warning.hide() }
        let delegate = makeDelegate(
            clock: clock, micActive: { false }, screens: screens, idleClock: idleClock, warning: warning
        )

        clock.advance(by: 55)
        delegate.tick()
        XCTAssertTrue(delegate.isWarning)

        idleClock.markInputNow()
        delegate.tick()

        XCTAssertFalse(delegate.isWarning)
        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testNoWarningWhenMicActiveInWarningWindow() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
        let warning = WarningController()
        defer { warning.hide() }
        let delegate = makeDelegate(clock: clock, micActive: { true }, screens: screens, warning: warning)

        clock.advance(by: 55)
        delegate.tick()

        XCTAssertFalse(delegate.isWarning)
        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testNoWarningWhenPausedInWarningWindow() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
        UserDefaults.standard.set(true, forKey: pausedKey)
        let warning = WarningController()
        defer { warning.hide() }
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens, warning: warning)

        clock.advance(by: 55)
        delegate.tick()

        XCTAssertFalse(delegate.isWarning)
        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testWarningAndAnimationOffShowNothingButStillBlackOut() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
        UserDefaults.standard.set(WarningStyle.off.rawValue, forKey: warningStyleKey)
        UserDefaults.standard.set(BlackoutAnimation.none.rawValue, forKey: animationKey)
        let warning = WarningController()
        defer { warning.hide() }
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens, warning: warning)

        clock.advance(by: 55)
        delegate.tick()
        XCTAssertFalse(delegate.isWarning)
        XCTAssertEqual(warning.windowCount, 0)
        XCTAssertFalse(delegate.isBlackedOut)

        clock.advance(by: 5)
        delegate.tick()
        XCTAssertTrue(delegate.isBlackedOut)
        XCTAssertFalse(delegate.isWarning)
    }

    // MARK: - Menu bar countdown

    func testStatusTitleIsPlainOutsideLastMinute() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens)  // 5 min default

        delegate.tick()

        XCTAssertEqual(delegate.statusTitle, "")
    }

    func testStatusTitleShowsCountdownInLastMinuteAndClearsWhenMicActive() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
        var micActive = false
        let warning = WarningController()
        defer { warning.hide() }
        let delegate = makeDelegate(clock: clock, micActive: { micActive }, screens: screens, warning: warning)

        clock.advance(by: 18)
        delegate.tick()
        XCTAssertEqual(delegate.statusTitle, "0:42")

        micActive = true
        delegate.tick()
        XCTAssertEqual(delegate.statusTitle, "")
    }

    func testFormatCountdown() {
        XCTAssertEqual(AppDelegate.formatCountdown(0), "0:00")
        XCTAssertEqual(AppDelegate.formatCountdown(0.2), "0:01")
        XCTAssertEqual(AppDelegate.formatCountdown(59), "0:59")
        XCTAssertEqual(AppDelegate.formatCountdown(60), "1:00")
        XCTAssertEqual(AppDelegate.formatCountdown(192), "3:12")
    }

    // MARK: - Paused menu bar icon

    func testPausingDimsIconAndCountsDownToResume() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens)
        XCTAssertFalse(delegate.isStatusDimmed)

        delegate.pause(for: 30 * 60)
        XCTAssertTrue(delegate.isStatusDimmed)
        XCTAssertEqual(delegate.statusTitle, "30:00")
        XCTAssertEqual(delegate.protectionStatus(exemption: nil).headline, "Paused — resumes in 30:00")

        clock.advance(by: 48)
        delegate.tick()
        XCTAssertEqual(delegate.statusTitle, "29:12")

        delegate.resume()
        XCTAssertFalse(delegate.isStatusDimmed)
        XCTAssertEqual(delegate.statusTitle, "")
    }

    func testPauseCountsDownAndExpiresWithNoDisplaySelected() {
        let clock = TestClock()
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: [])
        delegate.pause(for: 30 * 60)

        clock.advance(by: 60)
        delegate.tick()
        XCTAssertEqual(delegate.statusTitle, "29:00")

        clock.advance(by: 29 * 60)
        delegate.tick()
        XCTAssertFalse(UserDefaults.standard.bool(forKey: pausedKey))
        XCTAssertTrue(delegate.isStatusDimmed, "still greyed out: no display is selected")
        XCTAssertEqual(delegate.statusTitle, "")
    }

    func testIconIsDimmedWhileNoDisplayIsSelected() throws {
        var screens: [NSScreen] = []
        let delegate = makeDelegate(
            clock: TestClock(), micActive: { false }, screens: [], screensProvider: { screens }
        )

        delegate.tick()
        XCTAssertTrue(delegate.isStatusDimmed)

        screens = try requireScreens()
        delegate.tick()
        XCTAssertFalse(delegate.isStatusDimmed)
    }

    // MARK: - Display changes

    func testDeselectingEveryDisplayEndsWarningAndBlackout() throws {
        let all = try requireScreens()
        for idle in [55.0, 60.0] {
            var screens = all
            let clock = TestClock()
            UserDefaults.standard.set(TimeInterval(60), forKey: thresholdKey)
            let warning = WarningController()
            defer { warning.hide() }
            let delegate = makeDelegate(
                clock: clock, micActive: { false }, screens: all, warning: warning,
                screensProvider: { screens }
            )
            clock.advance(by: idle)
            delegate.tick()
            XCTAssertTrue(delegate.isWarning || delegate.isBlackedOut)

            screens = []
            delegate.tick()
            XCTAssertFalse(delegate.isWarning)
            XCTAssertFalse(delegate.isBlackedOut)
        }
    }

    func testScreenChangeRebuildsBlackoutWithoutResettingIdleTime() throws {
        let all = try requireScreens()
        var screens = all
        let clock = TestClock()
        UserDefaults.standard.set(TimeInterval(5), forKey: thresholdKey)
        let delegate = makeDelegate(
            clock: clock, micActive: { false }, screens: all, screensProvider: { screens }
        )
        clock.advance(by: 5)
        delegate.tick()
        XCTAssertTrue(delegate.isBlackedOut)

        delegate.screensChanged()
        XCTAssertTrue(delegate.isBlackedOut)

        screens = []
        delegate.screensChanged()
        XCTAssertFalse(delegate.isBlackedOut)
    }

    func testScreenChangeKeepsManualBlackoutUp() throws {
        let screens = try requireScreens()
        UserDefaults.standard.set(BlackoutAnimation.none.rawValue, forKey: animationKey)
        let delegate = makeDelegate(clock: TestClock(), micActive: { false }, screens: screens)

        delegate.blackOutNow()
        let shown = expectation(description: "blackout shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { shown.fulfill() }
        wait(for: [shown], timeout: 2)

        delegate.screensChanged()
        XCTAssertTrue(delegate.isBlackedOut)

        delegate.pause(for: Preferences().pauseLength)  // takes the overlay down
    }

    // MARK: - Status headline

    func testStatusHeadlineWhenPaused() throws {
        let screens = try requireScreens()
        UserDefaults.standard.set(true, forKey: pausedKey)
        let delegate = makeDelegate(clock: TestClock(), micActive: { false }, screens: screens)

        XCTAssertEqual(delegate.protectionStatus(exemption: nil).headline, "Paused")
    }

    func testStatusHeadlineWhenMicActive() throws {
        let screens = try requireScreens()
        let delegate = makeDelegate(clock: TestClock(), micActive: { true }, screens: screens)

        XCTAssertEqual(delegate.protectionStatus(exemption: .microphone).headline, "Exempt — mic active")
    }

    func testStatusKindTellsMicAndAppExemptionsApart() throws {
        let screens = try requireScreens()
        let delegate = makeDelegate(clock: TestClock(), micActive: { false }, screens: screens)

        XCTAssertEqual(delegate.protectionStatus(exemption: .microphone).kind, .exempt)
        XCTAssertEqual(delegate.protectionStatus(exemption: .app("Safari")).kind, .exemptByApp)
    }

    func testStatusHeadlineShowsBlackoutCountdown() throws {
        let screens = try requireScreens()
        let clock = TestClock()
        let delegate = makeDelegate(clock: clock, micActive: { false }, screens: screens)  // 5 min default

        XCTAssertEqual(delegate.protectionStatus(exemption: nil).headline, "Blackout in 5:00")
        clock.advance(by: 108)
        XCTAssertEqual(delegate.protectionStatus(exemption: nil).headline, "Blackout in 3:12")
        XCTAssertEqual(delegate.protectionStatus(exemption: nil).fractionLeft ?? 0, 0.64, accuracy: 0.001)
    }
}
