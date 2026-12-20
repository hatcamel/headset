import SwiftUI
import WidgetKit
import IOKit.hid

// MARK: - Menu-bar icon (custom SVG assets + optional percent text)

func menuIcon(text: String, charging: Bool, dim: Bool) -> NSImage {
    let name = charging ? "headphones-charging" : "headphones"
    let base = (NSImage(named: name) ?? NSImage(systemSymbolName: "headphones", accessibilityDescription: nil)!)
        .copy() as! NSImage

    let targetH: CGFloat = 18
    let scale = targetH / max(base.size.height, 1)
    let iconW = base.size.width * scale
    let iconH = targetH

    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
    let textSize = text.isEmpty ? .zero : (text as NSString).size(withAttributes: attrs)
    let totalW = iconW + (text.isEmpty ? 0 : textSize.width + 3)

    let img = NSImage(size: NSSize(width: totalW, height: iconH), flipped: false) { _ in
        let rect = NSRect(x: 0, y: 0, width: iconW, height: iconH)
        base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: dim ? 0.4 : 1.0)

        if !text.isEmpty {
            let ty = (iconH - textSize.height) / 2
            (text as NSString).draw(at: NSPoint(x: iconW + 3, y: ty), withAttributes: attrs)
        }
        return true
    }
    img.isTemplate = true
    return img
}

// MARK: - Model

final class Model: ObservableObject {
    @Published var img = menuIcon(text: "", charging: false, dim: true)
    @Published var detail = "Checking…"

    private var busy = false
    private var on = false
    private var lastLine = ""
    private var tick = 0
    private var lastReport = Data()
    private var quietUntil = Date()
    private var hid: IOHIDManager?

    private let vendorID  = 0x0951
    private let productID = 0x16c4

    init() {
        registerWidget()
        poll()
        startHID()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tick += 1
            if self.tick % (self.on ? 1 : 3) == 0 { self.poll() }
        }
    }

    private func registerWidget() {
        guard let url = Bundle.main.builtInPlugInsURL?
            .appendingPathComponent("HeadsetWidget.appex") else { return }
        let path = url.path
        try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: [
            "-c",
            "pluginkit -a '\(path)'; pluginkit -e use -i local.headsetbattery.widget; killall chronod 2>/dev/null"
        ])
    }

    private func startHID() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: vendorID,
            kIOHIDProductIDKey: productID
        ] as CFDictionary)

        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
            IOHIDDeviceRegisterInputReportCallback(device, buf, 256, { ctx, _, _, _, _, report, len in
                let data = Data(bytes: report, count: len)
                let model = Unmanaged<Model>.fromOpaque(ctx!).takeUnretainedValue()
                DispatchQueue.main.async { model.hidPing(data) }
            }, ctx)
        }, Unmanaged.passUnretained(self).toOpaque())

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        hid = manager
    }

    private func hidPing(_ data: Data) {
        let changed = data != lastReport
        lastReport = data
        if changed && !busy && Date() > quietUntil {
            poll()
        }
    }

    func poll() {
        guard !busy else { return }
        busy = true

        DispatchQueue.global().async {
            let result = Self.runHeadsetControl()
            DispatchQueue.main.async {
                self.busy = false
                self.quietUntil = Date().addingTimeInterval(0.5)
                self.apply(status: result?.status, level: result?.level ?? -1)
            }
        }
    }

    private static func runHeadsetControl() -> (status: String, level: Int)? {
        let candidates = [
            "/opt/homebrew/bin/headsetcontrol",
            "/usr/local/bin/headsetcontrol"
        ]
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: bin)
        process.arguments = ["-b", "-o", "json"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let device = (json["devices"] as? [[String: Any]])?.first,
                let battery = device["battery"] as? [String: Any]
            else { return nil }

            let status = battery["status"] as? String ?? "UNKNOWN"
            let level = battery["level"] as? Int ?? -1
            return (status, level)
        } catch {
            return nil
        }
    }

    private func apply(status: String?, level: Int) {
        on = ["BATTERY_CHARGING", "BATTERY_AVAILABLE"].contains(status ?? "")

        switch status {
        case "BATTERY_CHARGING":
            img = menuIcon(text: "", charging: true, dim: false)
            detail = "Charging"
        case "BATTERY_AVAILABLE":
            img = menuIcon(text: "\(level)%", charging: false, dim: false)
            detail = "About \(max(level, 0) * 3 / 10) h left (estimate)"
        default:
            img = menuIcon(text: "", charging: false, dim: true)
            detail = "Headset off"
        }

        let line = "\(on ? (status ?? "OFF") : "OFF") \(level)"
        guard line != lastLine else { return }
        lastLine = line
        try? line.write(toFile: "/Users/Shared/headset.txt", atomically: true, encoding: .utf8)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - App

@main
struct HeadsetBattery: App {
    @StateObject private var model = Model()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            Text(model.detail)
            Divider()
            Button("Refresh") { model.poll() }
            Button("Quit") { NSApp.terminate(nil) }
        } label: {
            Image(nsImage: model.img)
        }
    }
}
