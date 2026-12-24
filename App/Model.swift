import AppKit
import ServiceManagement
import UserNotifications
import WidgetKit
import os

private let logger = Logger(subsystem: "local.headsetbattery", category: "app")

/// Keys and defaults of the user settings.
enum Setting {
    static let interval = "pollIntervalSeconds"
    static let showPercentage = "showPercentage"
    static let lowAlert = "lowBatteryAlert"
    static let lowLevel = "lowBatteryLevel"
    static let chargedAlert = "chargedAlert"
    static let keepOn = "keepHeadsetOn"

    enum KeepOn: String { case never, charging, always }

    static let defaults: [String: Any] = [
        interval: 60, showPercentage: true, lowAlert: true, lowLevel: 20, chargedAlert: true,
        keepOn: KeepOn.charging.rawValue
    ]
}

@MainActor
final class Model: ObservableObject {
    @Published private(set) var state = SharedBatteryState(status: .unavailable, level: -1, updatedAt: .distantPast)
    @Published private(set) var problem: String?
    @Published private(set) var busy = false
    @Published private(set) var history = BatteryHistory.load()
    @Published private(set) var notificationsDenied = false
    @Published var showSettings = false
    /// True after the user selects "Let headset turn off", until the headset is off.
    @Published private(set) var turningOff = false
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var tracker = ChargeTracker()
    private var timer: Timer?
    private var missedRead = false
    private let keepAwake = KeepAwake()
    private var audioName: String?
    private var soundMoved = false
    private var chargingSince: Date?
    private var lastInferredChargeAt = Date.distantPast
    private let defaults = UserDefaults.standard
    private let lowAlertSentKey = "lowBatteryAlertSent"

    init() {
        defaults.register(defaults: Setting.defaults)
        if let cached = SharedBatteryState.read() {
            state = cached
            tracker = ChargeTracker(level: cached.level, isInferred: cached.isChargingInferred ?? false)
        }
        registerWidget()
        requestNotifications()
        WidgetCenter.shared.reloadAllTimelines()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.schedule(after: 5) } // USB needs a moment after wake.
        }
        poll()
    }

    var hasChecked: Bool { state.updatedAt > .distantPast }

    var title: String {
        if !hasChecked { return "Checking headset…" }
        switch state.status {
        case .available: return state.level >= 0 ? "Battery \(state.level)%" : "Battery level unknown"
        case .charging: return state.level >= 0 ? "Charging from \(state.level)%" : "Charging"
        case .off: return "Headset off"
        case .disconnected: return "Dongle not connected"
        case .unavailable: return "Cannot read headset"
        }
    }

    // MARK: - Polling

    private var pollInterval: TimeInterval {
        if missedRead { return 5 }
        let chosen = max(TimeInterval(defaults.integer(forKey: Setting.interval)), 30)
        switch state.status {
        case .off: return max(chosen, 60)
        case .charging: return min(chosen, 30)
        default: return tracker.needsFastPolling ? min(chosen, 30) : chosen
        }
    }

    private func schedule(after interval: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = interval / 10
    }

    func poll() {
        guard !busy else { return }
        busy = true
        Task {
            let reading = await Task.detached { HeadsetReader.read() }.value
            busy = false
            apply(reading)
            schedule(after: pollInterval)
        }
    }

    /// Checks again when the menu opens, unless the data is fresh.
    func menuOpened() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        updateNotificationStatus()
        if Date().timeIntervalSince(state.updatedAt) > 10 { poll() }
    }

    private func apply(_ reading: HeadsetReading) {
        // Keep the last good reading after one miss. Show a second miss in a row.
        missedRead = !reading.status.isLive && state.status.isLive && !missedRead
        if missedRead { return }

        let old = state
        let wasInferred = tracker.isInferred
        let (status, level) = tracker.update(reading)
        let now = Date()

        if status.isLive, level >= 0,
           history.add(BatterySample(date: now, level: level, charging: status == .charging,
                                     afterOff: old.status.isLive ? nil : true)) {
            do { try history.save() } catch {
                logger.error("Unable to save history: \(error.localizedDescription, privacy: .public)")
            }
        }
        state = SharedBatteryState(
            status: status,
            level: level,
            updatedAt: now,
            timeToFullMinutes: reading.timeToFullMinutes,
            timeToEmptyMinutes: status == .available ? reading.timeToEmptyMinutes ?? history.minutesLeft() : nil,
            isChargingInferred: tracker.isInferred,
            deviceName: reading.deviceName ?? old.deviceName
        )
        problem = reading.problem
        if let problem { logger.error("Read failed: \(problem, privacy: .public)") }
        do { try state.write() } catch {
            problem = "Cannot update the widget: \(error.localizedDescription)"
            logger.error("Unable to write widget data: \(error.localizedDescription, privacy: .public)")
        }
        if status != old.status || level != old.level
            || now.timeIntervalSince(old.updatedAt) > SharedBatteryState.staleAfter {
            WidgetCenter.shared.reloadAllTimelines()
        }

        audioName = reading.audioName ?? audioName
        chargingSince = status == .charging ? chargingSince ?? now : nil
        if status == .off || status == .disconnected { turningOff = false }
        if status.isLive, !turningOff { returnSound() }
        updateKeepAwake()

        if wasInferred || tracker.isInferred { lastInferredChargeAt = now }
        alertIfLow()
        alertIfCharged(reading, old: old)
    }

    /// Stops the sound to the headset, so that its own timer turns it off. There is no known power-off command.
    func setTurningOff(_ on: Bool) {
        turningOff = on
        if on {
            soundMoved = KeepAwake.moveSound(toHeadset: false, device: audioName)
        } else {
            returnSound()
        }
        updateKeepAwake()
    }

    private func returnSound() {
        guard soundMoved else { return }
        soundMoved = false
        _ = KeepAwake.moveSound(toHeadset: true, device: audioName)
    }

    /// Stops after 4 hours of charging, because playing audio also keeps the Mac awake.
    func updateKeepAwake() {
        let on: Bool
        switch Setting.KeepOn(rawValue: defaults.string(forKey: Setting.keepOn) ?? "") ?? .never {
        case .never: on = false
        case .charging: on = chargingSince.map { Date().timeIntervalSince($0) < 4 * 60 * 60 } ?? false
        case .always: on = state.status.isLive
        }
        do { try keepAwake.update(on: on && !turningOff, device: audioName) } catch {
            logger.error("Unable to keep the headset on: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Alerts

    private func alertIfLow() {
        let limit = defaults.integer(forKey: Setting.lowLevel)
        if state.status == .charging || state.level >= limit + 5 {
            defaults.set(false, forKey: lowAlertSentKey)
        }
        guard state.status == .available, (0...limit).contains(state.level),
              defaults.bool(forKey: Setting.lowAlert), !defaults.bool(forKey: lowAlertSentKey) else { return }
        defaults.set(true, forKey: lowAlertSentKey)
        notify("Headset battery is low", "\(state.level)% left. Connect the charging cable.")
    }

    private func alertIfCharged(_ reading: HeadsetReading, old: SharedBatteryState) {
        guard defaults.bool(forKey: Setting.chargedAlert), reading.status == .charging else { return }
        if reading.reportsChargingLate {
            // The Cloud Flight starts to report "charging" only at a high voltage, near a full charge.
            if Date().timeIntervalSince(lastInferredChargeAt) < 3 * 60 * 60 {
                lastInferredChargeAt = .distantPast
                notify("Headset is almost charged", "The battery is near its full voltage.")
            }
        } else if reading.level == 100, old.status == .charging, old.level < 100 {
            notify("Headset is charged", "You can disconnect the cable.")
        }
    }

    private func requestNotifications() {
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                logger.error("Notifications not allowed: \(error.localizedDescription, privacy: .public)")
            }
            updateNotificationStatus()
        }
    }

    private func updateNotificationStatus() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsDenied = settings.authorizationStatus != .authorized
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "battery", content: content, trigger: nil)
        ) { error in
            if let error { logger.error("Alert failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    // MARK: - System integration

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Cannot change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func registerWidget() {
        guard let path = Bundle.main.builtInPlugInsURL?.appending(path: "HeadsetWidget.appex").path else { return }
        Task.detached {
            // Enable only once, so a widget that the user disables stays disabled.
            let enabledKey = "widgetEnabledOnce"
            guard Self.pluginkit("-a", path), !UserDefaults.standard.bool(forKey: enabledKey) else { return }
            if Self.pluginkit("-e", "use", "-i", "local.headsetbattery.widget") {
                UserDefaults.standard.set(true, forKey: enabledKey)
            }
        }
    }

    nonisolated private static func pluginkit(_ arguments: String...) -> Bool {
        do {
            let process = try Process.run(URL(fileURLWithPath: "/usr/bin/pluginkit"), arguments: arguments)
            process.waitUntilExit()
            if process.terminationStatus == 0 { return true }
            logger.error("pluginkit failed (exit code \(process.terminationStatus))")
        } catch {
            logger.error("pluginkit failed: \(error.localizedDescription, privacy: .public)")
        }
        return false
    }
}
