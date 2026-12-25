import AppKit
import XCTest

@testable import Eyelid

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

        controller.show(on: screens, lead: 10, style: .notch, animation: .crt)

        XCTAssertTrue(controller.isShowing)
        XCTAssertEqual(controller.windowCount, screens.count)

        controller.hide()
    }

    func testShowTwiceIsNoOp() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .glow, animation: .none)
        let count = controller.windowCount
        controller.show(on: screens, lead: 10, style: .off, animation: .fade)

        XCTAssertEqual(controller.windowCount, count)

        controller.hide()
    }

    func testOffShowsNothing() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .off, animation: .none)

        XCTAssertFalse(controller.isShowing)
        XCTAssertEqual(controller.windowCount, 0)
    }

    func testHideClearsAllWindows() throws {
        let screens = try requireScreens()
        let controller = WarningController()

        controller.show(on: screens, lead: 10, style: .off, animation: .fade)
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

        controller.show(on: screens, lead: 10, style: .notch, animation: .crt)

        XCTAssertFalse(controller.isAnyWindowKey)
        let window = WarningWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertFalse(window.canBecomeMain)

        controller.hide()
    }

    func testDisplayedSecondsRoundsUpAndStopsAtZero() {
        XCTAssertEqual(WarningController.displayedSeconds(remaining: 10), 10)
        XCTAssertEqual(WarningController.displayedSeconds(remaining: 9.1), 10)
        XCTAssertEqual(WarningController.displayedSeconds(remaining: 0.1), 1)
        XCTAssertEqual(WarningController.displayedSeconds(remaining: -0.5), 0)
    }

    func testEveryStyleAndAnimationCombinationShows() throws {
        let screens = try requireScreens()
        for style in WarningStyle.allCases {
            for animation in BlackoutAnimation.allCases where style != .off || animation != .none {
                let controller = WarningController()
                controller.show(on: screens, lead: 10, style: style, animation: animation)
                XCTAssertEqual(controller.windowCount, screens.count, "\(style) + \(animation)")
                controller.hide()
            }
        }
    }

    func testBeamShowsOneWindowPerScreen() throws {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw XCTSkip("No screens available in this environment") }
        let controller = WarningController()
        defer { controller.hide() }

        controller.show(on: screens, lead: 10, style: .beam, animation: .fade)

        XCTAssertEqual(controller.windowCount, screens.count)
        XCTAssertFalse(controller.isAnyWindowKey)
    }

    func testReduceMotionReplacesEveryAnimationWithFade() {
        for animation in BlackoutAnimation.allCases {
            XCTAssertEqual(animation.resolved(reduceMotion: false), animation)
            XCTAssertEqual(animation.resolved(reduceMotion: true), animation == .none ? .none : .fade)
        }
    }

    // MARK: - Renderer

    func testAnimationTitlesAreDistinct() {
        let titles = BlackoutAnimation.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    func testStillFractionsAreWithinTheAnimation() {
        for animation in BlackoutAnimation.allCases {
            XCTAssertTrue((0...1).contains(animation.stillFraction), "\(animation)")
        }
    }

    func testGeometryDefaultsToNoCameraHousing() {
        let geometry = OverlayGeometry(size: CGSize(width: 960, height: 600), scale: 2)
        XCTAssertEqual(geometry.housing, CGSize(width: 180, height: 0))
    }

    func testEveryCombinationInstallsIntoABareLayer() {
        let geometry = OverlayGeometry(size: CGSize(width: 960, height: 600), scale: 2)
        for style in WarningStyle.allCases {
            for animation in BlackoutAnimation.allCases {
                let root = CALayer()
                root.bounds = CGRect(origin: .zero, size: geometry.size)
                let content = OverlayRenderer.install(
                    style: style, animation: animation, in: root,
                    geometry: geometry, lead: 10, reduceMotion: false
                )
                content.update(remaining: 3)

                let isEmpty = style == .off && animation == .none
                XCTAssertEqual(root.sublayers?.isEmpty ?? true, isEmpty, "\(style) + \(animation)")

                let black = root.sublayers?.first { $0.zPosition == BlackoutAnimator.zPosition && $0.frame == root.bounds }
                XCTAssertEqual(black != nil, animation != .none, "\(style) + \(animation)")
            }
        }
    }

    // MARK: - Settings saved by versions where the fade was part of the style

    func testDefaultsAreNotchAndCRT() {
        XCTAssertEqual(WarningStyle.resolve(stored: nil), .notch)
        XCTAssertEqual(BlackoutAnimation.resolve(stored: nil, storedStyle: nil), .crt)
    }

    func testOldStylesKeepTheirLook() {
        let expected: [(String, WarningStyle, BlackoutAnimation)] = [
            ("glowAndFade", .glow, .fade), ("glow", .glow, .none), ("beam", .beam, .fade),
            ("fade", .off, .fade), ("off", .off, .none),
        ]
        for (stored, style, animation) in expected {
            XCTAssertEqual(WarningStyle.resolve(stored: stored), style, stored)
            XCTAssertEqual(BlackoutAnimation.resolve(stored: nil, storedStyle: stored), animation, stored)
        }
    }

    func testStoredAnimationWinsOverOldStyle() {
        XCTAssertEqual(BlackoutAnimation.resolve(stored: "crt", storedStyle: "beam"), .crt)
    }

    // MARK: - Cancel

    func testCancelledNotchIsNoLongerShowingAndCanBeShownAgain() throws {
        let screens = try requireScreens()
        let controller = WarningController()
        defer { controller.hide() }

        controller.show(on: screens, lead: 10, style: .notch, animation: .crt)
        controller.cancel()
        XCTAssertFalse(controller.isShowing)

        controller.show(on: screens, lead: 10, style: .notch, animation: .crt)
        XCTAssertEqual(controller.windowCount, screens.count)
    }

    // MARK: - Notch geometry

    func testNotchGrowsOutOfCameraHousing() {
        let housing = NotchCountdownLayer.housingSize(topInset: 32, screenWidth: 1512, leftWidth: 656, rightWidth: 656)
        XCTAssertEqual(housing, CGSize(width: 200, height: 32))
        XCTAssertEqual(
            NotchCountdownLayer.expandedSize(housing: housing).height, 32 + NotchCountdownLayer.contentHeight
        )
    }

    func testCollapsedNotchHidesBehindTheHousing() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        let rect = NotchCountdownLayer.collapsedRect(housing: CGSize(width: 200, height: 32), in: bounds)
        XCTAssertEqual(rect.minX, 101)
        XCTAssertEqual(rect.maxX, 299)
        XCTAssertEqual(rect.minY, 169)
        XCTAssertGreaterThan(rect.maxY, bounds.maxY)
    }

    func testNotchOnDisplayWithoutHousingHasNoInset() {
        let housing = NotchCountdownLayer.housingSize(topInset: 0, screenWidth: 3440, leftWidth: nil, rightWidth: nil)
        XCTAssertEqual(housing.height, 0)
        XCTAssertEqual(NotchCountdownLayer.expandedSize(housing: housing).height, NotchCountdownLayer.contentHeight)
    }
}
