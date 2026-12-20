import SwiftUI
import WidgetKit
import os

private let logger = Logger(subsystem: "local.headsetbattery", category: "app")

private struct HeadsetReading: Sendable {
    let status: BatteryStatus
    let level: Int
    let timeToFullMinutes: Int?
    let timeToEmptyMinutes: Int?
}

@MainActor
final class Model: ObservableObject {
    @Published private(set) var image = menuIcon(text: "", charging: false, dim: true)
    @Published private(set) var detail = "Checking headset…"
    @Published private(set) var status: BatteryStatus = .unavailable
    @Published private(set) var level = -1
    @Published private(set) var lastChecked: Date?
    @Published private(set) var readError: String?
    @Published private(set) var pollIntervalSeconds: Int

    private var busy = false
    private var timer: Timer?
    private var lastPollStartedAt: Date?
    private var lastRawLevel: Int?
    private var stableLevel: Int?
    private var chargeBaseline: Int?
    private var chargeTrendStartedAt: Date?
    private var risingSamples = 0
    private var chargePeakLevel: Int?
    private var inferredCharging = false
    private var hasReadSuccessfully = false

    private let defaults = UserDefaults.standard
    private let pollIntervalKey = "pollIntervalSeconds"

    init() {
        pollIntervalSeconds = UserDefaults.standard.object(forKey: "pollIntervalSeconds") as? Int ?? 60

        if let cached = SharedBatteryState.read() {
            status = cached.status
            level = cached.level
            lastChecked = cached.updatedAt
            stableLevel = cached.level >= 0 ? cached.level : nil
            lastRawLevel = stableLevel
            inferredCharging = cached.isChargingInferred ?? false
            hasReadSuccessfully = true
            updatePresentation()
        }

        registerWidget()
        poll(force: true)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollIfDue() }
        }
    }

    deinit {
        timer?.invalidate()
    }

    private func registerWidget() {
        guard let url = Bundle.main.builtInPlugInsURL?
            .appendingPathComponent("HeadsetWidget.appex") else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-a", url.path]
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                logger.error("pluginkit failed to register the widget (exit code \(process.terminationStatus))")
                return
            }

            let enable = Process()
            enable.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            enable.arguments = ["-e", "use", "-i", "local.headsetbattery.widget"]
            try enable.run()
            enable.waitUntilExit()
            if enable.terminationStatus != 0 {
                logger.error("pluginkit failed to enable the widget (exit code \(enable.terminationStatus))")
            }
        } catch {
            logger.error("Unable to register widget: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func pollIfDue() {
        guard let lastPollStartedAt else {
            poll(force: true)
            return
        }
        if Date().timeIntervalSince(lastPollStartedAt) >= effectivePollInterval {
            poll(force: true)
        }
    }

    private var effectivePollInterval: TimeInterval {
        if status == .off {
            return max(TimeInterval(pollIntervalSeconds), 300)
        }
        if inferredCharging || risingSamples > 0 || status == .charging {
            return min(TimeInterval(pollIntervalSeconds), 30)
        }
        return TimeInterval(pollIntervalSeconds)
    }

    func poll(force: Bool = false) {
        guard !busy else { return }
        if !force,
           let lastPollStartedAt,
           Date().timeIntervalSince(lastPollStartedAt) < effectivePollInterval {
            return
        }

        busy = true
        lastPollStartedAt = Date()
        readError = nil

        Task.detached {
            let result = Self.readHeadset()
            await MainActor.run {
                self.busy = false
                switch result {
                case .success(let reading):
                    self.apply(reading)
                case .failure(let error):
                    self.status = .unavailable
                    self.level = -1
                    self.updatePresentation()
                    self.readError = error.localizedDescription
                    self.detail = "Unable to read headset"
                    logger.error("Headset battery read failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    nonisolated private static func readHeadset() -> Result<HeadsetReading, Error> {
        let knownPaths = [
            "/opt/homebrew/bin/headsetcontrol",
            "/usr/local/bin/headsetcontrol"
        ]
        let pathCandidates = ProcessInfo.processInfo.environment["PATH", default: ""]
            .split(separator: ":")
            .map { String($0) + "/headsetcontrol" }
        guard let executable = (knownPaths + pathCandidates)
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return .failure(ReadError.headsetControlNotFound)
        }

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-b", "-o", "json"]
        process.standardOutput = output

        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                return .failure(ReadError.commandFailed(process.terminationStatus))
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let devices = json["devices"] as? [[String: Any]] else {
                return .failure(ReadError.invalidOutput)
            }

            func parseHexOrInt(_ value: Any?) -> Int? {
                if let intVal = value as? Int { return intVal }
                if let strVal = value as? String {
                    let cleaned = strVal.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleaned.lowercased().hasPrefix("0x") {
                        return Int(cleaned.dropFirst(2), radix: 16)
                    }
                    return Int(cleaned)
                }
                return nil
            }

            let cloudFlightProductIDs: Set<Int> = [0x16c4, 0x1723]
            guard let device = devices.first(where: {
                      parseHexOrInt($0["id_vendor"]) == 0x0951
                          && cloudFlightProductIDs.contains(parseHexOrInt($0["id_product"]) ?? -1)
                  }),
                  let battery = device["battery"] as? [String: Any],
                  let rawStatus = battery["status"] as? String else {
                return .success(HeadsetReading(
                    status: .unavailable,
                    level: -1,
                    timeToFullMinutes: nil,
                    timeToEmptyMinutes: nil
                ))
            }

            let state: BatteryStatus
            switch rawStatus {
            case "BATTERY_AVAILABLE": state = .available
            case "BATTERY_CHARGING": state = .charging
            case "BATTERY_UNAVAILABLE": state = .unavailable
            default: return .failure(ReadError.unknownStatus(rawStatus))
            }

            let rawLevel = battery["level"] as? Int ?? -1
            let validLevel = (0...100).contains(rawLevel)
            guard rawLevel == -1 || validLevel || state == .charging else {
                return .failure(ReadError.invalidLevel(rawLevel))
            }

            return .success(HeadsetReading(
                status: state,
                level: validLevel ? rawLevel : -1,
                timeToFullMinutes: battery["time_to_full_min"] as? Int,
                timeToEmptyMinutes: battery["time_to_empty_min"] as? Int
            ))
        } catch {
            return .failure(error)
        }
    }

    private func apply(_ reading: HeadsetReading) {
        let previousStatus = status
        let previousLevel = level
        let wasCharging = status == .charging
        let validLevel = (0...100).contains(reading.level)
        var nextStatus = reading.status
        var nextLevel = reading.level

        if reading.status == .charging {
            nextStatus = .charging
            inferredCharging = false
            risingSamples = 0
            chargePeakLevel = nil
            chargeBaseline = nil
            chargeTrendStartedAt = nil
            if validLevel {
                stableLevel = reading.level
                lastRawLevel = reading.level
            }
            let retainedLevel = stableLevel ?? level
            nextLevel = validLevel ? reading.level : ((0...100).contains(retainedLevel) ? retainedLevel : -1)
        } else if reading.status == .available, validLevel {
            if wasCharging && !inferredCharging {
                // The device's explicit charging flag cleared, so the cable was removed.
                inferredCharging = false
                risingSamples = 0
                chargePeakLevel = nil
                stableLevel = reading.level
                chargeTrendStartedAt = nil
                lastRawLevel = reading.level
                nextStatus = .available
                nextLevel = reading.level
            } else if inferredCharging {
                chargePeakLevel = max(chargePeakLevel ?? reading.level, reading.level)
                if reading.level <= (chargePeakLevel ?? reading.level) - 2 {
