import SwiftUI
import Foundation

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&value)
        let red, green, blue, alpha: UInt64
        switch clean.count {
        case 8:
            red = value >> 24
            green = value >> 16 & 0xFF
            blue = value >> 8 & 0xFF
            alpha = value & 0xFF
        default:
            red = value >> 16
            green = value >> 8 & 0xFF
            blue = value & 0xFF
            alpha = 255
        }
        self.init(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            opacity: Double(alpha) / 255
        )
    }
}

enum PowerCoreTheme {
    static let orange = Color(hex: "FF6A00")
    static let energyBlue = Color(hex: "00B8FF")
    static let cosmicViolet = Color(hex: "B15CFF")
    static let magenta = Color(hex: "FF3CF0")
    static let toxicGreen = Color(hex: "32FF84")
    static let space = Color(hex: "080F17")
    static let deepSlate = Color(hex: "141B24")
    static let alert = Color(hex: "FF453A")

    static func displayFont(_ size: CGFloat, weight: Font.Weight = .black) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Single source of truth for how a connection state reads visually — CoreHomeView's
/// status pill and DeviceConnectView's status card both defer to this instead of
/// maintaining their own switches, which had drifted out of sync with each other.
/// Titles stay per-screen (a home-tab pill wants a short label, the connect screen
/// wants a full sentence), only icon/color are shared.
extension BLEManager.ConnectionState {
    var statusIcon: String {
        switch self {
        case .unknown: return "link"
        case .bluetoothOff: return "bolt.slash.fill"
        case .scanning, .connecting, .discoveringServices: return "dot.radiowaves.left.and.right"
        case .awaitingPairingConfirmation: return "sparkles"
        case .connected: return "checkmark.circle.fill"
        case .disconnected: return "link"
        }
    }

    var statusColor: Color {
        switch self {
        case .unknown: return PowerCoreTheme.energyBlue
        case .bluetoothOff: return PowerCoreTheme.alert
        case .scanning, .connecting, .discoveringServices: return PowerCoreTheme.energyBlue
        case .awaitingPairingConfirmation: return PowerCoreTheme.cosmicViolet
        case .connected: return PowerCoreTheme.toxicGreen
        case .disconnected: return PowerCoreTheme.orange
        }
    }
}

struct PowerCoreBackground: View {
    var body: some View {
        ZStack {
            Image("CosmicBackground")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
            LinearGradient(
                colors: [
                    Color.black.opacity(0.06),
                    PowerCoreTheme.space.opacity(0.48),
                    Color.black.opacity(0.88)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }
}

struct NeonCard<Content: View>: View {
    var accent: Color
    var padding: CGFloat
    let content: Content

    init(
        accent: Color = PowerCoreTheme.energyBlue,
        padding: CGFloat = 16,
        @ViewBuilder content: () -> Content
    ) {
        self.accent = accent
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(PowerCoreTheme.deepSlate.opacity(0.78))
                    .background(.ultraThinMaterial.opacity(0.15))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [accent.opacity(0.7), .white.opacity(0.08), accent.opacity(0.16)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }
}

struct StatusPill: View {
    let title: String
    let systemImage: String
    let color: Color

    var body: some View {
        Label(title.uppercased(), systemImage: systemImage)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .tracking(1.2)
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.35)))
    }
}

struct EnergyBar: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.08))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.75), color, .white.opacity(0.9)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 10)
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    let systemImage: String
    let color: Color

    var body: some View {
        NeonCard(accent: color, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label(title.uppercased(), systemImage: systemImage)
                    .font(.caption2.bold())
                    .tracking(1)
                    .foregroundStyle(color)
                Text(value)
                    .font(PowerCoreTheme.displayFont(24, weight: .bold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PrimaryGlowButtonStyle: ButtonStyle {
    var color: Color = PowerCoreTheme.orange

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                LinearGradient(
                    colors: [color.opacity(configuration.isPressed ? 0.65 : 1), color.opacity(0.6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.22)))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct RarityBadge: View {
    let rarity: CoreProfile.Rarity

    private var color: Color {
        switch rarity {
        case .common: return .gray
        case .rare: return PowerCoreTheme.energyBlue
        case .epic: return PowerCoreTheme.cosmicViolet
        case .legendary: return PowerCoreTheme.orange
        }
    }

    var body: some View {
        Label(rarity.rawValue, systemImage: rarity == .legendary ? "star.fill" : "circle.fill")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(color)
    }
}

struct CoreArtView: View {
    let type: CoreProfile.CoreType
    var size: CGFloat = 230
    var animated = true
    @State private var pulsing = false

    var accent: Color { Color(hex: type.accentHex) }

    var body: some View {
        ZStack {
            Circle()
                .fill(accent.opacity(0.18))
                .frame(width: size * 0.86, height: size * 0.86)
                .blur(radius: 24)
                .scaleEffect(pulsing ? 1.12 : 0.94)
            Image(type.assetName)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .shadow(color: accent.opacity(0.75), radius: pulsing ? 28 : 14)
            Circle()
                .stroke(accent.opacity(0.35), lineWidth: 1)
                .frame(width: size * 1.03, height: size * 1.03)
                .scaleEffect(pulsing ? 1.04 : 0.97)
        }
        .onAppear {
            guard animated else { return }
            withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
        .accessibilityLabel(type.rawValue)
    }
}

struct PrototypeBanner: View {
    var body: some View {
        Label(
            "Prototype data - connect the nRF52840 firmware to enable live telemetry.",
            systemImage: "wrench.and.screwdriver.fill"
        )
        .font(.caption)
        .foregroundStyle(.white.opacity(0.78))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PowerCoreTheme.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PowerCoreTheme.orange.opacity(0.28)))
    }
}
