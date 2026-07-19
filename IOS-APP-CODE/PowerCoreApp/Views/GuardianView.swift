import SwiftUI

struct GuardianView: View {
    @EnvironmentObject private var game: GameState
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var locationManager: LocationManager
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        safetyNotice
                        HStack(spacing: 12) {
                            MetricTile(title: "Battery", value: "\(game.batteryPercent)%", systemImage: "battery.75percent", color: PowerCoreTheme.toxicGreen)
                            MetricTile(title: "Core", value: coreStatus, systemImage: "dot.radiowaves.left.and.right", color: PowerCoreTheme.energyBlue)
                        }
                        crashCard
                        locationCard
                        rideHistory
                        safeZoneCard
                        Button { showingSettings = true } label: {
                            Label("GUARDIAN SETTINGS", systemImage: "gearshape.fill")
                        }
                        .buttonStyle(PrimaryGlowButtonStyle(color: PowerCoreTheme.orange))
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) {
                GuardianSettingsView()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("GUARDIAN MODE")
                .font(PowerCoreTheme.displayFont(28))
            Text("Prototype controls for the parent-facing experience.")
                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.62))
            StatusPill(title: "Active", systemImage: "shield.fill", color: PowerCoreTheme.toxicGreen)
        }
        .padding(.top, 12)
    }

    private var safetyNotice: some View {
        NeonCard(accent: PowerCoreTheme.alert) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(PowerCoreTheme.alert)
                VStack(alignment: .leading, spacing: 5) {
                    Text("NOT A CERTIFIED SAFETY DEVICE")
                        .font(.caption.bold())
                        .tracking(1)
                    Text("Crash detection, location, and alerts are visual prototypes until the hardware, phone services, backend, and real-world validation are implemented.")
                        .font(.caption)
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.68))
                }
            }
        }
    }

    private var crashCard: some View {
        NeonCard(accent: PowerCoreTheme.glowAlert) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title)
                    .foregroundStyle(PowerCoreTheme.glowAlert)
                VStack(alignment: .leading, spacing: 4) {
                    Text("CRASH ALERT")
                        .font(.headline.bold())
                    Text(crashStatusText)
                        .font(.subheadline)
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.62))
                }
                Spacer()
                if let date = game.lastCrashDetectedAt {
                    Text(date, style: .time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.55))
                }
            }
        }
    }

    private var locationCard: some View {
        NeonCard(accent: PowerCoreTheme.energyBlue) {
            VStack(alignment: .leading, spacing: 10) {
                Label("LOCATION", systemImage: "location.fill")
                    .font(.caption.bold())
                    .tracking(1)
                    .foregroundStyle(PowerCoreTheme.energyBlue)
                Text(game.guardian.locationSharingEnabled ? "Location sharing enabled" : "Location sharing is off")
                    .font(.headline)
                Text(locationStatusDetail)
                    .font(.caption)
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.58))
            }
        }
    }

    private var locationStatusDetail: String {
        guard game.guardian.locationSharingEnabled else {
            return "Turn this on below to measure ride distance with GPS."
        }
        if locationManager.authorizationDenied {
            return "Location permission was denied — enable it in Settings to use GPS distance."
        }
        if locationManager.isActivelyTracking {
            return "GPS is active for this ride, measuring distance only."
        }
        return "GPS turns on only while a ride is active, to measure distance."
    }

    private var rideHistory: some View {
        NeonCard(accent: PowerCoreTheme.cosmicViolet) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("RIDE HISTORY")
                        .font(.caption.bold())
                        .tracking(1)
                    Spacer()
                    Text("DEMO")
                        .font(.caption2.bold())
                        .foregroundStyle(PowerCoreTheme.cosmicViolet)
                }
                historyRow("Today, 6:12 PM", "4.2 km")
                Divider().overlay(PowerCoreTheme.textPrimary.opacity(0.08))
                historyRow("Today, 3:48 PM", "7.1 km")
                Divider().overlay(PowerCoreTheme.textPrimary.opacity(0.08))
                historyRow("Yesterday, 7:15 PM", "5.6 km")
            }
        }
    }

    private var safeZoneCard: some View {
        NeonCard(accent: PowerCoreTheme.toxicGreen) {
            HStack {
                Image(systemName: "shield.checkered")
                    .font(.title2)
                    .foregroundStyle(PowerCoreTheme.toxicGreen)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SAFE ZONE")
                        .font(.caption.bold())
                        .tracking(1)
                    Text(game.guardian.safeZoneName)
                        .font(.headline)
                    Text(game.guardian.safeZoneEnabled ? "Prototype alert enabled" : "Not configured")
                        .font(.caption)
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.58))
                }
                Spacer()
                Toggle("Safe zone", isOn: $game.guardian.safeZoneEnabled)
                    .labelsHidden()
                    .tint(PowerCoreTheme.toxicGreen)
                    .onChange(of: game.guardian.safeZoneEnabled) { _, _ in game.save() }
            }
        }
    }

    private func historyRow(_ date: String, _ distance: String) -> some View {
        HStack {
            Label(date, systemImage: "bicycle")
                .font(.subheadline)
                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.72))
            Spacer()
            Text(distance)
                .font(.subheadline.monospacedDigit().bold())
        }
    }


    private var crashStatusText: String {
        if let _ = game.lastCrashDetectedAt { return "Impact detected by live telemetry" }
        return game.guardian.crashAlertsEnabled ? "Monitoring enabled - no impact event" : "Monitoring disabled"
    }

    private var coreStatus: String {
        if case .connected = ble.connectionState { return "ONLINE" }
        return "DEMO"
    }
}

private struct GuardianSettingsView: View {
    @EnvironmentObject private var game: GameState
    @EnvironmentObject private var skinManager: SkinManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Look") {
                    Picker("Skin", selection: Binding(
                        get: { skinManager.current },
                        set: { skinManager.setSkin($0) }
                    )) {
                        ForEach(AppSkin.allCases, id: \.self) { skin in
                            Text(skin.displayName).tag(skin)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Guardian Features") {
                    Toggle("Crash alerts", isOn: $game.guardian.crashAlertsEnabled)
                    Toggle("Night visibility", isOn: $game.guardian.nightVisibilityEnabled)
                    Toggle("Share location", isOn: $game.guardian.locationSharingEnabled)
                    Toggle("Safe zone alerts", isOn: $game.guardian.safeZoneEnabled)
                }
                Section("Safe Zone") {
                    TextField("Zone name", text: $game.guardian.safeZoneName)
                }
                Section("Emergency Contact") {
                    TextField("Phone or email", text: $game.guardian.emergencyContact)
                        .textInputAutocapitalization(.never)
                }
                Section {
                    Button("Save Settings") {
                        game.save()
                        dismiss()
                    }
                } footer: {
                    Text("These settings define the intended experience. Location and crash notifications require additional implementation and validation.")
                }
            }
            .navigationTitle("Guardian Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(skinManager.current == .cosmicMeteor ? .dark : .light)
    }
}
