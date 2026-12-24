import AppKit
import XCTest

@testable import OLEDGuard

final class BlackoutExtrasTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)

    override func setUp() {
        super.setUp()
        suiteName = "BlackoutExtrasTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        calendar.timeZone = TimeZone(identifier: "UTC")!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
        )
    }

    private func requireScreens() throws -> [NSScreen] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw XCTSkip("No screens available in this environment")
        }
        return screens
    }

    // MARK: BlackoutStats

    func testAddAccumulatesIntoTodayAndTotal() throws {
        let stats = BlackoutStats(defaults: defaults, calendar: calendar)
        let noon = try date(2026, 6, 10)

        stats.add(120, at: noon)
        stats.add(30, at: noon)

        XCTAssertEqual(stats.total, 150)
        XCTAssertEqual(stats.week(endingAt: noon).last?.seconds, 150)
    }

    func testIgnoresNonPositiveAmounts() throws {
        let stats = BlackoutStats(defaults: defaults, calendar: calendar)
        let noon = try date(2026, 6, 10)

        stats.add(0, at: noon)
        stats.add(-5, at: noon)

        XCTAssertEqual(stats.total, 0)
        XCTAssertEqual(stats.week(endingAt: noon).map(\.seconds), [0, 0, 0, 0, 0, 0, 0])
    }

    func testWeekHasSevenZeroFilledDaysOldestFirst() throws {
        let stats = BlackoutStats(defaults: defaults, calendar: calendar)
        let end = try date(2026, 6, 10)
        stats.add(90, at: try date(2026, 6, 7))
        stats.add(60, at: end)

        let week = stats.week(endingAt: end)

        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.map(\.seconds), [0, 0, 0, 90, 0, 0, 60])
        XCTAssertEqual(week.first?.day, calendar.startOfDay(for: try date(2026, 6, 4)))
        XCTAssertEqual(week.last?.day, calendar.startOfDay(for: end))
        XCTAssertEqual(week.map(\.day), week.map(\.day).sorted())
    }

    func testMidnightBoundarySplitsDays() throws {
        let stats = BlackoutStats(defaults: defaults, calendar: calendar)
        let lateNight = try date(2026, 6, 10, 23, 59)
        let justAfter = try date(2026, 6, 11, 0, 1)

        stats.add(10, at: lateNight)
        stats.add(20, at: justAfter)

        let week = stats.week(endingAt: justAfter)
        XCTAssertEqual(week[5].seconds, 10)
        XCTAssertEqual(week[6].seconds, 20)
    }

    func testPruneDropsDaysOlderThanThirtyDays() throws {
        let stats = BlackoutStats(defaults: defaults, calendar: calendar)
        let may1 = try date(2026, 5, 1)
        let may20 = try date(2026, 5, 20)
        let june10 = try date(2026, 6, 10)

        stats.add(100, at: may1)
        stats.add(7, at: may20)
        stats.add(5, at: june10)
        stats.flush()

        let reloaded = BlackoutStats(defaults: defaults, calendar: calendar)
        XCTAssertEqual(reloaded.week(endingAt: may1).last?.seconds, 0)
        XCTAssertEqual(reloaded.week(endingAt: may20).last?.seconds, 7)
        XCTAssertEqual(reloaded.total, 112)
    }

    func testReloadAfterFlushRestoresTotalAndDays() throws {
        let stats = BlackoutStats(defaults: defaults, calendar: calendar)
        let june10 = try date(2026, 6, 10)
        stats.add(120, at: june10)
        stats.flush()

        let reloaded = BlackoutStats(defaults: defaults, calendar: calendar)

        XCTAssertEqual(reloaded.total, 120)
        XCTAssertEqual(reloaded.week(endingAt: june10).last?.seconds, 120)
    }

    // MARK: DriftingClockLayer

    func testClockPositionStaysOnScreen() {
        let screen = CGSize(width: 1920, height: 1080)
        let size = CGSize(width: 200, height: 80)

        let low = DriftingClockLayer.position(for: size, in: screen, random: { $0.lowerBound })
        let high = DriftingClockLayer.position(for: size, in: screen, random: { $0.upperBound })

        XCTAssertGreaterThanOrEqual(low.x - size.width / 2, 0)
        XCTAssertGreaterThanOrEqual(low.y - size.height / 2, 0)
        XCTAssertLessThanOrEqual(high.x + size.width / 2, screen.width)
        XCTAssertLessThanOrEqual(high.y + size.height / 2, screen.height)
    }

    func testOversizedClockIsCentred() {
        let screen = CGSize(width: 1920, height: 1080)
        let size = CGSize(width: 2400, height: 1500)

        let low = DriftingClockLayer.position(for: size, in: screen, random: { $0.lowerBound })
        let high = DriftingClockLayer.position(for: size, in: screen, random: { $0.upperBound })

        XCTAssertEqual(low, CGPoint(x: 960, y: 540))
        XCTAssertEqual(high, CGPoint(x: 960, y: 540))
    }

    // MARK: BlackoutController with clock

    func testControllerWithShowClockShowsAndHidesClocks() throws {
        let screens = try requireScreens()
        let controller = BlackoutController(hasInputMonitoringAccess: { true })

        controller.show(on: screens, showClock: true)

        XCTAssertEqual(controller.clockCount, screens.count)

        controller.hide()

        XCTAssertEqual(controller.clockCount, 0)
    }

    func testControllerWithoutShowClockAddsNoClocks() throws {
        let screens = try requireScreens()
        let controller = BlackoutController(hasInputMonitoringAccess: { true })

        controller.show(on: screens)

        XCTAssertEqual(controller.clockCount, 0)

        controller.hide()
    }

    // MARK: Preferences

    func testPreferencesRoundTrip() {
        var preferences = Preferences()
        preferences.showClock = true
        preferences.pauseLength = 15 * 60
        preferences.menuBarCover = .black
        preferences.dimStaticAreas = true
        preferences.staticDimExcludedApps = ["com.example.app"]

        preferences.save(to: defaults)

        XCTAssertEqual(Preferences.load(from: defaults), preferences)
    }

    func testPreferencesDecodeFromEmptyObjectEqualsDefaults() throws {
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))

        XCTAssertEqual(decoded, Preferences())
    }
}
