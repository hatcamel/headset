import Foundation

struct HeadsetReading: Equatable, Sendable {
    var status: BatteryStatus
    var level = -1
    var deviceName: String?
    /// The name of the headset as an audio device.
    var audioName: String?
    var timeToFullMinutes: Int?
    var timeToEmptyMinutes: Int?
    /// The Cloud Flight reports charging late, so the app must infer it from the level.
    var reportsChargingLate = false
    var problem: String?
}

enum HeadsetReader {
    static let installCommand = "brew install sapd/headsetcontrol/headsetcontrol"
    static let notInstalled = "headsetcontrol is not installed."

    /// Runs one battery query. Blocks for up to 15 seconds.
    static func read() -> HeadsetReading {
        let path = ["/opt/homebrew/bin/headsetcontrol", "/usr/local/bin/headsetcontrol"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
        guard let path else { return failure(notInstalled) }

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-b", "-o", "json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return failure(error.localizedDescription)
        }

        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()

        if process.terminationReason == .uncaughtSignal {
            return failure("headsetcontrol did not respond.")
        }
        return parse(data, exitCode: process.terminationStatus)
    }

    static func parse(_ data: Data, exitCode: Int32) -> HeadsetReading {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = json["devices"] as? [[String: Any]] else {
            return failure("headsetcontrol gave no usable data (exit code \(exitCode)).")
        }
        // headsetcontrol exits with code 1 and an empty list when it finds no dongle.
        guard !devices.isEmpty else { return HeadsetReading(status: .disconnected) }

        let readings = devices.compactMap(reading(from:))
        return readings.first(where: \.status.isLive) ?? readings.first
            ?? failure("This headset does not report its battery level.")
    }

    private static func reading(from device: [String: Any]) -> HeadsetReading? {
        guard let battery = device["battery"] as? [String: Any],
              let rawStatus = battery["status"] as? String else { return nil }

        var result = HeadsetReading(status: .unavailable)
        result.deviceName = device["device"] as? String
        result.audioName = device["product"] as? String
        result.timeToFullMinutes = battery["time_to_full_min"] as? Int
        result.timeToEmptyMinutes = battery["time_to_empty_min"] as? Int
        result.reportsChargingLate = result.deviceName?.contains("Cloud Flight") ?? false
        if let level = battery["level"] as? Int, (0...100).contains(level) {
            result.level = level
        }

        switch rawStatus {
        case "BATTERY_AVAILABLE": result.status = .available
        case "BATTERY_CHARGING": result.status = .charging
        default:
            // The dongle does not answer when the headset is off, so the read times out.
            let message = (device["errors"] as? [String: Any])?["battery"] as? String ?? ""
            let timedOut = ["timed out", "timeout", "offline"].contains {
                message.localizedCaseInsensitiveContains($0)
            }
            result.status = timedOut ? .off : .unavailable
            result.problem = timedOut || message.isEmpty ? nil : message
        }
        return result
    }

    private static func failure(_ message: String) -> HeadsetReading {
        HeadsetReading(status: .unavailable, problem: message)
    }
}
