import Foundation

enum BatteryStatus: String, Codable, Sendable {
    case available
    case charging
    case off
    case unavailable
}

struct SharedBatteryState: Codable, Equatable {
    var status: BatteryStatus
    var level: Int
    var updatedAt: Date
    var timeToFullMinutes: Int?
    var timeToEmptyMinutes: Int?
    var isChargingInferred: Bool?

    static var fileURL: URL {
        URL(fileURLWithPath: "/Users/Shared/headset-battery.json")
    }

    static func read() -> SharedBatteryState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(SharedBatteryState.self, from: data)
    }

    func write() throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: Self.fileURL, options: .atomic)
    }
}
