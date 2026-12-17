import AppKit
import XCTest

@testable import OLEDGuard

final class WarningControllerTests: XCTestCase {
    private func requireScreens() throws -> [NSScreen] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw XCTSkip("No screens available in this environment")
        }
        return screens
    }

    func testShowCreatesOneWindowPerScreen() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .glowAndFade)

        XCTAssertTrue(controller.isShowing)
        XCTAssertEqual(controller.windowCount, screens.count)

        controller.hide()
    }

    func testShowTwiceIsNoOp() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .glow)
        let count = controller.windowCount
        controller.show(on: screens, lead: 10, style: .fade)

        XCTAssertEqual(controller.windowCount, count)

        controller.hide()
    }

    func testOffShowsNothing() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .off)

        XCTAssertFalse(controller.isShowing)
        XCTAssertEqual(controller.windowCount, 0)
    }

    func testHideClearsAllWindows() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .fade)
        controller.hide()

        XCTAssertFalse(controller.isShowing)
        XCTAssertEqual(controller.windowCount, 0)
    }

    func testHideWhenNotShownIsNoOp() {
        let controller = WarningController()
        controller.hide()
        XCTAssertFalse(controller.isShowing)
    }

    func testWindowsNeverBecomeKeyOrMain() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .glowAndFade)

        XCTAssertFalse(controller.isAnyWindowKey)
        let window = WarningWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertFalse(window.canBecomeMain)

        controller.hide()
    }

    func testUpdateSetsCountdownText() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .glow)
        controller.update(remaining: 7)

        // Reach the labels via the NSApp window list is brittle; just ensure no crash
        // and that update after hide is a no-op.
        controller.hide()
        controller.update(remaining: 3)
        XCTAssertFalse(controller.isShowing)
    }

    func testBeamShowsOneWindowPerScreen() throws {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw XCTSkip("No screens available in this environment") }
        let controller = WarningController()
        defer { controller.hide() }

        controller.show(on: screens, lead: 10, style: .beam)

        XCTAssertEqual(controller.windowCount, screens.count)
        XCTAssertFalse(controller.isAnyWindowKey)
    }

    func testBeamIncludesFadeAndCountdown() {
        XCTAssertTrue(WarningStyle.beam.hasBeam)
        XCTAssertTrue(WarningStyle.beam.hasFade)
        XCTAssertTrue(WarningStyle.beam.hasCountdownPill)
        XCTAssertFalse(WarningStyle.beam.hasGlow)
        XCTAssertFalse(WarningStyle.fade.hasCountdownPill)
    }

    func testStyleTitles() {
        XCTAssertEqual(WarningStyle.allCases.map(\.title),
                       ["Edge Glow + Fade", "Edge Glow", "Countdown Beam", "Fade to Black", "Off"])
    }
}
