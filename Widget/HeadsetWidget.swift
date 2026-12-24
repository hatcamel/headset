import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    let state: SharedBatteryState?

    var isStale: Bool {
        guard let state else { return false }
        return date.timeIntervalSince(state.updatedAt) > SharedBatteryState.staleAfter
    }
}

private struct Provider: TimelineProvider {
    private static let sample = SharedBatteryState(
        status: .available, level: 80, updatedAt: Date(), timeToEmptyMinutes: 1200, deviceName: "Headset")

    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), state: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), state: SharedBatteryState.read() ?? Self.sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: Date(), state: SharedBatteryState.read())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(300))))
    }
}

private struct WidgetView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let state = entry.isStale ? nil : entry.state
        let title = state?.title ?? (entry.isStale ? "Not updated" : "Waiting")
        let ring = BatteryRing(status: state?.status, level: state?.level ?? -1, lineWidth: 8)

        if family == .systemMedium {
            HStack(spacing: 18) {
                ring.frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 3) {
                    titleText(title, large: state?.status == .available)
                    if let time = state?.timeText { Text(time).font(.callout) }
                    if let name = entry.state?.deviceName {
                        Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if let updated = entry.state?.updatedAt {
                        Text("Updated \(updated, format: .dateTime.hour().minute())")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: 6) {
                ring.frame(width: 76, height: 76)
                titleText(title, large: state?.status == .available)
                if let time = state?.timeText {
                    Text(time).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func titleText(_ title: String, large: Bool) -> some View {
        Text(title)
            .font(.system(size: large ? 26 : 16, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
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
        .description("Shows headset charge state and battery level.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
