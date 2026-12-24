import Foundation

var failures = 0
func check(_ name: String, _ passed: Bool) {
    print(passed ? "PASS" : "FAIL", name)
    if !passed { failures += 1 }
}

// MARK: Parser

func parse(_ battery: String, extra: String = "", name: String = "HyperX Cloud Flight Wireless") -> HeadsetReading {
    HeadsetReader.parse(Data(#"{"devices":[{"device":"\#(name)","battery":\#(battery)\#(extra)}]}"#.utf8), exitCode: 0)
}
let normal = parse(#"{"status":"BATTERY_AVAILABLE","level":73}"#)
check("normal reading", normal.status == .available && normal.level == 73 && normal.reportsChargingLate)
check("charging without level", parse(#"{"status":"BATTERY_CHARGING","level":-1}"#).status == .charging)
check("timeout means off", parse(#"{"status":"BATTERY_UNAVAILABLE","level":-1}"#,
                                extra: #","errors":{"battery":"Operation timed out"}"#).status == .off)
let broken = parse(#"{"status":"BATTERY_UNAVAILABLE","level":-1}"#, extra: #","errors":{"battery":"Protocol error"}"#)
check("other errors are shown", broken.status == .unavailable && broken.problem == "Protocol error")
check("no dongle", HeadsetReader.parse(Data(#"{"devices":[]}"#.utf8), exitCode: 1).status == .disconnected)
check("invalid output", HeadsetReader.parse(Data("oops".utf8), exitCode: 2).problem != nil)
check("no battery support", HeadsetReader.parse(Data(#"{"devices":[{"device":"X"}]}"#.utf8), exitCode: 0).problem != nil)
let other = parse(#"{"status":"BATTERY_AVAILABLE","level":50,"time_to_empty_min":90}"#, name: "Arctis 7")
check("other headsets", other.level == 50 && other.timeToEmptyMinutes == 90 && !other.reportsChargingLate)

// MARK: Charge tracker

let start = Date(timeIntervalSince1970: 1_000_000)
/// Feeds (minute, level) pairs and returns the last result.
func track(_ steps: [(Double, Int)], late: Bool = true) -> (status: BatteryStatus, level: Int) {
    var tracker = ChargeTracker()
    var result: (status: BatteryStatus, level: Int) = (.unavailable, -1)
    for (minute, level) in steps {
        result = tracker.update(HeadsetReading(status: .available, level: level, reportsChargingLate: late),
                                now: start + minute * 60)
    }
    return result
}
check("one jump is not charging", track([(0, 80), (1, 84)]) == (.available, 84))
check("two small rises are not charging", track([(0, 80), (1, 81), (2, 82)]) == (.available, 82))
check("sustained rise is charging", track([(0, 80), (1, 82), (2, 84)]) == (.charging, 80))
check("charging holds for 19 minutes", track([(0, 80), (1, 82), (2, 84), (21, 84)]) == (.charging, 80))
check("charging ends without a new high", track([(0, 80), (1, 82), (2, 84), (23, 84)]) == (.available, 84))
check("charging ends on a fall", track([(0, 80), (1, 82), (2, 84), (3, 82)]) == (.available, 82))
check("other headsets are not inferred", track([(0, 80), (1, 82), (2, 84)], late: false) == (.available, 84))
var tracker = ChargeTracker(level: 60)
check("reported charging keeps the level", tracker.update(HeadsetReading(status: .charging)) == (.charging, 60))
check("reported charging ends", tracker.update(
    HeadsetReading(status: .available, level: 100, reportsChargingLate: true)) == (.available, 100))
check("off clears the level", tracker.update(HeadsetReading(status: .off)) == (.off, -1))

// MARK: History

/// One sample every 10 minutes.
func history(_ levels: [Int], charging: Bool = false) -> BatteryHistory {
    var history = BatteryHistory()
    for (index, level) in levels.enumerated() {
        _ = history.add(BatterySample(date: start + Double(index) * 600, level: level, charging: charging))
    }
    return history
}
check("6% per hour from 84% is 14 h", history([90, 89, 88, 87, 86, 85, 84]).minutesLeft() == 840)
check("too little data", history([90, 89]).minutesLeft() == nil)
check("time at 100% is ignored", history([100, 100, 100, 100, 90, 89, 88, 87, 86, 85, 84]).minutesLeft() == 840)
check("only the drain after a charge counts", history([20, 10, 90, 89, 88, 87, 86, 85, 84]).minutesLeft() == 840)
check("no estimate while charging", history([90, 85, 80, 75], charging: true).minutesLeft() == nil)
var gap = history([90, 89, 88, 87])
_ = gap.add(BatterySample(date: start + 90_000, level: 86, charging: false))
check("time while off is ignored", gap.minutesLeft() == 860)
check("equal samples are merged", !gap.add(BatterySample(date: start + 90_060, level: 86, charging: false)))
_ = gap.add(BatterySample(date: start + 8 * 86_400, level: 50, charging: false))
check("old samples are removed", gap.samples.first?.date == start + 90_000 && gap.samples.count == 2)

func change(_ from: Int, _ to: Int, minutes: Double, charging: Bool = false, afterOff: Bool? = nil) -> BatterySample.Change {
    BatterySample.change(from: BatterySample(date: start, level: from, charging: charging),
                         to: BatterySample(date: start + minutes * 60, level: to, charging: false, afterOff: afterOff))
}
check("in use", change(80, 79, minutes: 5) == .use)
check("charging", change(80, 80, minutes: 5, charging: true) == .charge)
check("off for a short time", change(80, 80, minutes: 3, afterOff: true) == .off)
check("off without a record", change(80, 79, minutes: 60) == .off)
check("charged while off", change(40, 95, minutes: 60, afterOff: true) == .chargeWhileOff)
check("off during a charge", change(100, 100, minutes: 60, charging: true) == .chargeWhileOff)
var off = history([90, 89, 88, 87])
check("sample after off is kept", off.add(
    BatterySample(date: start + 1860, level: 87, charging: false, afterOff: true)))

print(failures == 0 ? "All tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
