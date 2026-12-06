import SwiftUI
import WidgetKit

func icon(_ text: String, charging: Bool, dim: Bool) -> NSImage {
    func sym(_ name: String, _ pt: CGFloat) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: pt, weight: .regular))!
    }
    let hp = sym("headphones", 15), bolt = sym("bolt.fill", 8)
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
    let ts = (text as NSString).size(withAttributes: attrs)
    let h: CGFloat = 18, hy = (h - hp.size.height) / 2
    let img = NSImage(size: NSSize(width: hp.size.width + (text.isEmpty ? 0 : ts.width + 3), height: h), flipped: false) { _ in
        hp.draw(at: NSPoint(x: 0, y: hy), from: .zero, operation: .sourceOver, fraction: dim ? 0.4 : 1)
        if charging {
            bolt.draw(at: NSPoint(x: (hp.size.width - bolt.size.width) / 2, y: hy), from: .zero, operation: .sourceOver, fraction: 1)
        }
        (text as NSString).draw(at: NSPoint(x: hp.size.width + 3, y: (h - ts.height) / 2), withAttributes: attrs)
        return true
    }
    img.isTemplate = true
    return img
}

final class Model: ObservableObject {
    @Published var img = icon("", charging: false, dim: true)
    @Published var detail = "Checking…"
    private var busy = false
    private var last = ""

    init() {
        poll()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.poll() }
    }

    func poll() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global().async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/headsetcontrol")
            p.arguments = ["-b", "-o", "json"]
            p.standardOutput = pipe
            var status: String?, level = -1
            if (try? p.run()) != nil,
               let j = try? JSONSerialization.jsonObject(with: pipe.fileHandleForReading.readDataToEndOfFile()) as? [String: Any],
               let b = (j["devices"] as? [[String: Any]])?.first?["battery"] as? [String: Any] {
                status = b["status"] as? String
                level = b["level"] as? Int ?? -1
            }
            DispatchQueue.main.async {
                self.busy = false
                switch status {
                case "BATTERY_CHARGING":
                    self.img = icon("", charging: true, dim: false); self.detail = "Charging"
                case "BATTERY_AVAILABLE":
                    self.img = icon("\(level)%", charging: false, dim: false); self.detail = "About \(level * 3 / 10) h left (estimate)"
                default:
                    self.img = icon("", charging: false, dim: true); self.detail = "Headset off"
                }
                let state = ["BATTERY_CHARGING", "BATTERY_AVAILABLE"].contains(status ?? "") ? status! : "OFF"
                let line = "\(state) \(level)"
                if line != self.last {
                    self.last = line
                    try? line.write(toFile: "/Users/Shared/headset.txt", atomically: true, encoding: .utf8)
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
    }
}

@main
struct HeadsetBattery: App {
    @StateObject var m = Model()
    init() { NSApplication.shared.setActivationPolicy(.accessory) }

    var body: some Scene {
        MenuBarExtra {
            Text(m.detail)
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
        } label: {
            Image(nsImage: m.img)
        }
    }
}
