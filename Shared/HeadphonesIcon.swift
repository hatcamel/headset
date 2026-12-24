import SwiftUI

/// The app icon as a vector shape, drawn on a 24-point grid. It stays sharp at all sizes.
struct HeadphonesIcon: Shape {
    var charging = false

    func path(in rect: CGRect) -> Path {
        var icon = Path()
        icon.move(to: CGPoint(x: 3, y: 18))
        icon.addLine(to: CGPoint(x: 3, y: 12))
        icon.addArc(center: CGPoint(x: 12, y: 12), radius: 9,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        icon.addLine(to: CGPoint(x: 21, y: 18))
        for x in [3.0, 16.0] {
            icon.addRoundedRect(in: CGRect(x: x, y: 14, width: 5, height: 7),
                                cornerSize: CGSize(width: 2.5, height: 2.5))
        }
        if charging {
            icon.addLines([CGPoint(x: 12.33, y: 15), CGPoint(x: 14, y: 12),
                           CGPoint(x: 10, y: 12), CGPoint(x: 11.67, y: 9)])
        }
        let side = min(rect.width, rect.height)
        return icon
            .strokedPath(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .applying(CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
                .scaledBy(x: side / 24, y: side / 24))
    }
}
