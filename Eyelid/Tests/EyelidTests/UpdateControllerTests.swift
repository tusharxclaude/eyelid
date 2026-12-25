import XCTest

@testable import Eyelid

final class UpdateControllerTests: XCTestCase {
    /// The test bundle has no feed, like a build from source.
    func testWithoutAFeedNothingStarts() {
        let updates = UpdateController(bundle: Bundle(for: Self.self))
        updates.start()
        updates.checksAutomatically = true

        XCTAssertFalse(updates.isAvailable)
        XCTAssertFalse(updates.checksAutomatically)
        XCTAssertNil(updates.pendingVersion)
    }
}
