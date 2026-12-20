import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let state: String
    let level: Int
}

struct Provider: TimelineProvider {
    func read() -> Entry {
        let raw = (try? String(contentsOfFile: "/Users/Shared/headset.txt", encoding: .utf8)) ?? ""
        let parts = raw.split(separator: " ")
        guard parts.count == 2 else {
            return Entry(date: Date(), state: "OFF", level: -1)
        }
        return Entry(date: Date(), state: String(parts[0]), level: Int(parts[1]) ?? -1)
    }

    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), state: "BATTERY_AVAILABLE", level: 80)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(read())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [read()], policy: .after(Date().addingTimeInterval(900))))
    }
}

struct WidgetView: View {
    let entry: Entry

    private var isOn: Bool { entry.state == "BATTERY_AVAILABLE" }
    private var isCharging: Bool { entry.state == "BATTERY_CHARGING" }

    var body: some View {
        VStack(spacing: 4) {
            Image(isCharging ? "headphones-charging" : "headphones")
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 28)
                .foregroundStyle(isCharging ? .green : .primary)
                .opacity(isOn || isCharging ? 1 : 0.4)

            Text(label)
                .font(.system(size: isOn ? 34 : 20, weight: .semibold))
                .foregroundStyle(isOn && entry.level <= 20 ? Color.red : Color.primary)

            if isOn {
                Text("~\(max(entry.level, 0) * 3 / 10) h left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var label: String {
        if isOn { return "\(entry.level)%" }
        if isCharging { return "Charging" }
        return "Off"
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
        .description("Shows HyperX / compatible headset battery level.")
        .supportedFamilies([.systemSmall])
    }
}
