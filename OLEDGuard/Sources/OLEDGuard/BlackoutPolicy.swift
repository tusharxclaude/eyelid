import Foundation

/// Whether the idle blackout should be showing right now. Pure decision
/// logic (SPEC.md Feature 1) — no AppKit, no UserDefaults, no side effects.
/// `AppDelegate.tick()` gathers the inputs and executes the verdict; the
/// display-selection guard and mic-state logging are its concern, not this
/// module's (see SPEC.md Feature 1 exemption + Idle Detection sections).
/// Stage of the idle countdown. `warning` carries the seconds left until
/// blackout (always > 0).
enum BlackoutPhase: Equatable {
    case none
    case warning(remaining: TimeInterval)
    case blackout
}

enum BlackoutPolicy {
    static func shouldBlackout(
        idleInterval: TimeInterval,
        threshold: TimeInterval,
        isPaused: Bool,
        isMicActive: Bool
    ) -> Bool {
        !isPaused && !isMicActive && idleInterval >= threshold
    }

    /// Lead time of the pre-blackout warning: 10s, but never more than 25%
    /// of the threshold, so the 1-minute threshold gets 10s and a 20s debug
    /// threshold gets 5s. Non-positive thresholds yield no warning (0).
    static func warningLead(forThreshold threshold: TimeInterval) -> TimeInterval {
        max(0, min(10, threshold * 0.25))
    }

    /// Where the idle clock sits relative to blackout. Pause and the meeting
    /// exemption suppress both the warning and the blackout, matching
    /// `shouldBlackout`. A `warningLead` of 0 disables the warning phase.
    static func phase(
        idleInterval: TimeInterval,
        threshold: TimeInterval,
        warningLead: TimeInterval,
        isPaused: Bool,
        isMicActive: Bool
    ) -> BlackoutPhase {
        guard !isPaused, !isMicActive else { return .none }
        if idleInterval >= threshold { return .blackout }
        if warningLead > 0, idleInterval >= threshold - warningLead {
            return .warning(remaining: threshold - idleInterval)
        }
        return .none
    }

    /// Idle time that builds up while a meeting exempts the blackout
    /// doesn't reflect real inactivity going forward — the clock should
    /// get a fresh window the moment the meeting ends, same reasoning as
    /// the resume-from-pause reset in `AppDelegate`. `previousMicActive`
    /// is `nil` on the very first tick (no meeting to have ended), which
    /// correctly yields `false` here.
    static func shouldResetIdleClockOnMeetingEnd(
        previousMicActive: Bool?, currentMicActive: Bool
    ) -> Bool {
        previousMicActive == true && !currentMicActive
    }

    /// Pause has a fixed lifetime rather than running indefinitely, so a
    /// forgotten pause can't silently disable protection forever. `nil`
    /// means "not paused" — never expired.
    static func isPauseExpired(pauseExpiresAt: Date?, now: Date) -> Bool {
        guard let pauseExpiresAt else { return false }
        return now >= pauseExpiresAt
    }
}
