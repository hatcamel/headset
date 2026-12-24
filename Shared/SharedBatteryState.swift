import SwiftUI

enum BatteryStatus: String, Codable, Sendable {
    case available
    case charging
    case off
    case disconnected
    case unavailable

    var isLive: Bool { self == .available || self == .charging }
}

/// The state that the app writes and the sandboxed widget reads.
struct SharedBatteryState: Codable, Equatable {
    var status: BatteryStatus
    var level: Int
    var updatedAt: Date
    var timeToFullMinutes: Int?
    var timeToEmptyMinutes: Int?
    var isChargingInferred: Bool?
    var deviceName: String?

    /// Twice the longest poll interval (15 minutes).
    static let staleAfter: TimeInterval = 30 * 60
    static let fileURL = URL(fileURLWithPath: "/Users/Shared/headset-battery.json")

    static func read() -> SharedBatteryState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(SharedBatteryState.self, from: data)
    }

    func write() throws {
        try JSONEncoder().encode(self).write(to: Self.fileURL, options: .atomic)
    }

    var title: String {
        switch status {
        case .available: return level >= 0 ? "\(level)%" : "Level unknown"
        case .charging: return "Charging"
        case .off: return "Headset off"
        case .disconnected: return "No dongle"
        case .unavailable: return "Unavailable"
        }
    }

    var timeText: String? {
        if status == .charging, let minutes = timeToFullMinutes, minutes > 0 {
            return "\(Self.duration(minutes)) to full"
        }
        if status == .available, let minutes = timeToEmptyMinutes, minutes > 0 {
            return "About \(Self.duration(minutes)) left"
        }
        return nil
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(Int((Double(minutes) / 60).rounded())) h"
    }
}

/// Battery ring with the headphones icon in its center. The menu and the widget use it.
struct BatteryRing: View {
    let status: BatteryStatus?
    let level: Int
    var lineWidth: CGFloat = 6

    private var color: Color {
        if status == .charging { return .green }
        switch level {
        case ...20: return .red
        case ...40: return .orange
        default: return .green
        }
    }

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            if status?.isLive == true, level >= 0 {
                Circle()
                    .trim(from: 0, to: CGFloat(level) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            GeometryReader { geometry in
                HeadphonesIcon(charging: status == .charging)
                    .padding(geometry.size.width * 0.25)
            }
            .opacity(status?.isLive == true ? 1 : 0.4)
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}
