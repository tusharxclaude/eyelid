import XCTest

@testable import OLEDGuard

final class StaticAreaModelTests: XCTestCase {
    private func model(_ luminance: [Float], at time: TimeInterval = 0) -> StaticAreaModel {
        var model = StaticAreaModel(columns: luminance.count, rows: 1)
        model.update(luminance: luminance, at: time)
        return model
    }

    func testNothingIsDimmedBeforeTheFirstFrame() {
        let model = StaticAreaModel(columns: 2, rows: 1)
        XCTAssertEqual(model.dimmed(at: 1000, delay: 10), [false, false])
    }

    func testBrightUnchangedCellsDimAfterTheDelayWithoutNewFrames() {
        let model = model([0.9, 0.1])
        XCTAssertEqual(model.dimmed(at: 9, delay: 10), [false, false])
        XCTAssertEqual(model.dimmed(at: 10, delay: 10), [true, false])
    }

    func testChangeRestartsOnlyThatCell() {
        var model = model([0.9, 0.9])
        model.update(luminance: [0.9, 0.6], at: 8)
        XCTAssertEqual(model.dimmed(at: 12, delay: 10), [true, false])
        XCTAssertEqual(model.dimmed(at: 18, delay: 10), [true, true])
    }

    func testNoiseIsNotChangeButSlowDriftIs() {
        var model = model([0.9])
        model.update(luminance: [0.89], at: 5)
        XCTAssertEqual(model.dimmed(at: 10, delay: 10), [true])
        model.update(luminance: [0.87], at: 11)
        XCTAssertEqual(model.dimmed(at: 12, delay: 10), [false])
    }

    func testFrameOfTheWrongSizeIsIgnored() {
        var model = model([0.9, 0.9])
        model.update(luminance: [0.5], at: 9)
        XCTAssertEqual(model.dimmed(at: 10, delay: 10), [true, true])
    }

    func testAlphaIsZeroNearThePointer() {
        let model = model(Array(repeating: 0.9, count: 20))
        let alphas = model.alphas(
            at: 10, delay: 10, strength: 0.5, pointer: CGPoint(x: 0.025, y: 0.5), excluded: []
        )
        XCTAssertEqual(alphas[0], 0)
        XCTAssertEqual(alphas[3], 0)
        XCTAssertEqual(alphas[4], 0.5)
    }

    func testAlphaIsZeroUnderExcludedRects() {
        let model = model(Array(repeating: 0.9, count: 4))
        let alphas = model.alphas(
            at: 10, delay: 10, strength: 0.5, pointer: nil,
            excluded: [CGRect(x: 0.3, y: 0, width: 0.3, height: 1)]
        )
        XCTAssertEqual(alphas, [0.5, 0, 0, 0.5])
    }

    func testGridRowsFollowTheDisplaysProportions() {
        let model = StaticAreaModel(displaySize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(model.columns, 48)
        XCTAssertEqual(model.rows, 27)
    }
}
