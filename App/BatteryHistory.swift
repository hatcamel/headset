import Foundation

struct BatterySample: Codable, Equatable {
    var date: Date
    var level: Int
    var charging: Bool
    /// True for the first sample after the headset was off.
    var afterOff: Bool?

    enum Change { case use, charge, off, chargeWhileOff }

    /// What happened between two samples.
    static func change(from old: BatterySample, to new: BatterySample) -> Change {
        let wasOff = new.afterOff == true || new.date.timeIntervalSince(old.date) > BatteryHistory.maxGap
        guard wasOff else { return old.charging || new.charging ? .charge : .use }
        // The headset sends no data while it is off, but a higher level after it means a charge.
        return old.charging || new.level - old.level >= 3 ? .chargeWhileOff : .off
    }
}

/// Seven days of battery levels, stored in Application Support.
struct BatteryHistory {
    /// A longer gap between samples means that the headset was off or the Mac was asleep.
    static let maxGap: TimeInterval = 20 * 60
    private static let keep: TimeInterval = 7 * 24 * 60 * 60

    private(set) var samples: [BatterySample] = []

    static let fileURL = URL.applicationSupportDirectory
        .appending(path: "HeadsetBattery/history.json")

    static func load() -> BatteryHistory {
        var history = BatteryHistory()
        if let data = try? Data(contentsOf: fileURL) {
            history.samples = (try? JSONDecoder().decode([BatterySample].self, from: data)) ?? []
        }
        return history
    }

    func save() throws {
        try FileManager.default.createDirectory(
            at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(samples).write(to: Self.fileURL, options: .atomic)
    }

    /// Adds a sample if the reading changed or five minutes passed. Returns true if it was added.
    mutating func add(_ sample: BatterySample) -> Bool {
        if let last = samples.last, last.level == sample.level, last.charging == sample.charging,
           sample.afterOff != true,
           sample.date.timeIntervalSince(last.date) < 5 * 60 {
            return false
        }
        samples.append(sample)
        samples.removeAll { sample.date.timeIntervalSince($0.date) > Self.keep }
        return true
    }

    /// Estimates the minutes left from the drain since the last charge. Counts only time in use.
    /// Returns nil until the level dropped 3% or more in 30 minutes or more.
    func minutesLeft() -> Int? {
        guard let last = samples.last, !last.charging else { return nil }
        var drop = 0
        var time: TimeInterval = 0
        for (old, new) in zip(samples, samples.dropFirst()).reversed() {
            if old.charging || new.level - old.level > 2 { break }
            // The headset reports 100% for a long time after a charge, so that time says nothing.
            if BatterySample.change(from: old, to: new) == .off || old.level == 100 { continue }
            drop += old.level - new.level
            time += new.date.timeIntervalSince(old.date)
        }
        guard drop >= 3, time >= 30 * 60 else { return nil }
        return Int(Double(last.level) * time / Double(drop) / 60)
    }
}
