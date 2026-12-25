import AppKit
import XCTest

@testable import Eyelid

final class VideoExemptionTests: XCTestCase {
    private func assertion(_ type: String, level: Int = 255, process: String? = nil) -> [String: Any] {
        var entry: [String: Any] = ["AssertType": type, "AssertLevel": NSNumber(value: level)]
        entry["Process Name"] = process
        return entry
    }

    private func apps(_ assertions: [Int32: [[String: Any]]], known: [Int32: AppItem] = [:]) -> [AppItem] {
        VideoExemption.apps(from: assertions, ownPID: 1) { pid, name in
            known[pid] ?? name.map { AppItem(id: $0, name: $0) }
        }
    }

    func testCountsOnlyActiveDisplayAssertions() {
        let found = apps([
            10: [assertion("PreventUserIdleDisplaySleep", process: "a")],
            11: [assertion("NoDisplaySleepAssertion", process: "b")],
            12: [assertion("PreventUserIdleSystemSleep", process: "c")],
            13: [assertion("PreventUserIdleDisplaySleep", level: 0, process: "d")],
        ])
        XCTAssertEqual(found.map(\.id), ["a", "b"])
    }

    func testSkipsOwnProcessAndSystemDaemons() {
        let display = "PreventUserIdleDisplaySleep"
        let found = apps([
            1: [assertion(display, process: "Eyelid")],
            2: [assertion(display, process: "coreaudiod")],
            3: [assertion(display, process: "powerd")],
            4: [assertion(display, process: "WindowServer")],
        ])
        XCTAssertEqual(found, [])
    }

    func testHelpersFoldIntoTheirAppAndSortByName() {
        let entry = [assertion("NoDisplaySleepAssertion")]
        let found = apps([10: entry, 11: entry, 12: entry], known: [
            10: AppItem(id: "com.google.Chrome.helper.Renderer", name: "Google Chrome Helper (Renderer)"),
            11: AppItem(id: "com.google.Chrome", name: "Google Chrome"),
            12: AppItem(id: "com.apple.TV", name: "Apple TV"),
        ])
        XCTAssertEqual(found, [
            AppItem(id: "com.apple.TV", name: "Apple TV"),
            AppItem(id: "com.google.Chrome", name: "Google Chrome"),
        ])
    }

    func testBlockingAppIgnoresCase() {
        let apps = [AppItem(id: "caffeinate", name: "caffeinate"), AppItem(id: "com.apple.TV", name: "TV")]
        XCTAssertEqual(VideoExemption.blockingApp(in: apps, ignoring: ["Caffeinate"])?.id, "com.apple.TV")
        XCTAssertNil(VideoExemption.blockingApp(in: apps, ignoring: ["CAFFEINATE", "com.apple.tv"]))
    }
}

final class MenuBarCoverControllerTests: XCTestCase {
    private let frame = NSRect(x: 100, y: 0, width: 1000, height: 800)

    private func requireScreens() throws -> [NSScreen] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw XCTSkip("No screens available in this environment") }
        return screens
    }

    /// A strip on every screen, whatever this machine's menu bar is doing.
    private func makeController() -> MenuBarCoverController {
        MenuBarCoverController(
            strips: { screens in
                var result: [CGDirectDisplayID: NSRect] = [:]
                for screen in screens {
                    guard let id = screen.displayID else { continue }
                    result[id] = NSRect(x: screen.frame.minX, y: screen.frame.maxY - 24,
                                        width: screen.frame.width, height: 24)
                }
                return result
            },
            pointer: { NSPoint(x: -100_000, y: -100_000) }
        )
    }

    func testStripSitsAtTheTopOfTheScreen() {
        let visible = NSRect(x: 100, y: 70, width: 1000, height: 705)
        XCTAssertEqual(
            MenuBarCoverController.strip(frame: frame, visibleFrame: visible),
            NSRect(x: 100, y: 775, width: 1000, height: 25)
        )
    }

    func testNoStripWhenNoRoomIsReserved() {
        XCTAssertNil(MenuBarCoverController.strip(frame: frame, visibleFrame: frame))
    }

    func testPointerAtTheTopEdgeIsInTheStrip() {
        let strip = NSRect(x: 100, y: 776, width: 1000, height: 24)
        XCTAssertTrue(MenuBarCoverController.isPointer(NSPoint(x: 500, y: 800), in: strip))
        XCTAssertTrue(MenuBarCoverController.isPointer(NSPoint(x: 100, y: 776), in: strip))
        XCTAssertFalse(MenuBarCoverController.isPointer(NSPoint(x: 500, y: 775), in: strip))
        XCTAssertFalse(MenuBarCoverController.isPointer(NSPoint(x: 1100, y: 790), in: strip))
    }

    func testBarPresence() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
        func height(y: CGFloat, alpha: Double) -> CGFloat? {
            let bar = MenuBarCoverController.BarWindow(
                bounds: CGRect(x: 0, y: y, width: 1000, height: 24), alpha: alpha
            )
            return MenuBarCoverController.showingBarHeight(on: display, barWindows: [bar])
        }
        XCTAssertEqual(height(y: 0, alpha: 1), 24)
        XCTAssertEqual(height(y: 0, alpha: 0), 0)
        XCTAssertEqual(height(y: -24, alpha: 1), 0)
        XCTAssertNil(height(y: 800, alpha: 1))
        XCTAssertNil(MenuBarCoverController.showingBarHeight(on: display, barWindows: []))
    }

    /// The bar was on screen while `visibleFrame` in the running app still
    /// equalled the whole screen, so nothing was covered.
    func testCoversShowingBarWhenVisibleFrameIsStale() {
        let screen = NSRect(x: 0, y: 0, width: 3440, height: 1440)
        let reserved = NSRect(x: 0, y: 0, width: 3440, height: 1410)
        let expected = NSRect(x: 0, y: 1410, width: 3440, height: 30)
        func strip(visible: NSRect, alpha: Double?) -> NSRect? {
            let bars = alpha.map {
                [MenuBarCoverController.BarWindow(bounds: CGRect(x: 0, y: 0, width: 3440, height: 30), alpha: $0)]
            }
            return MenuBarCoverController.strip(
                frame: screen, visibleFrame: visible, display: screen, barWindows: bars ?? []
            )
        }
        XCTAssertEqual(strip(visible: screen, alpha: 1), expected)
        XCTAssertEqual(strip(visible: reserved, alpha: 1), expected)
        XCTAssertNil(strip(visible: reserved, alpha: 0), "hidden in full screen on a notched display")
        XCTAssertEqual(strip(visible: reserved, alpha: nil), expected)
        XCTAssertNil(strip(visible: screen, alpha: nil))
    }

    func testCreatesAndRemovesOneWindowPerScreen() throws {
        let screens = try requireScreens()
        let controller = makeController()
        defer { controller.update(style: .off, screens: []) }

        controller.update(style: .dimmed, screens: screens)
        controller.update(style: .black, screens: screens)

        XCTAssertEqual(controller.windowCount, screens.count)
        XCTAssertTrue(controller.isWatchingPointer)
        for screen in screens {
            XCTAssertTrue(controller.windowFrames.contains {
                $0.minX == screen.frame.minX && $0.maxY == screen.frame.maxY && $0.height == 24
            })
        }

        controller.update(style: .off, screens: screens)

        XCTAssertEqual(controller.windowCount, 0)
        XCTAssertFalse(controller.isWatchingPointer)
    }

    func testRemovedScreensLoseTheirWindows() throws {
        let screens = try requireScreens()
        let controller = makeController()

        controller.update(style: .black, screens: screens)
        controller.update(style: .black, screens: [])

        XCTAssertEqual(controller.windowCount, 0)
        XCTAssertFalse(controller.isWatchingPointer)
    }
}
