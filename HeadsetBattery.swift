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
                    self.inferredCharging = false
                    self.risingSamples = 0
                    self.chargePeakLevel = nil
                    self.chargeBaseline = nil
                    self.chargeTrendStartedAt = nil
                    self.lastRawLevel = nil
                    self.status = .unavailable
                    self.level = -1
                    self.lastChecked = Date()
                    self.updatePresentation()
                    self.readError = error.localizedDescription
                    self.detail = "Unable to read headset"
                    let state = SharedBatteryState(
                        status: .unavailable,
                        level: -1,
                        updatedAt: self.lastChecked ?? Date(),
                        timeToFullMinutes: nil,
                        timeToEmptyMinutes: nil,
                        isChargingInferred: false
                    )
                    try? state.write()
                    WidgetCenter.shared.reloadAllTimelines()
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
                    inferredCharging = false
                    risingSamples = 0
                    chargePeakLevel = nil
                    stableLevel = reading.level
                    chargeBaseline = nil
                    chargeTrendStartedAt = nil
                    nextStatus = .available
                    nextLevel = reading.level
                } else {
                    nextStatus = .charging
                    nextLevel = chargeBaseline ?? stableLevel ?? reading.level
                }
                lastRawLevel = reading.level
            } else {
                if let chargeTrendStartedAt,
                   Date().timeIntervalSince(chargeTrendStartedAt) > 60 * 60 {
                    risingSamples = 0
                    chargeBaseline = nil
                    self.chargeTrendStartedAt = nil
                }
                if let lastRawLevel, reading.level > lastRawLevel {
                    if risingSamples == 0 {
                        chargeBaseline = stableLevel ?? lastRawLevel
                        chargeTrendStartedAt = Date()
                    }
                    risingSamples += 1
                    if risingSamples >= 2 || reading.level - (chargeBaseline ?? lastRawLevel) >= 2 {
                        inferredCharging = true
                        chargePeakLevel = reading.level
                        nextStatus = .charging
                        nextLevel = chargeBaseline ?? lastRawLevel
                    } else {
                        nextStatus = .available
                        nextLevel = reading.level
                    }
                } else if let lastRawLevel, reading.level < lastRawLevel {
                    risingSamples = 0
                    chargeBaseline = nil
                    chargeTrendStartedAt = nil
                    stableLevel = reading.level
                    nextStatus = .available
                    nextLevel = reading.level
                } else {
                    nextStatus = .available
                    nextLevel = reading.level
                    if risingSamples == 0 {
                        stableLevel = reading.level
                    }
                }
                lastRawLevel = reading.level
            }
        } else if reading.status == .off {
            inferredCharging = false
            risingSamples = 0
            chargePeakLevel = nil
            chargeBaseline = nil
            chargeTrendStartedAt = nil
            lastRawLevel = nil
            nextStatus = .off
            nextLevel = -1
        } else if reading.status == .unavailable {
            inferredCharging = false
            risingSamples = 0
            chargePeakLevel = nil
            chargeBaseline = nil
            chargeTrendStartedAt = nil
            lastRawLevel = nil
            nextStatus = .unavailable
            nextLevel = -1
        } else if reading.status == .available {
            if inferredCharging {
                nextStatus = .charging
                nextLevel = chargeBaseline ?? stableLevel ?? level
            } else {
                nextStatus = .available
                nextLevel = stableLevel ?? -1
            }
        }

        status = nextStatus
        level = nextLevel
        lastChecked = Date()
        hasReadSuccessfully = true
        readError = nil
        updatePresentation()
        let state = SharedBatteryState(
            status: status,
            level: level,
            updatedAt: lastChecked ?? Date(),
            timeToFullMinutes: reading.timeToFullMinutes,
            timeToEmptyMinutes: reading.timeToEmptyMinutes,
            isChargingInferred: inferredCharging
        )
        do {
            try state.write()
        } catch {
            readError = "Could not update widget data: \(error.localizedDescription)"
            logger.error("Unable to write shared battery state: \(error.localizedDescription, privacy: .public)")
        }

        if status != previousStatus || level != previousLevel {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func updatePresentation() {
        switch status {
        case .charging:
            image = menuIcon(text: level >= 0 ? "\(level)%" : "", charging: true, dim: false)
            detail = level >= 0 ? "Charging · \(level)%" : "Charging"
        case .available:
            image = menuIcon(text: level >= 0 ? "\(level)%" : "", charging: false, dim: false)
            detail = level >= 0 ? "Battery · \(level)%" : "Battery level unavailable"
        case .off:
            image = menuIcon(text: "", charging: false, dim: true)
            detail = "Headset off"
        case .unavailable:
            image = menuIcon(text: "", charging: false, dim: true)
            detail = hasReadSuccessfully ? "Battery unavailable" : "Checking headset…"
        }
    }

    func setPollInterval(_ seconds: Int) {
        guard [30, 60, 300, 900].contains(seconds) else { return }
        pollIntervalSeconds = seconds
        defaults.set(seconds, forKey: pollIntervalKey)
        lastPollStartedAt = nil
        poll(force: true)
    }
}

private enum ReadError: LocalizedError, Sendable {
    case headsetControlNotFound
    case commandFailed(Int32)
    case invalidOutput
    case unknownStatus(String)
    case invalidLevel(Int)

    var errorDescription: String? {
        switch self {
        case .headsetControlNotFound:
            return "headsetcontrol is not installed or is not in the app's PATH."
        case .commandFailed(let code):
            return "headsetcontrol exited with code \(code)."
        case .invalidOutput:
            return "headsetcontrol returned invalid battery data."
        case .unknownStatus(let status):
            return "headsetcontrol returned an unknown status: \(status)."
        case .invalidLevel(let level):
            return "headsetcontrol returned an invalid battery level: \(level)."
        }
    }
}

private func menuIcon(text: String, charging: Bool, dim: Bool) -> NSImage {
    let assetName = charging ? "headphones-charging" : "headphones"
    let base = NSImage(named: assetName)
        ?? NSImage(systemSymbolName: "headphones", accessibilityDescription: nil)
        ?? NSImage(size: NSSize(width: 18, height: 18))
    let iconHeight: CGFloat = 18
    let iconWidth = iconHeight * base.size.width / max(base.size.height, 1)
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
    let textSize = text.isEmpty ? .zero : (text as NSString).size(withAttributes: attributes)
    let totalWidth = iconWidth + (text.isEmpty ? 0 : textSize.width + 3)

    let image = NSImage(size: NSSize(width: totalWidth, height: iconHeight), flipped: false) { _ in
        base.draw(
            in: NSRect(x: 0, y: 0, width: iconWidth, height: iconHeight),
            from: .zero,
            operation: .sourceOver,
            fraction: dim ? 0.4 : 1
        )
        if !text.isEmpty {
            (text as NSString).draw(
                at: NSPoint(x: iconWidth + 3, y: (iconHeight - textSize.height) / 2),
                withAttributes: attributes
            )
        }
        return true
    }
    image.isTemplate = true
    return image
}

private struct MenuContent: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: model.image)
                Text(model.detail).font(.headline)
            }

            if let lastChecked = model.lastChecked {
                Text("Last checked \(lastChecked, style: .relative) ago")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = model.readError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("Check every", selection: Binding(
                get: { model.pollIntervalSeconds },
                set: { model.setPollInterval($0) }
            )) {
                Text("30 seconds").tag(30)
                Text("1 minute").tag(60)
                Text("5 minutes").tag(300)
                Text("15 minutes").tag(900)
            }

            HStack {
                Button("Check now") { model.poll(force: true) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

@main
struct HeadsetBattery: App {
    @StateObject private var model = Model()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(nsImage: model.image)
        }
        .menuBarExtraStyle(.window)
    }
}
