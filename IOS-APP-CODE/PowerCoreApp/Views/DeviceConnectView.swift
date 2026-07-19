import SwiftUI
import CoreBluetooth

struct DeviceConnectView: View {
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var knownDeviceStore: KnownDeviceStore
    @EnvironmentObject private var skinManager: SkinManager
    @Environment(\.dismiss) private var dismiss
    @State private var isAddingCore = false
    @State private var pairingNickname = ""
    @State private var isSoundLibraryPresented = false

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        statusCard

                        if case .connected = ble.connectionState {
                            connectedCore
                        } else {
                            savedCores
                            scanSection
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Connect Core")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onDisappear { ble.stopScanning() }
            .sheet(isPresented: pairingConfirmationBinding) {
                pairingConfirmationSheet
            }
            .sheet(isPresented: $isSoundLibraryPresented) {
                SoundLibraryView()
            }
        }
        .preferredColorScheme(skinManager.current == .cosmicMeteor ? .dark : .light)
    }

    private var statusCard: some View {
        NeonCard(accent: ble.connectionState.statusColor) {
            HStack(spacing: 12) {
                Image(systemName: ble.connectionState.statusIcon)
                    .font(.title2)
                    .foregroundStyle(ble.connectionState.statusColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CORE LINK")
                        .font(.caption.bold())
                        .tracking(1)
                    Text(statusText)
                        .font(.headline)
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var connectedCore: some View {
        NeonCard(accent: PowerCoreTheme.toxicGreen) {
            VStack(alignment: .leading, spacing: 12) {
                Text("CONNECTED CORE")
                    .font(.caption.bold())
                    .tracking(1)
                    .foregroundStyle(PowerCoreTheme.toxicGreen)
                if let info = ble.connectedDeviceInfo {
                    LabeledContent("Model", value: info.modelType.displayName)
                    LabeledContent("Firmware", value: info.firmwareDisplay)
                    LabeledContent("Serial", value: info.serialSuffix)
                }
                Divider().overlay(PowerCoreTheme.textPrimary.opacity(0.1))
                Text("ACTIVE SOUND")
                    .font(.caption.bold())
                ForEach(PowerCoreBLE.SoundSlot.allCases) { slot in
                    Button {
                        ble.setActiveSlot(slot)
                    } label: {
                        HStack {
                            Text(slot.displayName)
                            Spacer()
                            if ble.activeSlot == slot {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(PowerCoreTheme.toxicGreen)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        Button { isSoundLibraryPresented = true } label: {
            Label("SOUND LIBRARY", systemImage: "waveform")
        }
        .buttonStyle(PrimaryGlowButtonStyle(color: PowerCoreTheme.cosmicViolet))

        Button(role: .destructive) { ble.disconnect() } label: {
            Label("DISCONNECT", systemImage: "xmark.circle.fill")
        }
        .buttonStyle(PrimaryGlowButtonStyle(color: PowerCoreTheme.alert))
    }

    @ViewBuilder
    private var savedCores: some View {
        if !knownDeviceStore.devices.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("MY CORES")
                    .font(.caption.bold())
                    .tracking(1)
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.58))
                ForEach(knownDeviceStore.devices) { device in
                    Button { ble.reconnect(to: device) } label: {
                        NeonCard(accent: PowerCoreTheme.energyBlue) {
                            HStack {
                                Image(systemName: "cube.fill")
                                    .foregroundStyle(PowerCoreTheme.energyBlue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(device.nickname).font(.headline)
                                    Text("\(device.modelType.displayName) - \(device.firmwareDisplay)")
                                        .font(.caption)
                                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.58))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isConnectionInFlight)
                }
            }
        }
    }

    private var scanSection: some View {
        VStack(spacing: 12) {
            Button {
                isAddingCore = true
                ble.startScanning()
            } label: {
                Label("SCAN FOR POWER CORES", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(PrimaryGlowButtonStyle(color: PowerCoreTheme.energyBlue))

            if isAddingCore {
                if ble.discoveredDevices.isEmpty {
                    ProgressView("Searching for nearby shards...")
                        .tint(PowerCoreTheme.energyBlue)
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.7))
                        .padding()
                }
                ForEach(ble.discoveredDevices, id: \.identifier) { peripheral in
                    Button { ble.connect(to: peripheral) } label: {
                        NeonCard(accent: PowerCoreTheme.cosmicViolet) {
                            HStack {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                    .foregroundStyle(PowerCoreTheme.cosmicViolet)
                                Text(peripheral.name ?? "Unnamed Power Core")
                                Spacer()
                                Text("PAIR").font(.caption.bold())
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isConnectionInFlight)
                }
            }
        }
    }

    /// True while a connect attempt is already in progress — used to stop saved/
    /// discovered rows from being tappable and racing a second concurrent connect.
    private var isConnectionInFlight: Bool {
        switch ble.connectionState {
        case .connecting, .discoveringServices, .awaitingPairingConfirmation:
            return true
        case .unknown, .bluetoothOff, .scanning, .connected, .disconnected:
            return false
        }
    }

    private var pairingConfirmationBinding: Binding<Bool> {
        Binding(
            get: { ble.connectionState == .awaitingPairingConfirmation },
            set: { if !$0 { ble.cancelPendingConnection() } }
        )
    }

    @ViewBuilder
    private var pairingConfirmationSheet: some View {
        if let info = ble.pendingPairingInfo {
            NavigationStack {
                Form {
                    Section("Core Found") {
                        LabeledContent("Model", value: info.modelType.displayName)
                        LabeledContent("Firmware", value: info.firmwareDisplay)
                        LabeledContent("Serial", value: info.serialSuffix)
                    }
                    Section("Core Name") {
                        TextField("e.g. Nova", text: $pairingNickname)
                    }
                }
                .navigationTitle("Confirm Core")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { ble.cancelPendingConnection() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Pair") {
                            let fallback = "Power Core \(info.serialSuffix)"
                            ble.confirmPairing(nickname: pairingNickname.isEmpty ? fallback : pairingNickname)
                            pairingNickname = ""
                            isAddingCore = false
                        }
                    }
                }
            }
        }
    }

    private var statusText: String {
        switch ble.connectionState {
        case .unknown: return "Checking Bluetooth..."
        case .bluetoothOff: return "Turn on Bluetooth to connect"
        case .scanning: return "Scanning for Power Cores..."
        case .connecting, .discoveringServices: return "Connecting..."
        case .awaitingPairingConfirmation: return "New Core found"
        case .connected: return ble.connectedDeviceInfo?.modelType.displayName ?? "Power Core connected"
        case .disconnected(let reason): return reason ?? "Not connected"
        }
    }

}
