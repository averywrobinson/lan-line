import SwiftUI
import AppKit
import LanLineCore

/// The connection-trouble alert (beta.14): one plain sentence under the title when a paired computer has been out of
/// reach for 30 s and the facts point at a cause. × hides it until the problem or the network changes.
struct TroubleBanner: View {
    let diagnosis: ConnectionDoctor.Diagnosis
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: fs(12)))
                .foregroundStyle(Color(nsColor: .systemOrange))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(diagnosis.message)
                    .font(.system(size: fs(11.5)))
                    .foregroundStyle(p.text)
                    .fixedSize(horizontal: false, vertical: true)
                if diagnosis.action == .openNetworkSettings {
                    Button("Open Network Settings") { TroubleBanner.openNetworkSettings() }
                        .buttonStyle(.link).font(.system(size: fs(11)))
                }
            }
            Spacer(minLength: 4)
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: fs(9), weight: .bold)).foregroundStyle(p.textSecondary) }
                .buttonStyle(.plain).help("Hide this until something changes").accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .chrome(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connection problem: \(diagnosis.message)")
    }

    static func openNetworkSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { NSWorkspace.shared.open(u) }
    }
}
