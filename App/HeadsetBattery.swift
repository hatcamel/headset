import SwiftUI

@main
struct HeadsetBattery: App {
    @StateObject private var model = Model()
    @AppStorage(Setting.showPercentage) private var showPercentage = true

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(nsImage: menuIcon(model.state, showPercentage: showPercentage))
                .accessibilityLabel("Headset battery: \(model.title)")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Draws the menu bar icon: dim with a slash when off, dim with "!" when there is a problem.
func menuIcon(_ state: SharedBatteryState, showPercentage: Bool) -> NSImage {
    var text = ""
    if state.status.isLive {
        if showPercentage, state.level >= 0 { text = "\(state.level)%" }
    } else if state.status != .off {
        text = "!"
    }

    let side: CGFloat = 18
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
    let textSize = text.isEmpty ? .zero : (text as NSString).size(withAttributes: attributes)
    let width = side + (text.isEmpty ? 0 : textSize.width + 3)
    let image = NSImage(size: NSSize(width: width, height: side), flipped: false) { _ in
        NSColor.black.withAlphaComponent(state.status.isLive ? 1 : 0.4).setFill()
        let flip = CGAffineTransform(translationX: 0, y: side).scaledBy(x: 1, y: -1)
        let icon = HeadphonesIcon(charging: state.status == .charging)
            .path(in: CGRect(x: 0, y: 0, width: side, height: side)).applying(flip)
        NSBezierPath(cgPath: icon.cgPath).fill()
        NSColor.black.setStroke()
        if state.status == .off {
            let slash = NSBezierPath()
            slash.move(to: NSPoint(x: 2, y: 16))
            slash.line(to: NSPoint(x: 16, y: 2))
            slash.lineWidth = 1.5
            slash.lineCapStyle = .round
            slash.stroke()
        }
        (text as NSString).draw(at: NSPoint(x: side + 3, y: (side - textSize.height) / 2), withAttributes: attributes)
        return true
    }
    image.isTemplate = true
    return image
}
