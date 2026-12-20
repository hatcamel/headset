import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    let state: SharedBatteryState?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(
            date: Date(),
            state: SharedBatteryState(status: .available, level: 80, updatedAt: Date(),
                                  timeToFullMinutes: nil, timeToEmptyMinutes: nil,
                                  isChargingInferred: false)
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), state: SharedBatteryState.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: Date(), state: SharedBatteryState.read())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(300))))
    }
}

private struct WidgetView: View {
    let entry: Entry

    var body: some View {
        let state = entry.state
        let isCharging = state?.status == .charging
        let isAvailable = state?.status == .available
        let level = state?.level ?? -1

        VStack(spacing: 5) {
            Image(isCharging ? "headphones-charging" : "headphones")
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 28)
                .foregroundStyle(isCharging ? .green : .primary)
                .opacity(state?.status == .off ? 0.4 : 1)

            Text(label(state: state, level: level))
                .font(.system(size: isAvailable ? 34 : 20, weight: .semibold))
                .foregroundStyle(isAvailable && level <= 20 ? .red : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if let state, isCharging, let minutes = state.timeToFullMinutes, minutes > 0 {
                Text("~\(minutes) min to full")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let state, isAvailable, let minutes = state.timeToEmptyMinutes, minutes > 0 {
                Text("~\(minutes) min remaining")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let updatedAt = state?.updatedAt {
                Text("Checked \(updatedAt, style: .relative) ago")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func label(state: SharedBatteryState?, level: Int) -> String {
        guard let state else { return "Waiting" }
        switch state.status {
        case .available: return level >= 0 ? "\(level)%" : "Unknown"
        case .charging: return level >= 0 ? "Charging · \(level)%" : "Charging"
        case .off: return "Off"
        case .unavailable: return "Unavailable"
        }
    }
}

@main
struct HeadsetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HeadsetWidget", provider: Provider()) { entry in
            WidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Headset battery")
        .description("Shows headset charge state, battery level, and last check.")
        .supportedFamilies([.systemSmall])
    }
}
