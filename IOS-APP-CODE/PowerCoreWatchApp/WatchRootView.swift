//
//  WatchRootView.swift
//  PowerCoreWatchApp
//
//  Single glanceable screen — no tabs. Shows whichever data source is live
//  (the watch's own direct BLE connection, or a fresh phone relay) through
//  the same GameState the phone app uses, so this view never branches on
//  where the numbers came from — only on which status badge to show.
//

import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var bleManager: BLEManager
    @EnvironmentObject private var gameState: GameState
    @EnvironmentObject private var connectivity: WatchConnectivitySession

    private var isDirectlyConnected: Bool { bleManager.connectionState == .connected }
    private var isCompanionLive: Bool { !isDirectlyConnected && connectivity.isPhoneDataFresh }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                statusBadge

                Text("\(Int(gameState.currentSpeedKPH))")
                    .font(PowerCoreTheme.displayFont(40))
                Text("KPH")
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.58))

                HStack(spacing: 14) {
                    Label("\(gameState.profile.energy)", systemImage: "bolt.fill")
                    Label("\(gameState.batteryPercent)%", systemImage: "battery.100")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))

                if !isDirectlyConnected && !isCompanionLive {
                    connectDirectlyButton
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
        }
        .background(PowerCoreTheme.space)
    }

    private var statusBadge: some View {
        let (icon, label): (String, String) = {
            if isDirectlyConnected { return ("checkmark.circle.fill", "Direct") }
            if isCompanionLive { return ("iphone", "Via iPhone") }
            return (bleManager.connectionState.statusIcon, "Not Connected")
        }()
        return Label(label, systemImage: icon)
            .font(.caption2.bold())
            .foregroundStyle(bleManager.connectionState.statusColor)
    }

    /// Direct connect needs *some* known toy to target. The watch's own
    /// KnownDeviceStore starts empty (separate sandbox from the phone's),
    /// so the first-ever direct connect has to target a device relayed
    /// from the phone via WatchConnectivity — `reconnect(to:)`'s
    /// scan-by-serial-suffix fallback works from any device since it
    /// doesn't depend on a CBPeripheral.identifier being valid locally.
    /// After that first success, `bleManager`'s own KnownDeviceStore has a
    /// real watch-scoped entry and `attemptAutoReconnect()` at next launch
    /// can use its faster identifier-based path instead.
    @ViewBuilder
    private var connectDirectlyButton: some View {
        if let device = connectivity.relayedKnownDevices.first {
            Button {
                connectivity.requestPhoneRelease { _ in
                    bleManager.reconnect(to: device)
                }
            } label: {
                Text(bleManager.connectionState == .connecting ? "Connecting..." : "Connect Directly")
                    .font(.caption.bold())
            }
            .disabled(bleManager.connectionState == .connecting)
            .buttonStyle(.borderedProminent)
            .tint(PowerCoreTheme.energyBlue)
        } else {
            Text("Open Power Core on your iPhone once to link this Core")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
        }
    }
}
