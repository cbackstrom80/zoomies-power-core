import SwiftUI

struct CoreHomeView: View {
    @EnvironmentObject private var game: GameState
    @EnvironmentObject private var ble: BLEManager
    let startRide: () -> Void
    @State private var showingConnection = false

    private var accent: Color { Color(hex: game.profile.type.accentHex) }

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        header
                        coreHero
                        energyCard
                        if PowerCoreTheme.activeSkin == .cleanMinimal {
                            deviceStatusCard
                        }
                        missionCard
                        nearbyCard
                        actionRow
                        PrototypeBanner()
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingConnection) {
                DeviceConnectView()
            }
            .sheet(item: $game.nearbyCore) { encounter in
                EncounterSheet(encounter: encounter)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("POWER CORE")
                    .font(.caption.bold())
                    .tracking(3)
                    .foregroundStyle(PowerCoreTheme.orange)
                Text(game.profile.name.uppercased())
                    .font(PowerCoreTheme.displayFont(30))
                Text(game.profile.type.rawValue)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.64))
            }
            Spacer()
            Button { showingConnection = true } label: {
                StatusPill(
                    title: connectionTitle,
                    systemImage: ble.connectionState.statusIcon,
                    color: ble.connectionState.statusColor,
                    pulse: isLiveConnected
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 12)
    }

    private var isLiveConnected: Bool {
        if case .connected = ble.connectionState { return true }
        return false
    }

    private var coreHero: some View {
        VStack(spacing: 0) {
            CoreArtView(type: game.profile.type, size: 265)
            Text(game.profile.type.tagline.uppercased())
                .font(.caption2.bold())
                .tracking(1.8)
                .foregroundStyle(accent)
        }
    }

    private var energyCard: some View {
        NeonCard(accent: accent) {
            VStack(spacing: 14) {
                HStack {
                    Label("CORE ENERGY", systemImage: "bolt.fill")
                        .font(.caption.bold())
                        .tracking(1.1)
                        .foregroundStyle(accent)
                    Spacer()
                    Text("\(Int(game.profile.energyProgress * 100))%")
                        .font(PowerCoreTheme.displayFont(24, weight: .bold))
                }
                EnergyBar(progress: game.profile.energyProgress, color: accent)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("LEVEL \(game.profile.level)")
                            .font(.headline.bold())
                        Text("\(game.profile.energy) / \(game.profile.energyToNextLevel) ENERGY")
                            .font(.caption)
                            .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.58))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(String(format: "%.1f KM", game.profile.totalDistanceMeters / 1000))
                            .font(.headline.bold())
                        Text("\(game.profile.rideStreakDays) DAY STREAK")
                            .font(.caption)
                            .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.58))
                    }
                }
            }
        }
    }

    /// Battery + last-ride summary, Minimal only -- stands in for the
    /// mission/encounter cards below (hidden on Minimal, see those
    /// properties) with something calmer: real device telemetry instead
    /// of narrative hooks. Reuses the same MetricTile pairing GuardianView
    /// already uses for Battery/Core, rather than inventing a new layout.
    private var deviceStatusCard: some View {
        HStack(spacing: 12) {
            MetricTile(title: "Battery", value: "\(game.batteryPercent)%", systemImage: "battery.75percent", color: PowerCoreTheme.toxicGreen)
            MetricTile(title: "Streak", value: lastRideSummary, systemImage: "clock.arrow.circlepath", color: PowerCoreTheme.energyBlue)
        }
    }

    private var lastRideSummary: String {
        game.profile.rideStreakDays > 0 ? "\(game.profile.rideStreakDays) DAY" : "NO RIDES YET"
    }

    /// Cosmic only -- Minimal drops the mission-of-the-day card from Home
    /// (still reachable from the Missions tab, just not pushed at you on
    /// every launch) as part of being deliberately less gamified.
    @ViewBuilder
    private var missionCard: some View {
        if PowerCoreTheme.activeSkin == .cosmicMeteor, let mission = game.missions.first(where: { !$0.isComplete }) {
            NeonCard(accent: PowerCoreTheme.cosmicViolet) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Text("TODAY'S TRANSMISSION")
                            .font(.caption.bold())
                            .tracking(1.3)
                            .foregroundStyle(PowerCoreTheme.cosmicViolet)
                        Spacer()
                        Text("+\(mission.rewardEnergy) XP")
                            .font(.caption.bold())
                    }
                    Text(mission.title)
                        .font(.title3.bold())
                    Text(mission.story)
                        .font(.subheadline)
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.66))
                    EnergyBar(progress: mission.progressFraction, color: PowerCoreTheme.cosmicViolet)
                    Text(mission.progressLabel.uppercased())
                        .font(.caption2.bold())
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.54))
                }
            }
        }
    }

    /// Cosmic only -- see missionCard's comment; the encounter/resonance
    /// hook is the other big "gamified" Home element the Minimal skin
    /// steers away from.
    @ViewBuilder
    private var nearbyCard: some View {
        if PowerCoreTheme.activeSkin == .cosmicMeteor {
            Button { game.simulateEncounter() } label: {
                NeonCard(accent: PowerCoreTheme.energyBlue) {
                    HStack(spacing: 13) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.title2)
                            .foregroundStyle(PowerCoreTheme.energyBlue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("NEARBY CORE")
                                .font(.caption.bold())
                                .tracking(1)
                                .foregroundStyle(PowerCoreTheme.energyBlue)
                            Text("3 riders broadcasting nearby")
                                .font(.subheadline)
                                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.68))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.5))
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var actionRow: some View {
        VStack(spacing: 12) {
            // A large, comfortably-reachable connect entry point -- the
            // top-right status pill is the only other way in, and it sits
            // right at the scroll view's top edge, where an awkward reach
            // can register as a scroll drag instead of a tap.
            Button { showingConnection = true } label: {
                Label(connectButtonLabel, systemImage: ble.connectionState.statusIcon)
            }
            .buttonStyle(PrimaryGlowButtonStyle(color: ble.connectionState.statusColor))

            HStack(spacing: 12) {
                Button(action: startRide) {
                    Label("START RIDE", systemImage: "bicycle")
                }
                .buttonStyle(PrimaryGlowButtonStyle(color: accent))

                // Cosmic only -- the last remaining encounter trigger on
                // Home once nearbyCard is hidden on Minimal; keeping it
                // here would leave a prominent gamified action sitting
                // right next to Start Ride, contradicting the calmer intent.
                if PowerCoreTheme.activeSkin == .cosmicMeteor {
                    Button { game.simulateEncounter() } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.title3.bold())
                            .foregroundStyle(PowerCoreTheme.cosmicViolet)
                            .frame(width: 54, height: 54)
                            .background(PowerCoreTheme.cosmicViolet.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(PowerCoreTheme.cosmicViolet.opacity(0.35)))
                    }
                }
            }
        }
    }

    private var connectButtonLabel: String {
        switch ble.connectionState {
        case .connected: return "MANAGE CORE"
        case .scanning, .connecting, .discoveringServices: return "CONNECTING..."
        case .bluetoothOff: return "BLUETOOTH OFF"
        default: return "CONNECT CORE"
        }
    }

    private var connectionTitle: String {
        switch ble.connectionState {
        case .connected: return "Connected"
        case .scanning, .connecting, .discoveringServices: return "Connecting"
        case .bluetoothOff: return "Bluetooth Off"
        default: return "Connect"
        }
    }

}

struct EncounterSheet: View {
    @EnvironmentObject private var game: GameState
    let encounter: CoreEncounter
    @Environment(\.dismiss) private var dismiss
    @State private var resonating = false

    var body: some View {
        ZStack {
            PowerCoreBackground()
            VStack(spacing: 18) {
                Capsule().fill(PowerCoreTheme.textPrimary.opacity(0.25)).frame(width: 44, height: 5)
                Text("CORE RESONANCE")
                    .font(.caption.bold())
                    .tracking(3)
                    .foregroundStyle(PowerCoreTheme.cosmicViolet)
                CoreArtView(type: encounter.remoteCoreType, size: 230)
                    .scaleEffect(resonating ? 1.06 : 1)
                Text("\(encounter.remoteCoreName.uppercased()) DETECTED")
                    .font(PowerCoreTheme.displayFont(28))
                    .multilineTextAlignment(.center)
                Text("Two meteor shards are close enough to restore part of the original signal.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.68))
                HStack(spacing: 12) {
                    MetricTile(title: "Signal", value: "\(encounter.signalStrength)%", systemImage: "wave.3.right", color: PowerCoreTheme.cosmicViolet)
                    MetricTile(title: "Bonus", value: "+\(encounter.energyEarned)", systemImage: "bolt.fill", color: PowerCoreTheme.orange)
                }
                Button {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) { resonating = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        game.acceptEncounter(encounter)
                        dismiss()
                    }
                } label: {
                    Label("RESONATE", systemImage: "antenna.radiowaves.left.and.right")
                }
                .buttonStyle(PrimaryGlowButtonStyle(color: PowerCoreTheme.cosmicViolet))
            }
            .padding()
        }
        .presentationDetents([.large])
    }
}
