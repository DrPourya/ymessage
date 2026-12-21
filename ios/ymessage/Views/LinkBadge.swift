import SwiftUI
@_spi(YMApp) import YMCore

/// What carries the current call: Wi-Fi (high quality) or Bluetooth (low quality).
struct LinkQualityBadge: View {
    let overWifi: Bool

    /// Nil while there is no link or the call is not talking yet.
    init?(callState: String, link: YMLink.State) {
        guard callState == "active" || callState == "holding", case .connected(let transport) = link else { return nil }
        overWifi = transport == "wifi"
    }

    var body: some View {
        HStack(spacing: 6) {
            if overWifi {
                Image(systemName: "wifi")
            } else {
                BluetoothShape().stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 7, height: 13)
            }
            Text(overWifi ? String(localized: "High Quality") : String(localized: "Low Quality"))
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(overWifi ? Color.green : Color.orange)   // theme: ok, status colours
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(overWifi ? Text("Wi-Fi, High Quality") : Text("Bluetooth, Low Quality"))
        .accessibilityIdentifier("incall.link")
    }
}

/// SF Symbols has no Bluetooth mark, so it is drawn.
private struct BluetoothShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0, 0.25), (1, 0.75), (0.5, 1), (0.5, 0), (1, 0.25), (0, 0.75)]
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
        return path
    }
}
