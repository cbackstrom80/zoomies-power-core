//
//  PhoneConnectivitySession.swift
//  Power Core
//
//  iOS-only. Relays the phone's live BLE state to a paired Watch app over
//  WatchConnectivity so the watch can show "companion" data without opening
//  its own BLE connection while the phone already holds one — the firmware
//  only supports a single simultaneous BLE central (Bluefruit.begin()'s
//  default prph_count = 1), so phone and watch can never both be directly
//  connected at once. See PowerCoreWatchApp/WatchConnectivitySession.swift
//  for the receiving side.
//
//  Everything here is "only the latest value matters" (live status,
//  connection state, known-devices list), so `updateApplicationContext` is
//  used throughout rather than `sendMessage` (real-time, requires
//  reachability) or `transferUserInfo` (queued, guaranteed delivery of
//  every update) — neither of those semantics is needed here, and
//  `updateApplicationContext` is delivered on the watch's next activation
//  even if it wasn't reachable at send time.
//

import Foundation
import WatchConnectivity
import Combine

@MainActor
final class PhoneConnectivitySession: NSObject, ObservableObject {
    private var session: WCSession?
    private var cancellables = Set<AnyCancellable>()
    private weak var bleManager: BLEManager?

    func activate(bleManager: BLEManager, knownDeviceStore: KnownDeviceStore) {
        guard WCSession.isSupported() else { return }
        self.bleManager = bleManager

        session = WCSession.default
        session?.delegate = self
        session?.activate()

        bleManager.$connectionState
            .combineLatest(bleManager.$rawLiveStatusData, knownDeviceStore.$devices)
            .sink { [weak self] connectionState, rawLiveStatus, devices in
                self?.pushContext(connectionState: connectionState, rawLiveStatus: rawLiveStatus, devices: devices)
            }
            .store(in: &cancellables)
    }

    private func pushContext(
        connectionState: BLEManager.ConnectionState,
        rawLiveStatus: Data?,
        devices: [KnownDevice]
    ) {
        guard let session, session.activationState == .activated else { return }
        var context: [String: Any] = [
            "connectionState": connectionState.wireValue,
            "updatedAt": Date(),
        ]
        if let rawLiveStatus {
            context["liveStatusData"] = rawLiveStatus
        }
        if let devicesData = try? JSONEncoder().encode(devices) {
            context["knownDevicesData"] = devicesData
        }
        try? session.updateApplicationContext(context)
    }
}

extension PhoneConnectivitySession: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {}

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    /// Handles the watch's "I'm about to try a direct connection, please
    /// let go" handoff request — see WatchConnectivitySession.requestPhoneRelease.
    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        Task { @MainActor in
            if message["request"] as? String == "requestPhoneRelease" {
                bleManager?.disconnect()
            }
            replyHandler(["ok": true])
        }
    }
}

private extension BLEManager.ConnectionState {
    var wireValue: String {
        switch self {
        case .connected: return "connected"
        case .awaitingPairingConfirmation: return "awaitingPairing"
        case .unknown, .bluetoothOff, .scanning, .connecting, .discoveringServices, .disconnected:
            return "disconnected"
        }
    }
}
