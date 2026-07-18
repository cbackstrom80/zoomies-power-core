//
//  KnownDevice.swift
//  Power Core
//
//  A physical toy the user has paired, persisted locally and keyed by the
//  firmware-reported serial (PowerCoreBLE.DeviceInfo.serialID) rather than
//  CBPeripheral.identifier — the CoreBluetooth identifier is scoped to
//  this iOS device's pairing table and won't survive a phone change,
//  app reinstall in some cases, or Bluetooth cache reset. Serial does.
//

import Foundation
import CoreBluetooth

struct KnownDevice: Identifiable, Codable, Hashable {
    /// Factory-unique serial from DeviceInfo.serialID. This, not `id`, is
    /// the real identity — `id` exists to satisfy `Identifiable` cheaply.
    let serialID: UInt64
    var nickname: String
    var modelTypeRaw: UInt8
    var lastKnownFirmwareMajor: UInt8
    var lastKnownFirmwareMinor: UInt8
    var lastConnectedAt: Date
    /// Last CBPeripheral.identifier we successfully connected through, used
    /// as a fast-path for `retrievePeripherals(withIdentifiers:)` before
    /// falling back to a fresh scan-and-match-by-serial.
    var lastPeripheralUUID: UUID?

    var id: UInt64 { serialID }

    var modelType: PowerCoreBLE.ModelType {
        PowerCoreBLE.ModelType(rawValue: modelTypeRaw)
    }

    var serialSuffix: String {
        String(format: "%04X", serialID & 0xFFFF)
    }

    var firmwareDisplay: String {
        "v\(lastKnownFirmwareMajor).\(lastKnownFirmwareMinor)"
    }

    var meetsMinimumFirmwareForEncounterMode: Bool {
        let min = PowerCoreBLE.minimumFirmwareForEncounterMode
        if lastKnownFirmwareMajor != min.major {
            return lastKnownFirmwareMajor > min.major
        }
        return lastKnownFirmwareMinor >= min.minor
    }

    init(deviceInfo: PowerCoreBLE.DeviceInfo, peripheralUUID: UUID?, nickname: String? = nil) {
        self.serialID = deviceInfo.serialID
        self.nickname = nickname ?? "Power Core-\(deviceInfo.serialSuffix)"
        self.modelTypeRaw = deviceInfo.modelType.rawValue
        self.lastKnownFirmwareMajor = deviceInfo.firmwareMajor
        self.lastKnownFirmwareMinor = deviceInfo.firmwareMinor
        self.lastConnectedAt = Date()
        self.lastPeripheralUUID = peripheralUUID
    }
}

/// Local persistence for known devices. Swap the storage backend (e.g. for
/// server-synced ownership per the plan doc's "Ownership / transfer"
/// section) without touching call sites — everything goes through this.
@MainActor
final class KnownDeviceStore: ObservableObject {

    @Published private(set) var devices: [KnownDevice] = []

    private let defaultsKey = "com.powercore.toys.knownDevices"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func upsert(_ device: KnownDevice) {
        if let index = devices.firstIndex(where: { $0.serialID == device.serialID }) {
            // Preserve the user's chosen nickname; refresh everything else
            // (firmware version, last-connected, peripheral UUID) from the
            // fresh read.
            var merged = device
            merged.nickname = devices[index].nickname
            devices[index] = merged
        } else {
            devices.append(device)
        }
        save()
    }

    func rename(serialID: UInt64, to nickname: String) {
        guard let index = devices.firstIndex(where: { $0.serialID == serialID }) else { return }
        devices[index].nickname = nickname
        save()
    }

    /// Forgets a toy locally. Per the plan doc's ownership/transfer notes,
    /// this is also where a future server-side "release this serial" call
    /// would go if a device is being sold or gifted.
    ///
    /// No caller does this yet, but whenever one is added: if `serialID` is
    /// the currently-connected device, disconnect `BLEManager` *before*
    /// calling this — forgetting a device doesn't currently tear down a live
    /// BLE connection, so the app would keep talking to a toy it no longer
    /// considers paired.
    func forget(serialID: UInt64) {
        devices.removeAll { $0.serialID == serialID }
        save()
    }

    private func load() {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([KnownDevice].self, from: data) else { return }
        devices = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
