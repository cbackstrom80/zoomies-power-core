//
//  BLEManager.swift
//  Power Core
//
//  Owns the CoreBluetooth lifecycle: scan -> connect -> discover ->
//  subscribe -> transfer. Exposed to SwiftUI as an ObservableObject so
//  views can bind to connection/transfer state directly.
//

import Foundation
import CoreBluetooth
import Combine

@MainActor
final class BLEManager: NSObject, ObservableObject {

    // MARK: - Public state

    enum ConnectionState: Equatable {
        case unknown
        case bluetoothOff
        case scanning
        case connecting
        case discoveringServices
        /// Connected and read DeviceInfo, but the serial doesn't match any
        /// KnownDevice yet — this is a brand-new toy waiting on the user to
        /// confirm/name it via `confirmPairing(nickname:)` before it's
        /// persisted. See `pendingPairingInfo`.
        case awaitingPairingConfirmation
        case connected
        case disconnected(String?) // reason, if any
    }

    enum TransferState: Equatable {
        case idle
        case uploading(progress: Double)
        case completed
        case failed(String)
    }

    @Published private(set) var connectionState: ConnectionState = .unknown
    @Published private(set) var transferState: TransferState = .idle
    @Published private(set) var discoveredDevices: [CBPeripheral] = []
    @Published private(set) var connectedPeripheral: CBPeripheral?
    @Published private(set) var activeSlot: PowerCoreBLE.SoundSlot?
    /// Currently selected Core Voice (0-34), read back from the device.
    @Published private(set) var activeVoice: Int?
    @Published private(set) var liveStatus: PowerCoreBLE.LiveStatus?
    /// Raw bytes behind the latest `liveStatus`, kept alongside the decoded
    /// value so WatchConnectivity relaying (see PhoneConnectivitySession)
    /// can forward the exact wire payload instead of re-encoding a struct —
    /// the watch decodes it with the same `PowerCoreBLE.LiveStatus(data:)`.
    @Published private(set) var rawLiveStatusData: Data?
    @Published private(set) var encounterEvent: PowerCoreBLE.EncounterEvent?

    /// Set once DeviceInfo has been read from a connection that doesn't
    /// match any `KnownDevice` — drives the "Add a Toy" confirmation sheet.
    @Published private(set) var pendingPairingInfo: PowerCoreBLE.DeviceInfo?
    /// Set once DeviceInfo has been read for the currently connected
    /// peripheral, known or not — lets views show serial/firmware/model
    /// without waiting on the KnownDeviceStore round trip.
    @Published private(set) var connectedDeviceInfo: PowerCoreBLE.DeviceInfo?

    // MARK: - Private

    private var central: CBCentralManager!
    private var audioChunkChar: CBCharacteristic?
    private var transferControlChar: CBCharacteristic?
    private var activeSoundChar: CBCharacteristic?
    private var deviceInfoChar: CBCharacteristic?
    private var liveStatusChar: CBCharacteristic?
    private var encounterEventChar: CBCharacteristic?
    private var activeVoiceChar: CBCharacteristic?
    private var voiceEntitlementsChar: CBCharacteristic?

    private var negotiatedChunkSize = PowerCoreBLE.defaultChunkSize
    private var pendingUpload: PendingUpload?
    private let knownDeviceStore: KnownDeviceStore
    private var pendingConnectTimeoutTask: Task<Void, Never>?

    init(knownDeviceStore: KnownDeviceStore) {
        self.knownDeviceStore = knownDeviceStore
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: - Scanning / connecting

    func startScanning() {
        guard central.state == .poweredOn else {
            connectionState = .bluetoothOff
            return
        }
        discoveredDevices.removeAll()
        connectionState = .scanning
        central.scanForPeripherals(
            withServices: [PowerCoreBLE.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    func stopScanning() {
        central.stopScan()
        reconnectByScanTarget = nil
    }

    func connect(to peripheral: CBPeripheral) {
        // Ignore a second connect attempt while one is already in flight (or already
        // connected) — otherwise two overlapping CoreBluetooth connections can race
        // and leave connectedPeripheral/characteristics pointing at the wrong toy.
        switch connectionState {
        case .connecting, .discoveringServices, .awaitingPairingConfirmation, .connected:
            return
        case .unknown, .bluetoothOff, .scanning, .disconnected:
            break
        }
        stopScanning()
        connectionState = .connecting
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
        scheduleConnectTimeout(for: peripheral)
    }

    func disconnect() {
        guard let peripheral = connectedPeripheral else { return }
        central.cancelPeripheralConnection(peripheral)
    }

    /// CoreBluetooth doesn't guarantee `didFailToConnect` fires for a peripheral
    /// that's cached (via `retrievePeripherals`) but no longer actually reachable —
    /// without this, connectionState can sit at `.connecting` forever. Cancelled by
    /// `didConnect`/`didFailToConnect`/`didDisconnectPeripheral` once CoreBluetooth
    /// actually resolves the attempt.
    private func scheduleConnectTimeout(for peripheral: CBPeripheral) {
        pendingConnectTimeoutTask?.cancel()
        pendingConnectTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled, self.connectionState == .connecting else { return }
            self.central.cancelPeripheralConnection(peripheral)
            self.connectionState = .disconnected("Couldn't reach this Core")
        }
    }

    /// Called at app launch (or when returning to the device tab) to try
    /// reconnecting silently to any already-known toy via its last-seen
    /// CBPeripheral.identifier, before falling back to a user-initiated scan.
    /// Not guaranteed to find anything — iOS may have forgotten the
    /// peripheral (new phone, cache reset), which is exactly why
    /// `KnownDevice.serialID` exists as the durable fallback identity.
    func attemptAutoReconnect() {
        guard central.state == .poweredOn else { return }
        let knownUUIDs = knownDeviceStore.devices.compactMap(\.lastPeripheralUUID)
        guard !knownUUIDs.isEmpty else { return }

        let candidates = central.retrievePeripherals(withIdentifiers: knownUUIDs)
        guard let match = candidates.first else { return }
        connect(to: match)
    }

    /// Reconnects to a specific known toy. Tries the fast path
    /// (`retrievePeripherals` using its last-seen `CBPeripheral.identifier`)
    /// first; if that resolves nothing — new phone, Bluetooth cache reset,
    /// etc. — falls back to a fresh scan and matches by the serial suffix
    /// advertised in the local name, since the identifier alone can't be
    /// trusted to survive those cases.
    func reconnect(to device: KnownDevice) {
        if let uuid = device.lastPeripheralUUID,
           let match = central.retrievePeripherals(withIdentifiers: [uuid]).first {
            connect(to: match)
            return
        }
        reconnectByScanTarget = device.serialSuffix
        startScanning()
    }

    /// Serial suffix (from `KnownDevice.serialSuffix`) we're trying to
    /// match against advertised local names while reconnecting via scan
    /// fallback. Cleared once matched or when scanning stops for other
    /// reasons.
    private var reconnectByScanTarget: String?

    /// Confirms a newly discovered toy (see `pendingPairingInfo`) and
    /// persists it as a `KnownDevice`. Only valid while
    /// `connectionState == .awaitingPairingConfirmation`.
    func confirmPairing(nickname: String) {
        guard let info = pendingPairingInfo, let peripheral = connectedPeripheral else { return }
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = KnownDevice(
            deviceInfo: info,
            peripheralUUID: peripheral.identifier,
            nickname: trimmed.isEmpty ? nil : trimmed
        )
        knownDeviceStore.upsert(device)
        pendingPairingInfo = nil
        connectionState = .connected
    }

    /// Backs out of a pending pairing — disconnects without saving anything.
    func cancelPendingConnection() {
        pendingPairingInfo = nil
        disconnect()
    }

    // MARK: - Sound slot control

    func setActiveSlot(_ slot: PowerCoreBLE.SoundSlot) {
        guard let char = activeSoundChar, let peripheral = connectedPeripheral else { return }
        peripheral.writeValue(Data([slot.rawValue]), for: char, type: .withResponse)
    }

    // MARK: - Core Voices

    /// Selects a Core Voice (0-34). The firmware silently ignores this if
    /// the voice isn't in the device's unlocked-voices bitmap — call
    /// `syncVoiceEntitlements(_:)` first if a purchase just completed.
    func setActiveVoice(_ voiceIndex: Int) {
        guard voiceIndex >= 0, voiceIndex < PowerCoreBLE.voiceCount,
              let char = activeVoiceChar, let peripheral = connectedPeripheral else { return }
        peripheral.writeValue(Data([UInt8(voiceIndex)]), for: char, type: .withResponse)
    }

    /// Pushes the full set of voice indices this account owns as an
    /// 8-byte little-endian bitmap (bit N = voice N unlocked). Called
    /// once after the catalog refreshes and on every successful connect,
    /// so the toy stays current even if a purchase happened while
    /// disconnected. The firmware always keeps its free voices unlocked
    /// regardless of what's sent here.
    func syncVoiceEntitlements(_ ownedVoiceIndices: Set<Int>) {
        guard let char = voiceEntitlementsChar, let peripheral = connectedPeripheral else { return }
        var bitmap: UInt64 = 0
        for index in ownedVoiceIndices where index >= 0 && index < 64 {
            bitmap |= (1 << UInt64(index))
        }
        var bytes = [UInt8](repeating: 0, count: 8)
        for i in 0..<8 {
            bytes[i] = UInt8((bitmap >> (8 * i)) & 0xFF)
        }
        peripheral.writeValue(Data(bytes), for: char, type: .withResponse)
    }

    // MARK: - Audio upload

    /// Uploads raw Int16 PCM samples (already converted to the required
    /// mono/16kHz/16-bit format — see AudioConverter) into a device slot.
    func uploadAudio(_ pcmData: Data, to slot: PowerCoreBLE.SoundSlot) {
        guard let peripheral = connectedPeripheral,
              let controlChar = transferControlChar,
              let chunkChar = audioChunkChar else {
            transferState = .failed("Not connected")
            return
        }

        let totalSamples = UInt32(pcmData.count / 2) // Int16 = 2 bytes/sample
        var beginPayload = Data([PowerCoreBLE.TransferCommand.beginUpload.rawValue, slot.rawValue])
        beginPayload.append(contentsOf: withUnsafeBytes(of: totalSamples.littleEndian, Array.init))

        pendingUpload = PendingUpload(data: pcmData, slot: slot, offset: 0)
        transferState = .uploading(progress: 0)

        peripheral.writeValue(beginPayload, for: controlChar, type: .withResponse)
        sendNextChunk(peripheral: peripheral, chunkChar: chunkChar)
    }

    func cancelUpload() {
        guard let peripheral = connectedPeripheral, let controlChar = transferControlChar else { return }
        peripheral.writeValue(Data([PowerCoreBLE.TransferCommand.cancelUpload.rawValue]), for: controlChar, type: .withResponse)
        pendingUpload = nil
        transferState = .idle
    }

    private func sendNextChunk(peripheral: CBPeripheral, chunkChar: CBCharacteristic) {
        guard var upload = pendingUpload else { return }

        let remaining = upload.data.count - upload.offset
        guard remaining > 0 else {
            // All bytes queued locally — send endUpload and wait for `complete` notify.
            if let controlChar = transferControlChar {
                peripheral.writeValue(Data([PowerCoreBLE.TransferCommand.endUpload.rawValue]), for: controlChar, type: .withResponse)
            }
            return
        }

        let size = min(negotiatedChunkSize, remaining)
        let chunk = upload.data.subdata(in: upload.offset..<(upload.offset + size))
        peripheral.writeValue(chunk, for: chunkChar, type: .withResponse)

        upload.offset += size
        pendingUpload = upload

        let progress = Double(upload.offset) / Double(upload.data.count)
        transferState = .uploading(progress: progress)

        // writeValue(for:type:.withResponse) calls back into
        // peripheral(_:didWriteValueFor:error:) — the next chunk is sent
        // from there rather than here, to respect flow control.
    }

    private struct PendingUpload {
        let data: Data
        let slot: PowerCoreBLE.SoundSlot
        var offset: Int
    }
}

// MARK: - CBCentralManagerDelegate

extension BLEManager: CBCentralManagerDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn:
                // Recover out of .unknown (first launch) and .bluetoothOff (the user
                // just turned Bluetooth back on) — anything else (e.g. already
                // .connected) should be left alone.
                if connectionState == .unknown || connectionState == .bluetoothOff {
                    connectionState = .disconnected(nil)
                }
            case .poweredOff, .unauthorized, .unsupported:
                connectionState = .bluetoothOff
            default:
                break
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        Task { @MainActor in
            guard !discoveredDevices.contains(where: { $0.identifier == peripheral.identifier }) else { return }
            discoveredDevices.append(peripheral)

            if let target = reconnectByScanTarget,
               let name = peripheral.name,
               name.hasSuffix(target) {
                reconnectByScanTarget = nil
                connect(to: peripheral)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            pendingConnectTimeoutTask?.cancel()
            connectedPeripheral = peripheral
            connectionState = .discoveringServices
            peripheral.discoverServices([PowerCoreBLE.serviceUUID])
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor in
            pendingConnectTimeoutTask?.cancel()
            connectionState = .disconnected(error?.localizedDescription)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor in
            pendingConnectTimeoutTask?.cancel()
            connectedPeripheral = nil
            audioChunkChar = nil
            transferControlChar = nil
            activeSoundChar = nil
            deviceInfoChar = nil
            liveStatusChar = nil
            encounterEventChar = nil
            activeVoiceChar = nil
            voiceEntitlementsChar = nil
            pendingPairingInfo = nil
            connectedDeviceInfo = nil
            liveStatus = nil
            rawLiveStatusData = nil
            encounterEvent = nil
            activeVoice = nil
            pendingUpload = nil
            transferState = .idle
            reconnectByScanTarget = nil
            connectionState = .disconnected(error?.localizedDescription)
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BLEManager: CBPeripheralDelegate {

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == PowerCoreBLE.serviceUUID }) else {
            Task { @MainActor in
                connectionState = .disconnected("Couldn't read this Core's services")
            }
            return
        }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard error == nil, let characteristics = service.characteristics else {
            Task { @MainActor in
                connectionState = .disconnected("Couldn't read this Core's services")
            }
            return
        }

        Task { @MainActor in
            for characteristic in characteristics {
                switch characteristic.uuid {
                case PowerCoreBLE.audioChunkUUID:
                    audioChunkChar = characteristic
                case PowerCoreBLE.transferControlUUID:
                    transferControlChar = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                case PowerCoreBLE.activeSoundUUID:
                    activeSoundChar = characteristic
                    peripheral.readValue(for: characteristic)
                case PowerCoreBLE.deviceInfoUUID:
                    deviceInfoChar = characteristic
                    peripheral.readValue(for: characteristic)
                case PowerCoreBLE.liveStatusUUID:
                    liveStatusChar = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                case PowerCoreBLE.encounterEventUUID:
                    encounterEventChar = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                case PowerCoreBLE.activeVoiceUUID:
                    activeVoiceChar = characteristic
                    peripheral.readValue(for: characteristic)
                case PowerCoreBLE.voiceEntitlementsUUID:
                    voiceEntitlementsChar = characteristic
                default:
                    break
                }
            }
            // Deliberately NOT setting .connected yet — that happens once
            // DeviceInfo comes back and we know whether this is a known
            // toy (auto-connect) or a new one (needs pairing confirmation).
            // If the firmware has no deviceInfoChar at all (older/dev
            // build), fall back to connected immediately rather than
            // hanging forever.
            if deviceInfoChar == nil {
                connectionState = .connected
            }
            // BLE 4.2+ typically negotiates up to 244 usable bytes; ask and adapt.
            negotiatedChunkSize = min(PowerCoreBLE.defaultChunkSize, peripheral.maximumWriteValueLength(for: .withoutResponse))
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        Task { @MainActor in
            if let error {
                transferState = .failed(error.localizedDescription)
                return
            }
            guard characteristic.uuid == PowerCoreBLE.audioChunkUUID,
                  let chunkChar = audioChunkChar else { return }
            sendNextChunk(peripheral: peripheral, chunkChar: chunkChar)
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let data = characteristic.value else { return }

        Task { @MainActor in
            switch characteristic.uuid {
            case PowerCoreBLE.transferControlUUID:
                handleTransferNotification(data)
            case PowerCoreBLE.activeSoundUUID:
                if let raw = data.first, let slot = PowerCoreBLE.SoundSlot(rawValue: raw) {
                    activeSlot = slot
                }
            case PowerCoreBLE.deviceInfoUUID:
                handleDeviceInfo(data, peripheral: peripheral)
            case PowerCoreBLE.liveStatusUUID:
                if let status = PowerCoreBLE.LiveStatus(data: data) {
                    liveStatus = status
                    rawLiveStatusData = data
                    activeSlot = status.activeSoundSlot ?? activeSlot
                }
            case PowerCoreBLE.encounterEventUUID:
                if let event = PowerCoreBLE.EncounterEvent(data: data) {
                    encounterEvent = event
                }
            case PowerCoreBLE.activeVoiceUUID:
                if let raw = data.first {
                    activeVoice = Int(raw)
                }
            default:
                break
            }
        }
    }

    /// Routes a freshly-read DeviceInfo payload to either a silent
    /// known-device reconnect or the "Add a Toy" confirmation flow,
    /// depending on whether the serial is already in the KnownDeviceStore.
    private func handleDeviceInfo(_ data: Data, peripheral: CBPeripheral) {
        guard let info = PowerCoreBLE.DeviceInfo(data: data) else {
            // Malformed/short payload — likely a firmware/app version
            // mismatch rather than a real device fault.
            transferState = .failed("Couldn't read device info from this toy")
            return
        }

        connectedDeviceInfo = info

        if let existing = knownDeviceStore.devices.first(where: { $0.serialID == info.serialID }) {
            var refreshed = existing
            refreshed.lastKnownFirmwareMajor = info.firmwareMajor
            refreshed.lastKnownFirmwareMinor = info.firmwareMinor
            refreshed.lastConnectedAt = Date()
            refreshed.lastPeripheralUUID = peripheral.identifier
            knownDeviceStore.upsert(refreshed)
            pendingPairingInfo = nil
            connectionState = .connected
        } else {
            pendingPairingInfo = info
            connectionState = .awaitingPairingConfirmation
        }
    }

    private func handleTransferNotification(_ data: Data) {
        guard let commandByte = data.first,
              let command = PowerCoreBLE.TransferCommand(rawValue: commandByte) else { return }

        switch command {
        case .complete:
            // Ignore a completion/error notification that arrives after cancelUpload()
            // already cleared state — otherwise a stale in-flight notify for the
            // cancelled transfer can flip transferState right back.
            guard pendingUpload != nil else { return }
            transferState = .completed
            pendingUpload = nil
        case .error:
            guard pendingUpload != nil else { return }
            let code = data.count > 1 ? data[1] : 0
            transferState = .failed("Device reported error code \(code)")
            pendingUpload = nil
        default:
            break
        }
    }
}
