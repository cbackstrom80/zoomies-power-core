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
        case .cleanMinimal: return Color(hex: "F5F5F2")
        }
    }

    /// Card/surface background. Minimal moved to pure white (was a flat
    /// #E5E7EA gray) — paired with `NeonCard`'s new Minimal-only drop
    /// shadow, cards now float on the soft page background the way the
    /// deep-handoff reference screens do, instead of sitting flush.
    static var deepSlate: Color {
        switch activeSkin {
        case .cosmicMeteor: return Color(hex: "141B24")
        case .cleanMinimal: return Color(hex: "FFFFFF")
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
        case .cleanMinimal: return Color(hex: "1C2228")
        }
    }

    /// Secondary/muted text. Darkened from the original #B7BCC3 -- that
    /// tested too low-contrast against the white surface at real size.
    static var textSecondary: Color {
        switch activeSkin {
        case .cosmicMeteor: return .white.opacity(0.6)
        case .cleanMinimal: return Color(hex: "707780")
        }
    }

    /// Lightest text tier -- captions, placeholder-style hints. New in the
    /// deep-handoff token set; Cosmic gets a dimmer white to match the
    /// existing textSecondary/textPrimary spacing.
    static var textTertiary: Color {
        switch activeSkin {
        case .cosmicMeteor: return .white.opacity(0.38)
        case .cleanMinimal: return Color(hex: "9AA1A8")
        }
    }

    /// Hairline card/divider stroke. New in the deep-handoff token set --
    /// used where Minimal needs a visible edge on a white-on-white-ish
    /// surface that Cosmic's contrast-on-dark doesn't need.
    static var border: Color {
        switch activeSkin {
        case .cosmicMeteor: return .white.opacity(0.08)
        case .cleanMinimal: return Color(hex: "E6E7EA")
        }
    }

    // MARK: - Glow states (deep-handoff tokens/glow-states.json)
    //
    // Same 7 colors regardless of skin -- these track real LED/device
    // behavior, not UI chrome, so they don't need a light/dark branch.
    // Used by `BLEManager.ConnectionState.statusColor` below, plus
    // RideModeView's active-riding indicator and GuardianView's crash card.

    /// Device idle but available.
    static let glowIdle = Color(hex: "D9DDE2")
    /// Device paired and healthy.
    static let glowConnected = Color(hex: "31E28B")
    /// Motion active / live ride mode.
    static let glowRide = Color(hex: "FF8A2A")
    /// Guardian protection armed.
    static let glowGuardian = Color(hex: "00B7FF")
    /// Low battery or caution.
    static let glowWarning = Color(hex: "FFB000")
    /// Crash or urgent event.
    static let glowAlert = Color(hex: "FF5A36")
    /// Firmware update / sync in progress.
    static let glowUpdating = Color(hex: "9B5CFF")

    /// `tokens/motion.json`'s `glowPulse` keyframe (scale .96<->1.05,
    /// opacity .72<->1.0 over 1800ms) as a reusable Animation, for
    /// anything that should breathe gently to signal "live" -- e.g. a
    /// connection status dot -- rather than each view picking its own
    /// pulse timing.
    static let glowPulseAnimation = Animation
        .timingCurve(0.22, 1, 0.36, 1, duration: 1.8)
        .repeatForever(autoreverses: true)

    /// Cosmic keeps the friendly SF Rounded look; Minimal's brand notes
    /// explicitly steer away from "decorative or playful novelty fonts,"
    /// so it uses the plain SF Pro (`.default`) design instead.
    static func displayFont(_ size: CGFloat, weight: Font.Weight = .black) -> Font {
        switch activeSkin {
        case .cosmicMeteor: return .system(size: size, weight: weight, design: .rounded)
        case .cleanMinimal: return .system(size: size, weight: weight, design: .default)
        }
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
        case .unknown: return PowerCoreTheme.glowIdle
        case .bluetoothOff: return PowerCoreTheme.glowWarning
        case .scanning, .connecting, .discoveringServices: return PowerCoreTheme.glowUpdating
        case .awaitingPairingConfirmation: return PowerCoreTheme.glowGuardian
        case .connected: return PowerCoreTheme.glowConnected
        case .disconnected: return PowerCoreTheme.glowIdle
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
            // Soft gradient between the deep-handoff token set's two
            // lightest neutrals (surfaceSoft -> background) -- distinct
            // from the pure-white card surfaces, for a touch of depth.
            LinearGradient(
                colors: [Color(hex: "FAFAF8"), PowerCoreTheme.space],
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

    /// `tokens/shadows.json`'s `card` value (`0 10px 30px rgba(20,24,28,.08)`)
    /// -- Minimal only. Cosmic's cards read fine via the border-glow alone
    /// against a near-black page; on Minimal's white-on-#F5F5F2 that same
    /// treatment looked flat without a shadow to lift the card off the page.
    private var minimalShadow: (color: Color, radius: CGFloat, y: CGFloat) {
        (Color(hex: "14181C").opacity(0.08), 15, 10)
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
            .shadow(
                color: PowerCoreTheme.activeSkin == .cleanMinimal ? minimalShadow.color : .clear,
                radius: minimalShadow.radius,
                y: minimalShadow.y
            )
    }
}

struct StatusPill: View {
    let title: String
    let systemImage: String
    let color: Color
    /// Breathes gently via `PowerCoreTheme.glowPulseAnimation` while true --
    /// opt-in per call site for pills that represent a genuinely live state
    /// (e.g. an active BLE connection), not decorative on every pill.
    var pulse: Bool = false
    @State private var isPulsing = false

    var body: some View {
        Label(title.uppercased(), systemImage: systemImage)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .tracking(1.2)
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.35)))
            .scaleEffect(isPulsing ? 1.04 : 1)
            .onAppear { updatePulsing() }
            .onChange(of: pulse) { _, _ in updatePulsing() }
    }

    private func updatePulsing() {
        guard pulse else { isPulsing = false; return }
        withAnimation(PowerCoreTheme.glowPulseAnimation) { isPulsing = true }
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

    /// Hidden under Minimal -- common/rare/epic/legendary is an RPG-collectible
    /// trope the deep-handoff brand notes explicitly steer away from
    /// ("friendly but not childish"). Call sites don't need to know this;
    /// they just always place a RarityBadge and it disappears on its own.
    var body: some View {
        if PowerCoreTheme.activeSkin == .cleanMinimal {
            EmptyView()
        } else {
            Label(rarity.rawValue, systemImage: rarity == .legendary ? "star.fill" : "circle.fill")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(color)
        }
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

    /// The Cosmic skin uses the existing dark meteor artwork, one distinct
    /// render per Core type. Clean Minimal uses the real deep-handoff
    /// product photo (`LightDeviceFloating`) for every Core type -- only
    /// one photoreal render exists at usable resolution, and faking 8
    /// distinct color tints on a photographic shot would look worse than
    /// owning that it's one consistent device. Core identity under
    /// Minimal is carried by the surrounding chrome (accent ring, label,
    /// tagline) rather than the photo itself.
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
                    Image("LightDeviceFloating")
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.1)
                )
                .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                        .stroke(accent.opacity(0.4), lineWidth: 1.5)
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
