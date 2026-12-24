import Charts
import SwiftUI

struct MenuContent: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let help { helpBox(help) }
            if model.state.status.isLive { turnOff }
            if model.showSettings {
                SettingsView(model: model)
            } else {
                HistoryChart(samples: model.history.samples, isLive: model.state.status.isLive)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 320)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.menuOpened()
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            BatteryRing(status: model.state.status, level: model.state.level)
                .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(.title3.weight(.semibold))
                if let time = model.state.timeText {
                    Text(time).font(.callout)
                }
                if let name = model.state.deviceName {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var turnOff: some View {
        if model.turningOff {
            HStack {
                Text("Waiting for the headset to turn off. Do not play audio to it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") { model.setTurningOff(false) }
            }
        } else {
            Button("Let headset turn off") { model.setTurningOff(true) }
                .help("Stops the sound to the headset. The headset then turns itself off after some minutes.")
        }
    }

    private var help: String? {
        if let problem = model.problem { return problem }
        guard model.hasChecked, model.state.status == .disconnected else { return nil }
        return "Connect the USB dongle of the headset."
    }

    private func helpBox(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if model.problem == HeadsetReader.notInstalled {
                Button("Copy install command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(HeadsetReader.installCommand, forType: .string)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.15), in: .rect(cornerRadius: 8))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { model.poll() } label: {
                Image(systemName: "arrow.clockwise").opacity(model.busy ? 0 : 1)
                    .overlay { if model.busy { ProgressView().controlSize(.small) } }
            }
            .disabled(model.busy)
            .keyboardShortcut("r")
            .help("Check now")
            .accessibilityLabel("Check now")
            if model.hasChecked {
                Text("Updated \(model.state.updatedAt, format: .dateTime.hour().minute())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.showSettings.toggle() } label: {
                Image(systemName: model.showSettings ? "chart.xyaxis.line" : "gearshape")
            }
            .keyboardShortcut(",")
            .help(model.showSettings ? "Show history" : "Settings")
            .accessibilityLabel(model.showSettings ? "Show history" : "Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .keyboardShortcut("q")
                .help("Quit")
                .accessibilityLabel("Quit")
        }
        .buttonStyle(.borderless)
    }
}

struct HistoryChart: View {
    let samples: [BatterySample]
    let isLive: Bool
    @AppStorage("historyDays") private var days = 1

    private struct Point: Identifiable {
        let id: Int
        let sample: BatterySample
        let line: Int
        let change: BatterySample.Change

        var color: Color {
            switch change {
            case .use: return .accentColor
            case .charge, .chargeWhileOff: return .green
            case .off: return .secondary
            }
        }

        var isDashed: Bool { change == .off || change == .chargeWhileOff }
    }

    /// Starts a new line each time the change between samples is of a different kind.
    private func points(from start: Date, to now: Date) -> [Point] {
        var visible = samples.filter { $0.date >= start }
        // Continue the line to the present while the headset is off.
        if !isLive, let last = samples.last {
            visible.append(BatterySample(date: now, level: last.level, charging: false, afterOff: true))
        }
        var points: [Point] = []
        for (old, new) in zip(visible, visible.dropFirst()) {
            let change = BatterySample.change(from: old, to: new)
            if points.last?.change != change {
                let line = (points.last?.line ?? -1) + 1
                points.append(Point(id: points.count, sample: old, line: line, change: change))
            }
            points.append(Point(id: points.count, sample: new, line: points[points.count - 1].line, change: change))
        }
        return points
    }

    var body: some View {
        let now = Date()
        let start = now.addingTimeInterval(-Double(days) * 24 * 60 * 60)
        let points = points(from: start, to: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Picker("Range", selection: $days) {
                    Text("24 h").tag(1)
                    Text("7 days").tag(7)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Chart(points) { point in
                LineMark(
                    x: .value("Time", point.sample.date),
                    y: .value("Battery", point.sample.level),
                    series: .value("Line", point.line)
                )
                .foregroundStyle(point.color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: point.isDashed ? [2, 5] : []))
            }
            .chartXScale(domain: start...now)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine()
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: days == 1 ? .dateTime.hour().minute() : .dateTime.weekday())
                }
            }
            .frame(height: 110)
            .accessibilityLabel("Battery history")
            .overlay {
                if points.isEmpty {
                    Text("The app is collecting data.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Label("In use", systemImage: "minus").foregroundStyle(Color.accentColor)
                Label("Charging", systemImage: "minus").foregroundStyle(.green)
                Label("Headset off", systemImage: "ellipsis").foregroundStyle(.secondary)
            }
            .font(.caption)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: Model
    @AppStorage(Setting.interval) private var interval = 60
    @AppStorage(Setting.showPercentage) private var showPercentage = true
    @AppStorage(Setting.lowAlert) private var lowAlert = true
    @AppStorage(Setting.lowLevel) private var lowLevel = 20
    @AppStorage(Setting.chargedAlert) private var chargedAlert = true
    @AppStorage(Setting.keepOn) private var keepOn = Setting.KeepOn.charging.rawValue

    var body: some View {
        VStack(spacing: 10) {
            row("Launch at login") {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            }
            row("Show percentage in menu bar") { Toggle("Show percentage in menu bar", isOn: $showPercentage) }
            row("Check every") {
                Picker("Check every", selection: $interval) {
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                }
                .fixedSize()
                .onChange(of: interval) { model.poll() }
            }
            row("Keep headset on") {
                Picker("Keep headset on", selection: $keepOn) {
                    Text("Never").tag(Setting.KeepOn.never.rawValue)
                    Text("While charging").tag(Setting.KeepOn.charging.rawValue)
                    Text("Always").tag(Setting.KeepOn.always.rawValue)
                }
                .fixedSize()
                .onChange(of: keepOn) { model.updateKeepAwake() }
            }
            if keepOn != Setting.KeepOn.never.rawValue {
                Text("Plays an inaudible tone to the headset. This also keeps the Mac awake.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            row("Low battery alert") { Toggle("Low battery alert", isOn: $lowAlert) }
            row("Alert at") {
                Picker("Alert at", selection: $lowLevel) {
                    ForEach([10, 15, 20, 30, 40], id: \.self) { Text("\($0)%").tag($0) }
                }
                .fixedSize()
                .disabled(!lowAlert)
            }
            row("Charged alert") { Toggle("Charged alert", isOn: $chargedAlert) }
            if model.notificationsDenied, lowAlert || chargedAlert {
                HStack {
                    Text("macOS blocks alerts from this app.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer()
            control().labelsHidden()
        }
    }
}
