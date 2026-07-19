import SwiftUI

struct MissionsView: View {
    @EnvironmentObject private var game: GameState

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("MISSION CONTROL")
                                .font(PowerCoreTheme.displayFont(28))
                            Text("Every ride restores a piece of the meteor's lost signal.")
                                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.62))
                        }
                        .padding(.top, 12)

                        ForEach(game.missions) { mission in
                            missionCard(mission)
                        }

                        Button { game.advanceDemoMission() } label: {
                            Label("ADVANCE DEMO MISSION", systemImage: "wand.and.stars")
                        }
                        .buttonStyle(PrimaryGlowButtonStyle(color: PowerCoreTheme.cosmicViolet))

                        PrototypeBanner()
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func missionCard(_ mission: Mission) -> some View {
        let accent = mission.isComplete ? PowerCoreTheme.toxicGreen : PowerCoreTheme.orange
        return NeonCard(accent: accent) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Image(systemName: mission.isComplete ? "checkmark.seal.fill" : icon(for: mission.type))
                        .foregroundStyle(accent)
                    Text(mission.title.uppercased())
                        .font(.headline.bold())
                    Spacer()
                    Text("+\(mission.rewardEnergy)")
                        .font(.caption.bold())
                        .foregroundStyle(accent)
                }
                Text(mission.story)
                    .font(.subheadline)
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.66))
                EnergyBar(progress: mission.progressFraction, color: accent)
                HStack {
                    Text(mission.isComplete ? "TRANSMISSION COMPLETE" : mission.progressLabel.uppercased())
                        .font(.caption2.bold())
                        .foregroundStyle(accent)
                    Spacer()
                    if let expiry = mission.expiresAt, !mission.isComplete {
                        Text(expiry, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.46))
                    }
                }
            }
        }
    }

    private func icon(for type: Mission.MissionType) -> String {
        switch type {
        case .distance: return "bicycle"
        case .encounter: return "antenna.radiowaves.left.and.right"
        case .streak: return "flame.fill"
        case .nightRide: return "moon.stars.fill"
        }
    }
}
