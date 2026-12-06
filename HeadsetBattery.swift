import SwiftUI
import WidgetKit
import IOKit.hid

func icon(_ text: String, charging: Bool, dim: Bool) -> NSImage {
    func sym(_ name: String, _ pt: CGFloat) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: pt, weight: .regular))!
    }
    let hp = sym("headphones", 15), bolt = sym("bolt.fill", 11)
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
    let ts = (text as NSString).size(withAttributes: attrs)
    let h: CGFloat = 18, hy = (h - hp.size.height) / 2
    let img = NSImage(size: NSSize(width: hp.size.width + (text.isEmpty ? 0 : ts.width + 3), height: h), flipped: false) { _ in
        hp.draw(at: NSPoint(x: 0, y: hy), from: .zero, operation: .sourceOver, fraction: dim ? 0.4 : 1)
        if charging {
            let b = NSPoint(x: hp.size.width - bolt.size.width, y: 0)
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (0, 0)] as [(CGFloat, CGFloat)] {
                bolt.draw(at: NSPoint(x: b.x + dx, y: b.y + dy), from: .zero, operation: .destinationOut, fraction: 1)
            }
            bolt.draw(at: b, from: .zero, operation: .sourceOver, fraction: 1)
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
    private var busy = false, on = false, last = "", tick = 0, lastReport = Data(), quiet = Date()
    private var hid: IOHIDManager?

    init() {
        // Register the widget with macOS, so no Terminal step is needed after an install.
        let widget = Bundle.main.builtInPlugInsURL!.appendingPathComponent("HeadsetWidget.appex").path
        try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c",
            "pluginkit -a '\(widget)'; pluginkit -e use -i local.headsetbattery.widget; killall chronod"])
        poll()
        listen()
        // The dongle reports power on/off, not the charger: read every 3 s while on, every 9 s while off.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            s.tick += 1
            if s.tick % (s.on ? 1 : 3) == 0 { s.poll() }
        }
    }

    func listen() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: 0x0951, kIOHIDProductIDKey: 0x16c4] as CFDictionary)
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, dev in
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
            IOHIDDeviceRegisterInputReportCallback(dev, buf, 256, { ctx, _, _, _, _, report, len in
                let d = Data(bytes: report, count: len)
                let model = Unmanaged<Model>.fromOpaque(ctx!).takeUnretainedValue()
                DispatchQueue.main.async { model.ping(d) }
            }, ctx)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        hid = m
    }

    // A report that differs from the last one means the headset state changed (power on or off).
    func ping(_ d: Data) {
        let changed = d != lastReport
        lastReport = d
        if changed && !busy && Date() > quiet { poll() }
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
                self.quiet = Date().addingTimeInterval(0.5)
                self.on = ["BATTERY_CHARGING", "BATTERY_AVAILABLE"].contains(status ?? "")
                switch status {
                case "BATTERY_CHARGING":
                    self.img = icon("", charging: true, dim: false); self.detail = "Charging"
                case "BATTERY_AVAILABLE":
                    self.img = icon("\(level)%", charging: false, dim: false); self.detail = "About \(level * 3 / 10) h left (estimate)"
                default:
                    self.img = icon("", charging: false, dim: true); self.detail = "Headset off"
                }
                let line = "\(self.on ? status! : "OFF") \(level)"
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
