import Foundation

/// Turns raw readings into the status and level to show.
///
/// The Cloud Flight estimates its level from voltage. The voltage jumps when a cable is connected,
/// long before the headset reports "charging". A sustained rise therefore means charging, and the
/// last stable level is shown until the charge ends.
struct ChargeTracker {
    private(set) var isInferred: Bool
    private var stableLevel: Int?
    private var lastLevel: Int?
    private var baseline: Int?
    private var trendStartedAt: Date?
    private var rises = 0
    private var peak = -1
    private var peakAt = Date.distantPast

    init(level: Int = -1, isInferred: Bool = false) {
        stableLevel = level >= 0 ? level : nil
        lastLevel = stableLevel
        self.isInferred = isInferred
    }

    mutating func update(_ reading: HeadsetReading, now: Date = Date()) -> (status: BatteryStatus, level: Int) {
        let level = reading.level
        switch reading.status {
        case .charging:
            resetTrend()
            lastLevel = level >= 0 ? level : nil
            stableLevel = lastLevel ?? stableLevel
            return (.charging, stableLevel ?? -1)
        case .available where level < 0:
            return isInferred ? (.charging, baseline ?? stableLevel ?? -1) : (.available, stableLevel ?? -1)
        case .available:
            defer { lastLevel = level }
            if reading.reportsChargingLate { updateTrend(level, now: now) } else { resetTrend() }
            if isInferred { return (.charging, baseline ?? stableLevel ?? level) }
            if rises == 0 { stableLevel = level }
            return (.available, level)
        case .off, .disconnected, .unavailable:
            resetTrend()
            lastLevel = nil
            return (reading.status, -1)
        }
    }

    private mutating func updateTrend(_ level: Int, now: Date) {
        if isInferred {
            if level > peak {
                peak = level
                peakAt = now
            }
            let stoppedRising = now.timeIntervalSince(peakAt) > 20 * 60
            if stoppedRising || level <= peak - 2 { resetTrend() }
            return
        }
        if let trendStartedAt, now.timeIntervalSince(trendStartedAt) > 60 * 60 { resetTrend() }
        guard let lastLevel, level != lastLevel else { return }
        guard level > lastLevel else { return resetTrend() }

        if rises == 0 {
            baseline = stableLevel ?? lastLevel
            trendStartedAt = now
        }
        rises += 1
        if rises >= 2, level - (baseline ?? lastLevel) >= 3 {
            isInferred = true
            peak = level
            peakAt = now
        }
    }

    private mutating func resetTrend() {
        isInferred = false
        baseline = nil
        trendStartedAt = nil
        rises = 0
        peak = -1
    }

    /// True while a rise may become a charge, so the app must check more often.
    var needsFastPolling: Bool { isInferred || rises > 0 }
}
