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
    /// Set by `SkinManager.setSkin(_:)`. Every token below reads this, so
    /// switching it (plus `ContentView`'s `.id(skinManager.current)` full
    /// re-render trigger) re-themes every screen without touching the
    /// 80+ existing `PowerCoreTheme.xxx` call sites individually.
    static var activeSkin: AppSkin = .cosmicMeteor

    /// Brand accent — unchanged across both skins on purpose (the Clean
    /// Minimal reference image's own palette kept the same orange).
    static let orange = Color(hex: "FF6A00")

    static var energyBlue: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "00B8FF")
        case .cleanMinimal: return Color(hex: "0090D6")  // deepened for legibility on white
        }
    }

    static var cosmicViolet: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "B15CFF")
        case .cleanMinimal: return Color(hex: "8A3FE0")
        }
    }

    static var magenta: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "FF3CF0")
        case .cleanMinimal: return Color(hex: "D620C7")
        }
    }

    static var toxicGreen: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "32FF84")
        case .cleanMinimal: return Color(hex: "18A653")
        }
    }

    /// Page background.
    static var space: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "080F17")
        case .cleanMinimal: return Color(hex: "F4F5F7")
        }
    }

    /// Card/surface background.
    static var deepSlate: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "141B24")
        case .cleanMinimal: return Color(hex: "E5E7EA")
        }
    }

    static var alert: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "FF453A")
        case .cleanMinimal: return Color(hex: "D6362D")
        }
    }

    /// Primary text/icon color. Replaces raw `.white`/`.black` literals
    /// that don't otherwise adapt when the skin switches.
    static var textPrimary: Color {
        switch activeSkin {
        case .cosmicMeteor: return .white
        case .cleanMinimal: return Color(hex: "222529")
        }
    }

    /// Secondary/muted text.
    static var textSecondary: Color {
        switch activeSkin {
        case .cosmicMeteor: return .white.opacity(0.6)
        case .cleanMinimal: return Color(hex: "B7BCC3")
        }
    }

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
        switch PowerCoreTheme.activeSkin {
        case .cosmicMeteor:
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
        case .cleanMinimal:
            // No photoreal asset needed for this skin -- a soft gradient
            // between the two neutrals from the reference palette reads
            // as "clean" without fabricating new image assets.
            LinearGradient(
                colors: [Color(hex: "FFFFFF"), PowerCoreTheme.space],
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
                Capsule().fill(PowerCoreTheme.textPrimary.opacity(0.08))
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
                    .foregroundStyle(PowerCoreTheme.textPrimary)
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
            artwork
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

    /// The Cosmic skin uses the existing dark meteor artwork; Clean
    /// Minimal has no matching photoreal asset for each Core type (the
    /// reference images for that direction don't have a collectible-Core
    /// concept at all), so it falls back to a clean SF Symbol card using
    /// data the model already has -- upgradeable to real art later
    /// without any architecture change.
    @ViewBuilder
    private var artwork: some View {
        switch PowerCoreTheme.activeSkin {
        case .cosmicMeteor:
            Image(type.assetName)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        case .cleanMinimal:
            RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                .fill(PowerCoreTheme.deepSlate)
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: type.symbol)
                        .font(.system(size: size * 0.36, weight: .semibold))
                        .foregroundStyle(accent)
                )
        }
    }
}

struct PrototypeBanner: View {
    var body: some View {
        Label(
            "Prototype data - connect the nRF52840 firmware to enable live telemetry.",
            systemImage: "wrench.and.screwdriver.fill"
        )
        .font(.caption)
        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.78))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PowerCoreTheme.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PowerCoreTheme.orange.opacity(0.28)))
    }
}
