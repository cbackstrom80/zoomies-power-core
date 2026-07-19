import SwiftUI

struct RideModeView: View {
    @EnvironmentObject private var game: GameState

    private var accent: Color { Color(hex: game.profile.type.accentHex) }

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("RIDE MODE")
                                    .font(PowerCoreTheme.displayFont(28))
                                Text(game.isRiding ? "CORE ONLINE" : "READY FOR MOTION")
                                    .font(.caption.bold())
                                    .tracking(1.5)
                                    .foregroundStyle(game.isRiding ? PowerCoreTheme.toxicGreen : PowerCoreTheme.textPrimary.opacity(0.58))
                            }
                            Spacer()
                            StatusPill(
                                title: game.isRiding ? "Live" : "Standby",
                                systemImage: game.isRiding ? "wave.3.right" : "pause.fill",
                                color: game.isRiding ? PowerCoreTheme.toxicGreen : .gray
                            )
                        }
                        .padding(.top, 12)

                        SpeedGauge(speed: game.currentSpeedKPH, accent: accent)
                            .padding(.vertical, 4)

                        HStack(spacing: 12) {
                            MetricTile(
                                title: "Charge",
                                value: "\(Int(game.profile.energyProgress * 100))%",
                                systemImage: "battery.75percent",
                                color: PowerCoreTheme.toxicGreen
                            )
                            MetricTile(
                                title: "Resonance",
                                value: resonanceLabel,
                                systemImage: "waveform.path.ecg",
                                color: PowerCoreTheme.cosmicViolet
                            )
                        }

                        NeonCard(accent: accent) {
                            HStack {
                                rideValue(title: "RIDE TIME", value: formattedTime)
                                Divider().overlay(PowerCoreTheme.textPrimary.opacity(0.15))
                                rideValue(title: "DISTANCE", value: String(format: "%.2f KM", game.rideDistanceKM))
                                Divider().overlay(PowerCoreTheme.textPrimary.opacity(0.15))
                                rideValue(title: "MAX", value: String(format: "%.0f KPH", game.maxSpeedKPH))
                            }
                        }

                        Button {
                            if game.isRiding { game.endRide() } else { game.startRide() }
                        } label: {
                            Label(game.isRiding ? "END RIDE" : "START RIDE", systemImage: game.isRiding ? "stop.fill" : "bolt.fill")
                        }
                        .buttonStyle(PrimaryGlowButtonStyle(color: game.isRiding ? PowerCoreTheme.alert : accent))

                        PrototypeBanner()
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var resonanceLabel: String {
        switch game.resonanceStrength {
        case 70...: return "STRONG"
        case 35...: return "ACTIVE"
        default: return "QUIET"
        }
    }

    private var formattedTime: String {
        let total = Int(game.rideElapsedSeconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func rideValue(title: String, value: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.caption2.bold())
                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.52))
            Text(value)
                .font(.headline.monospacedDigit().bold())
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SpeedGauge: View {
    let speed: Double
    let accent: Color
    private var progress: Double { min(speed / 40, 1) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(PowerCoreTheme.textPrimary.opacity(0.07), lineWidth: 22)
            Circle()
                .trim(from: 0.12, to: 0.12 + progress * 0.76)
                .stroke(
                    AngularGradient(
                        colors: [PowerCoreTheme.energyBlue, accent, PowerCoreTheme.cosmicViolet],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 22, lineCap: .round)
                )
                .rotationEffect(.degrees(90))
                .animation(.easeOut(duration: 0.5), value: speed)
            Circle()
                .stroke(accent.opacity(0.18), lineWidth: 1)
                .padding(32)
            VStack(spacing: 0) {
                Text(String(format: "%.0f", speed))
                    .font(PowerCoreTheme.displayFont(78))
                    .monospacedDigit()
                Text("KM/H")
                    .font(.caption.bold())
                    .tracking(2)
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.56))
            }
        }
        .frame(width: 290, height: 290)
        .shadow(color: accent.opacity(0.45), radius: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Current speed \(Int(speed)) kilometers per hour")
    }
}
