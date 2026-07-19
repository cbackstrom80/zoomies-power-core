//
//  BLEConstants.swift
//  Power Core
//
//  GATT protocol shared with the nRF52840 firmware.
//  NOTE: The firmware does not implement this service yet — this is the
//  contract the app expects. Mirror these UUIDs and semantics on-device
//  when the BLE service is added to src/main.cpp.
//

import Foundation
import CoreBluetooth

enum PowerCoreBLE {

    // MARK: - Service

    /// Primary Power Core service advertised by the toy.
    static let serviceUUID = CBUUID(string: "7A0A0001-8B3D-4F6E-9C2A-1E5B6D7F0001")

    // MARK: - Characteristics

    /// Write: audio chunk payload (raw little-endian Int16 PCM bytes).
    /// Chunked because a single BLE write is capped by negotiated MTU
    /// (typically 182–244 usable bytes on nRF52 after ATT overhead).
    static let audioChunkUUID = CBUUID(string: "7A0A0002-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Write: transfer control commands (see `TransferCommand`).
    /// Notify: transfer status/progress acks from device.
    static let transferControlUUID = CBUUID(string: "7A0A0003-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Read/Write: which sound slot is currently active on the device.
    static let activeSoundUUID = CBUUID(string: "7A0A0004-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Read: fixed-layout struct with serial, model, firmware version, and
    /// flash usage/capacity. See `DeviceInfo` below for the byte layout.
    static let deviceInfoUUID = CBUUID(string: "7A0A0005-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Notify: live status while riding (battery, motion, speed, and impact state).
    static let liveStatusUUID = CBUUID(string: "7A0A0006-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Notify: privacy-preserving encounter events generated when this Core
    /// has remained near another shard long enough to resonate.
    static let encounterEventUUID = CBUUID(string: "7A0A0007-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Read/Write: which Core Voice (real-time synthesized, see
    /// DEVICE-FIRMWARE's VOICE_TABLE) is currently selected, 0-34. The
    /// firmware rejects a write for a voice not present in the unlocked-
    /// voices bitmap and leaves the active voice unchanged.
    static let activeVoiceUUID = CBUUID(string: "7A0A0008-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Write-only 8-byte bitmap (bit N = voice index N unlocked). Sent
    /// after syncing purchases and on every connect so the toy always has
    /// a current view, even if a purchase happened while disconnected.
    static let voiceEntitlementsUUID = CBUUID(string: "7A0A0009-8B3D-4F6E-9C2A-1E5B6D7F0001")

    /// Total number of Core Voices, including index 0 (the free
    /// click-tier engine). Matches VOICE_COUNT in DEVICE-FIRMWARE/src/main.cpp.
    static let voiceCount = 36

    // MARK: - Transfer protocol

    /// Recommended chunk payload size before ATT/L2CAP overhead.
    /// Keep conservative until MTU negotiation confirms a larger size.
    static let defaultChunkSize = 180

    enum TransferCommand: UInt8 {
        /// App -> device. Payload: [slotID: UInt8][totalSamples: UInt32 LE].
        /// (No pitchClass byte -- uploadAudio() below never sends one; this
        /// comment previously claimed it did. DEVICE-FIRMWARE/src/main.cpp's
        /// ble_transfer_control_write_callback() matches this real 6-byte
        /// payload, not the old comment.)
        case beginUpload = 0x01
        /// App -> device. Sent after the final chunk.
        case endUpload = 0x02
        /// App -> device. Abort an in-progress upload.
        case cancelUpload = 0x03
        /// Device -> app notify. Payload: [bytesReceived: UInt32 LE]
        case progress = 0x10
        /// Device -> app notify. Payload: [slotID: UInt8][crc32: UInt32 LE]
        case complete = 0x11
        /// Device -> app notify. Payload: [errorCode: UInt8]
        case error = 0x12
    }

    enum SoundSlot: UInt8, CaseIterable, Identifiable, Codable {
        case bump = 0x00
        case speedLoop = 0x01
        case custom1 = 0x02
        case custom2 = 0x03
        case custom3 = 0x04

        var id: UInt8 { rawValue }

        var displayName: String {
            switch self {
            case .bump: return "Bump"
            case .speedLoop: return "Speed Loop"
            case .custom1: return "Custom Slot 1"
            case .custom2: return "Custom Slot 2"
            case .custom3: return "Custom Slot 3"
            }
        }
    }

    /// Required PCM format for anything written to `audioChunkUUID`.
    /// Matches tools/wav_to_c.py's EXPECTED_* constants exactly — the
    /// firmware playback path assumes this format and does no on-device
    /// resampling or channel mixing.
    enum AudioFormat {
        static let sampleRate: Double = 16_000
        static let channels: UInt32 = 1
        static let bitsPerSample: UInt32 = 16
    }


    enum CoreKind: UInt8 {
        case rocket = 1
        case dragon = 2
        case ghost = 3
        case storm = 4
        case phoenix = 5
        case titan = 6
        case prism = 7
        case void = 8
    }

    /// Privacy-preserving 16-byte encounter payload. It intentionally carries
    /// no child name, account ID, GPS coordinate, or permanent hardware serial.
    ///
    /// [0] version, [1] remote Core kind, [2] strength 0...100, [3] flags,
    /// [4..12) rotating ephemeral ID UInt64, [12..16) encounter nonce UInt32.
    struct EncounterEvent: Equatable {
        static let wireByteCount = 16
        let version: UInt8
        let remoteCoreKind: CoreKind
        let signalStrength: UInt8
        let ephemeralID: UInt64
        let nonce: UInt32

        init?(data: Data) {
            guard data.count >= Self.wireByteCount,
                  let kind = CoreKind(rawValue: data[1]) else { return nil }
            version = data[0]
            remoteCoreKind = kind
            signalStrength = min(data[2], 100)
            ephemeralID = (0..<8).reduce(UInt64(0)) { partial, index in
                partial | UInt64(data[4 + index]) << UInt64(index * 8)
            }
            nonce = (0..<4).reduce(UInt32(0)) { partial, index in
                partial | UInt32(data[12 + index]) << UInt32(index * 8)
            }
        }
    }

    // MARK: - Live telemetry

    /// Versioned 12-byte payload sent through `liveStatusUUID`.
    ///
    /// Wire layout (little-endian):
    /// [0]      protocolVersion UInt8 (currently 1)
    /// [1]      batteryPercent UInt8 (0...100)
    /// [2]      flags UInt8: bit0=in motion, bit1=impact detected,
    ///          bit2=night lighting, bit3=nearby Core detected
    /// [3]      reserved UInt8
    /// [4..6)   speedDeciKPH UInt16
    /// [6..8)   motionMagnitudeMilliG UInt16
    /// [8]      resonanceStrength UInt8 (0...100)
    /// [9]      activeSoundSlot UInt8
    /// [10..12) sequence UInt16
    struct LiveStatus: Equatable {
        static let wireByteCount = 12

        let protocolVersion: UInt8
        let batteryPercent: UInt8
        let inMotion: Bool
        let impactDetected: Bool
        let nightLightingEnabled: Bool
        let nearbyCoreDetected: Bool
        let speedKPH: Double
        let motionMagnitudeMilliG: UInt16
        let resonanceStrength: UInt8
        let activeSoundSlot: SoundSlot?
        let sequence: UInt16

        init?(data: Data) {
            guard data.count >= Self.wireByteCount else { return nil }
            protocolVersion = data[0]
            batteryPercent = min(data[1], 100)
            let flags = data[2]
            inMotion = flags & 0x01 != 0
            impactDetected = flags & 0x02 != 0
            nightLightingEnabled = flags & 0x04 != 0
            nearbyCoreDetected = flags & 0x08 != 0
            let speedRaw = UInt16(data[4]) | UInt16(data[5]) << 8
            speedKPH = Double(speedRaw) / 10.0
            motionMagnitudeMilliG = UInt16(data[6]) | UInt16(data[7]) << 8
            resonanceStrength = min(data[8], 100)
            activeSoundSlot = SoundSlot(rawValue: data[9])
            sequence = UInt16(data[10]) | UInt16(data[11]) << 8
        }
    }

    // MARK: - Device identity

    /// Hardware SKU. Only `.bikeToyV1` exists today; the field is present
    /// from day one so the app never has to hardcode "5 slots, these names"
    /// assumptions that a second product would break.
    enum ModelType: UInt8 {
        case bikeToyV1 = 0x01
        case unknown = 0xFF

        init(rawValue: UInt8) {
            switch rawValue {
            case 0x01: self = .bikeToyV1
            default: self = .unknown
            }
        }

        var displayName: String {
            switch self {
            case .bikeToyV1: return "Power Core Bike Toy"
            case .unknown: return "Unknown Power Core Device"
            }
        }
    }

    /// Decoded payload of `deviceInfoUUID`.
    ///
    /// Wire layout (little-endian, fixed 20 bytes — pad/extend on the
    /// firmware side rather than changing offsets, so older firmware and
    /// newer app builds stay compatible):
    ///   [0..8)   serialID     UInt64  — nRF52840 FICR DEVICEID, factory-unique
    ///   [8)      modelType    UInt8
    ///   [9..11)  fwVersionMaj UInt8, fwVersionMin UInt8
    ///   [11..15) flashUsedBytes  UInt32
    ///   [15..19) flashTotalBytes UInt32
    ///   [19)     reserved     UInt8
    struct DeviceInfo {
        let serialID: UInt64
        let modelType: ModelType
        let firmwareMajor: UInt8
        let firmwareMinor: UInt8
        let flashUsedBytes: UInt32
        let flashTotalBytes: UInt32

        static let wireByteCount = 20

        /// Short, human-distinguishable form matching the suffix firmware
        /// puts in its BLE advertised name, e.g. "4F2A" for "Power Core-4F2A".
        var serialSuffix: String {
            String(format: "%04X", serialID & 0xFFFF)
        }

        var firmwareDisplay: String {
            "v\(firmwareMajor).\(firmwareMinor)"
        }

        init?(data: Data) {
            guard data.count >= Self.wireByteCount else { return nil }
            var offset = 0

            func readUInt64() -> UInt64 {
                let value = data.subdata(in: offset..<offset + 8).withUnsafeBytes { $0.load(as: UInt64.self) }
                offset += 8
                return UInt64(littleEndian: value)
            }
            func readUInt32() -> UInt32 {
                let value = data.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.load(as: UInt32.self) }
                offset += 4
                return UInt32(littleEndian: value)
            }
            func readUInt8() -> UInt8 {
                defer { offset += 1 }
                return data[data.startIndex + offset]
            }

            serialID = readUInt64()
            modelType = ModelType(rawValue: readUInt8())
            firmwareMajor = readUInt8()
            firmwareMinor = readUInt8()
            flashUsedBytes = readUInt32()
            flashTotalBytes = readUInt32()
        }
    }

    /// Minimum firmware version the app will allow into GPS/encounter mode.
    /// Bump this when Phase 2 firmware ships; older units get a "please
    /// update" prompt instead of a silent missing-feature failure.
    static let minimumFirmwareForEncounterMode = (major: UInt8(1), minor: UInt8(2))
}
