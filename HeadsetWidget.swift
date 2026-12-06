import WidgetKit
import SwiftUI

struct Entry: TimelineEntry {
    let date = Date()
    let state: String
    let level: Int
}

struct Provider: TimelineProvider {
    func read() -> Entry {
        let p = ((try? String(contentsOfFile: "/Users/Shared/headset.txt", encoding: .utf8)) ?? "").split(separator: " ")
        return p.count == 2 ? Entry(state: String(p[0]), level: Int(p[1]) ?? -1) : Entry(state: "OFF", level: -1)
    }
    func placeholder(in c: Context) -> Entry { Entry(state: "BATTERY_AVAILABLE", level: 80) }
    func getSnapshot(in c: Context, completion: @escaping (Entry) -> Void) { completion(read()) }
    func getTimeline(in c: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [read()], policy: .after(Date().addingTimeInterval(900))))
    }
}

struct WidgetView: View {
    let e: Entry
    var body: some View {
        let on = e.state == "BATTERY_AVAILABLE", chg = e.state == "BATTERY_CHARGING"
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                Image(systemName: "headphones")
                if chg { Image(systemName: "bolt.fill").foregroundStyle(.green) }
            }.font(.title2)
            Text(on ? "\(e.level)%" : chg ? "Charging" : "Off")
                .font(.system(size: on ? 34 : 20, weight: .semibold))
                .foregroundStyle(on && e.level <= 20 ? Color.red : Color.primary)
            if on { Text("~\(e.level * 3 / 10) h left").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

@main
struct HeadsetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HeadsetWidget", provider: Provider()) {
            WidgetView(e: $0).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Headset battery")
        .supportedFamilies([.systemSmall])
    }
}
