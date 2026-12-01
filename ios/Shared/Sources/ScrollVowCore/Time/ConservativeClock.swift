import Foundation

/// One reading of the device's clocks.
struct ClockReading: Equatable, Sendable {
    /// The user-adjustable wall clock.
    var wall: Date
    /// Seconds from a monotonic clock that keeps counting while the device
    /// sleeps, cannot be set by the user, and restarts from zero at boot.
    var monotonic: Double
    var timeZone: TimeZone
}

protocol SystemClock {
    func read() -> ClockReading
}

struct DeviceClock: SystemClock {
    func read() -> ClockReading {
        // A long-lived process caches the system time zone; refresh it so a
        // change made in Settings is seen on the next reading.
        NSTimeZone.resetSystemTimeZone()
        let nanoseconds = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        return ClockReading(
            wall: Date(),
            monotonic: Double(nanoseconds) / 1_000_000_000,
            timeZone: TimeZone.current
        )
    }
}

/// Persistent memory of what the clocks looked like last time we ran.
struct TimeLedger: Codable, Equatable, Sendable {
    var lastWall: Date?
    var lastMonotonic: Double?
    /// Best estimate of real time at the last observation.
    var lastTrustedWall: Date?
    var anchorWall: Date?
    var anchorMonotonic: Double?
    var isClockSuspicious: Bool
    /// Monotonic seconds spent disagreeing with the device clock.
    var distrustSeconds: Double
    var lastTimeZoneID: String?
    /// The zone protection is still being honoured in after a zone change.
    var previousTimeZoneID: String?
    var zoneGraceRemaining: Double
    /// Monotonic seconds credited to each pending change, keyed by change id.
    var pendingCredits: [String: Double]
    var rebootCount: Int

    init() {
        lastWall = nil
        lastMonotonic = nil
        lastTrustedWall = nil
        anchorWall = nil
        anchorMonotonic = nil
        isClockSuspicious = false
        distrustSeconds = 0
        lastTimeZoneID = nil
        previousTimeZoneID = nil
        zoneGraceRemaining = 0
        pendingCredits = [:]
        rebootCount = 0
    }

    private enum CodingKeys: String, CodingKey {
        case lastWall, lastMonotonic, lastTrustedWall, anchorWall, anchorMonotonic
        case isClockSuspicious, distrustSeconds, lastTimeZoneID, previousTimeZoneID
        case zoneGraceRemaining, pendingCredits, rebootCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastWall = try container.decodeIfPresent(Date.self, forKey: .lastWall)
        lastMonotonic = try container.decodeIfPresent(Double.self, forKey: .lastMonotonic)
        lastTrustedWall = try container.decodeIfPresent(Date.self, forKey: .lastTrustedWall)
        anchorWall = try container.decodeIfPresent(Date.self, forKey: .anchorWall)
        anchorMonotonic = try container.decodeIfPresent(Double.self, forKey: .anchorMonotonic)
        isClockSuspicious = try container.decodeIfPresent(Bool.self, forKey: .isClockSuspicious) ?? false
        distrustSeconds = try container.decodeIfPresent(Double.self, forKey: .distrustSeconds) ?? 0
        lastTimeZoneID = try container.decodeIfPresent(String.self, forKey: .lastTimeZoneID)
        previousTimeZoneID = try container.decodeIfPresent(String.self, forKey: .previousTimeZoneID)
        zoneGraceRemaining = try container.decodeIfPresent(Double.self, forKey: .zoneGraceRemaining) ?? 0
        pendingCredits = try container.decodeIfPresent([String: Double].self, forKey: .pendingCredits) ?? [:]
        rebootCount = try container.decodeIfPresent(Int.self, forKey: .rebootCount) ?? 0
    }
}

/// The result of comparing a fresh reading with the ledger.
struct ClockAssessment: Equatable, Sendable {
    /// The device's own view of "now".
    var primary: EvaluationInstant
    /// Every instant protection must be evaluated against. Shields stay up if
    /// ANY of them falls inside a protected window.
    var instants: [EvaluationInstant]
    /// Monotonic seconds that verifiably elapsed since the last observation.
    var creditedSeconds: Double
    var rebootDetected: Bool
    var clockSuspicious: Bool
    /// True on the observation where the clock first looked tampered with.
    var becameSuspicious: Bool
    var inTimeZoneGrace: Bool
}

/// Decides how much the device clock can be believed.
///
/// The wall clock and the time zone are both user-adjustable, so neither can
/// be trusted on its own. This type applies three conservative rules:
///
/// * **Cooldowns are measured with a monotonic clock.** Elapsed time is only
///   credited from readings of a clock the user cannot set. After a restart
///   only the time since boot is credited, so powered-off time and clock
///   changes can lengthen a cooldown but never shorten it.
/// * **A wall clock that jumps is not believed straight away.** While the
///   device clock disagrees with the time implied by the monotonic clock,
///   protection is evaluated at both times and held if either says a window
///   is active. The device clock is accepted after it has disagreed for a
///   full day of monotonic time.
/// * **A time-zone change does not lift protection.** For a day after the
///   zone changes, schedules are honoured in both the old and the new zone.
///
/// Known limitation, documented in docs/threat-model.md: after a restart the
/// monotonic reference is gone, so a clock moved *forward* across a restart is
/// indistinguishable from the device simply having been switched off.
enum ConservativeClock {
    static let deviationToleranceSeconds: Double = 120
    static let distrustWindowSeconds: Double = 24 * 60 * 60
    static let timeZoneGraceSeconds: Double = 24 * 60 * 60

    static func observe(
        _ reading: ClockReading,
        ledger: inout TimeLedger,
        pendingChangeIds: [String]
    ) -> ClockAssessment {
        // 1. How much real time verifiably passed?
        var credit: Double = 0
        var rebootDetected = false
        if let lastMonotonic = ledger.lastMonotonic {
            if reading.monotonic >= lastMonotonic {
                credit = reading.monotonic - lastMonotonic
            } else {
                // The monotonic clock went backwards, so the device restarted.
                // Everything since boot happened after the last observation.
                rebootDetected = true
                credit = max(0, reading.monotonic)
                ledger.rebootCount += 1
            }
        }

        // 2. What time is it really?
        let wasSuspicious = ledger.isClockSuspicious
        var trusted = reading.wall
        if !rebootDetected,
           let anchorWall = ledger.anchorWall,
           let anchorMonotonic = ledger.anchorMonotonic,
           reading.monotonic >= anchorMonotonic {
            trusted = anchorWall.addingTimeInterval(reading.monotonic - anchorMonotonic)
        } else if rebootDetected, let lastTrusted = ledger.lastTrustedWall {
            // Real time is at least the last trusted time plus the uptime. A
            // clock that is ahead of that bound may simply reflect time spent
            // powered off, so only a clock *behind* it is contradicted.
            let lowerBound = lastTrusted.addingTimeInterval(credit)
            trusted = max(reading.wall, lowerBound)
        }

        var suspicious = abs(reading.wall.timeIntervalSince(trusted)) > deviationToleranceSeconds
        if suspicious {
            ledger.distrustSeconds = (wasSuspicious ? ledger.distrustSeconds : 0) + credit
            if ledger.distrustSeconds >= distrustWindowSeconds {
                suspicious = false
            }
        }
        if suspicious {
            ledger.anchorWall = trusted
        } else {
            trusted = reading.wall
            ledger.anchorWall = reading.wall
            ledger.distrustSeconds = 0
        }
        ledger.anchorMonotonic = reading.monotonic
        ledger.isClockSuspicious = suspicious
        ledger.lastTrustedWall = trusted

        // 3. Did the time zone move?
        let zoneID = reading.timeZone.identifier
        if let lastZoneID = ledger.lastTimeZoneID, lastZoneID != zoneID {
            if ledger.previousTimeZoneID == nil || ledger.zoneGraceRemaining <= 0 {
                ledger.previousTimeZoneID = lastZoneID
            }
            if ledger.previousTimeZoneID == zoneID {
                // Back in the zone we were still honouring.
                ledger.previousTimeZoneID = nil
                ledger.zoneGraceRemaining = 0
            } else {
                ledger.zoneGraceRemaining = timeZoneGraceSeconds
            }
        } else if ledger.previousTimeZoneID != nil {
            ledger.zoneGraceRemaining -= credit
            if ledger.zoneGraceRemaining <= 0 {
                ledger.previousTimeZoneID = nil
                ledger.zoneGraceRemaining = 0
            }
        }
        ledger.lastTimeZoneID = zoneID

        // 4. Credit pending changes. A change seen for the first time starts
        //    at zero: the interval it was created in does not count.
        var credits: [String: Double] = [:]
        for identifier in pendingChangeIds {
            if let existing = ledger.pendingCredits[identifier] {
                credits[identifier] = existing + credit
            } else {
                credits[identifier] = 0
            }
        }
        ledger.pendingCredits = credits
        ledger.lastWall = reading.wall
        ledger.lastMonotonic = reading.monotonic

        // 5. Which instants must protection be evaluated against?
        let primary = EvaluationInstant(date: reading.wall, timeZone: reading.timeZone)
        var instants = [primary]
        if suspicious {
            instants.append(EvaluationInstant(date: trusted, timeZone: reading.timeZone))
        }
        var inGrace = false
        if let previousID = ledger.previousTimeZoneID, let previousZone = TimeZone(identifier: previousID) {
            inGrace = true
            instants.append(EvaluationInstant(date: reading.wall, timeZone: previousZone))
            if suspicious {
                instants.append(EvaluationInstant(date: trusted, timeZone: previousZone))
            }
        }

        return ClockAssessment(
            primary: primary,
            instants: instants,
            creditedSeconds: credit,
            rebootDetected: rebootDetected,
            clockSuspicious: suspicious,
            becameSuspicious: suspicious && !wasSuspicious,
            inTimeZoneGrace: inGrace
        )
    }

    /// The calendar day decisions about commitments are made on, as a
    /// `LocalDay` number. The ledger is read, not changed.
    ///
    /// Whether a vow has finished, and so may be deleted or filed away for
    /// good, is a question about the calendar. Answered from the device clock
    /// alone, moving the date forward would end a vow at once. This is the
    /// earliest day any believable reading gives: the device clock and the
    /// time the monotonic clock implies, in the current time zone and, during
    /// the grace after a zone change, the previous one. Every vow decision is
    /// safe to make on an earlier day: a vow then has more days left, never
    /// fewer. A clock moved forward is believed here when it is believed for
    /// shields, after a day of monotonic time.
    static func decisionDay(_ reading: ClockReading, ledger: TimeLedger) -> Int {
        var copy = ledger
        let assessment = observe(reading, ledger: &copy, pendingChangeIds: [])
        return assessment.instants.map { LocalDay.of($0) }.min() ?? LocalDay.of(assessment.primary)
    }
}
