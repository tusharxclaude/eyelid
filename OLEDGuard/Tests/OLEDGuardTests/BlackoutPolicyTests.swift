import XCTest

@testable import OLEDGuard

final class BlackoutPolicyTests: XCTestCase {
    func testBlacksOutWhenIdlePastThresholdUnpausedAndNoMic() {
        XCTAssertTrue(
            BlackoutPolicy.shouldBlackout(
                idleInterval: 300, threshold: 300, isPaused: false, isMicActive: false
            )
        )
    }

    func testStaysLitWhenBelowThreshold() {
        XCTAssertFalse(
            BlackoutPolicy.shouldBlackout(
                idleInterval: 299, threshold: 300, isPaused: false, isMicActive: false
            )
        )
    }

    func testStaysLitWhenPaused() {
        XCTAssertFalse(
            BlackoutPolicy.shouldBlackout(
                idleInterval: 600, threshold: 300, isPaused: true, isMicActive: false
            )
        )
    }

    func testStaysLitWhenMicActive() {
        XCTAssertFalse(
            BlackoutPolicy.shouldBlackout(
                idleInterval: 600, threshold: 300, isPaused: false, isMicActive: true
            )
        )
    }

    func testResetsIdleClockWhenMeetingEnds() {
        // Dropped off a Teams call: mic was active, now isn't.
        XCTAssertTrue(
            BlackoutPolicy.shouldResetIdleClockOnMeetingEnd(
                previousMicActive: true, currentMicActive: false
            )
        )
    }

    func testDoesNotResetOnFirstTickWithNoPriorMeeting() {
        // App just launched — nil means "nothing to have ended," not "was active."
        XCTAssertFalse(
            BlackoutPolicy.shouldResetIdleClockOnMeetingEnd(
                previousMicActive: nil, currentMicActive: false
            )
        )
    }

    func testDoesNotResetWhenMeetingStarts() {
        XCTAssertFalse(
            BlackoutPolicy.shouldResetIdleClockOnMeetingEnd(
                previousMicActive: false, currentMicActive: true
            )
        )
    }

    func testDoesNotResetWhileStillInMeeting() {
        XCTAssertFalse(
            BlackoutPolicy.shouldResetIdleClockOnMeetingEnd(
                previousMicActive: true, currentMicActive: true
            )
        )
    }

    func testDoesNotResetWhileStillOutOfMeeting() {
        XCTAssertFalse(
            BlackoutPolicy.shouldResetIdleClockOnMeetingEnd(
                previousMicActive: false, currentMicActive: false
            )
        )
    }

    func testNotPausedNeverExpires() {
        XCTAssertFalse(
            BlackoutPolicy.isPauseExpired(pauseExpiresAt: nil, now: Date())
        )
    }

    func testPauseNotYetExpired() {
        let now = Date()
        XCTAssertFalse(
            BlackoutPolicy.isPauseExpired(
                pauseExpiresAt: now.addingTimeInterval(1), now: now
            )
        )
    }

    func testPauseExpiredAtExactDeadline() {
        let now = Date()
        XCTAssertTrue(
            BlackoutPolicy.isPauseExpired(pauseExpiresAt: now, now: now)
        )
    }

    func testPauseExpiredPastDeadline() {
        let now = Date()
        XCTAssertTrue(
            BlackoutPolicy.isPauseExpired(
                pauseExpiresAt: now.addingTimeInterval(-1), now: now
            )
        )
    }

    // MARK: - Warning phase

    private func phase(
        _ idle: TimeInterval, threshold: TimeInterval = 60, lead: TimeInterval = 10,
        paused: Bool = false, mic: Bool = false
    ) -> BlackoutPhase {
        BlackoutPolicy.phase(
            idleInterval: idle, threshold: threshold, warningLead: lead,
            isPaused: paused, isMicActive: mic
        )
    }

    func testNoPhaseBeforeWarningWindow() {
        XCTAssertEqual(phase(0), .none)
        XCTAssertEqual(phase(49.9), .none)
    }

    func testWarningStartsExactlyAtThresholdMinusLead() {
        XCTAssertEqual(phase(50), .warning(remaining: 10))
    }

    func testWarningRemainingCountsDown() {
        XCTAssertEqual(phase(55), .warning(remaining: 5))
        XCTAssertEqual(phase(59.5), .warning(remaining: 0.5))
    }

    func testBlackoutExactlyAtThreshold() {
        XCTAssertEqual(phase(60), .blackout)
        XCTAssertEqual(phase(600), .blackout)
    }

    func testPausedSuppressesWarningAndBlackout() {
        XCTAssertEqual(phase(55, paused: true), .none)
        XCTAssertEqual(phase(600, paused: true), .none)
    }

    func testMicActiveSuppressesWarningAndBlackout() {
        XCTAssertEqual(phase(55, mic: true), .none)
        XCTAssertEqual(phase(600, mic: true), .none)
    }

    func testPausedAndMicActiveTogether() {
        XCTAssertEqual(phase(600, paused: true, mic: true), .none)
    }

    func testZeroLeadDisablesWarning() {
        XCTAssertEqual(phase(59.9, lead: 0), .none)
        XCTAssertEqual(phase(60, lead: 0), .blackout)
    }

    func testPhaseBlackoutAgreesWithShouldBlackout() {
        for idle in stride(from: 0.0, through: 70.0, by: 2.5) {
            for paused in [false, true] {
                for mic in [false, true] {
                    XCTAssertEqual(
                        phase(idle, paused: paused, mic: mic) == .blackout,
                        BlackoutPolicy.shouldBlackout(
                            idleInterval: idle, threshold: 60, isPaused: paused, isMicActive: mic
                        )
                    )
                }
            }
        }
    }

    func testWarningLeadIsTenSecondsForOneMinuteThreshold() {
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: 60), 10)
    }

    func testWarningLeadClampsToQuarterOfShortThreshold() {
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: 20), 5)
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: 4), 1)
    }

    func testWarningLeadAtClampBoundary() {
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: 40), 10)
    }

    func testWarningLeadForLongThresholdStaysTenSeconds() {
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: 300), 10)
    }

    func testWarningLeadForNonPositiveThresholdIsZero() {
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: 0), 0)
        XCTAssertEqual(BlackoutPolicy.warningLead(forThreshold: -5), 0)
    }

    func testDebugThresholdWarningWindow() {
        let lead = BlackoutPolicy.warningLead(forThreshold: 20)
        XCTAssertEqual(phase(14.9, threshold: 20, lead: lead), .none)
        XCTAssertEqual(phase(15, threshold: 20, lead: lead), .warning(remaining: 5))
        XCTAssertEqual(phase(20, threshold: 20, lead: lead), .blackout)
    }
}
