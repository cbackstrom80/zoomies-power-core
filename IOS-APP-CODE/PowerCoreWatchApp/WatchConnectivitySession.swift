//
//  WatchConnectivitySession.swift
//  PowerCoreWatchApp
//
//  Watch-only. Receives the phone's relayed live BLE state (see
//  PowerCoreApp/Connectivity/PhoneConnectivitySession.swift) and exposes a
//  freshness check the watch UI uses to decide between "companion" (data
//  via the phone) and "standalone" (the watch's own direct BLE connection).
//

import Foundation
import WatchConnectivity
import Combine

@MainActor
final class WatchConnectivitySession: NSObject, ObservableObject {
    @Published private(set) var latestLiveStatus: PowerCoreBLE.LiveStatus?
    @Published private(set) var phoneConnectionState: String = "disconnected"
    @Published private(set) var lastContextReceivedAt: Date?
    @Published private(set) var relayedKnownDevices: [KnownDevice] = []

    private var session: WCSession?
    /// How long a phone-relayed context is trusted before it's treated as
    /// stale — past this, the watch falls back to offering its own direct
    /// BLE connection rather than showing a frozen "connected" glance.
    private let freshnessWindow: TimeInterval = 8

    var isPhoneDataFresh: Bool {
        guard let lastContextReceivedAt else { return false }
        return Date().timeIntervalSince(lastContextReceivedAt) < freshnessWindow
            && phoneConnectionState == "connected"
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        session = WCSession.default
        session?.delegate = self
        session?.activate()
    }

    /// Best-effort: asks the phone to disconnect before the watch attempts
    /// its own direct connection (the firmware only supports one BLE
    /// central at a time). If the phone is unreachable, it almost certainly
    /// isn't holding the connection anyway, so the caller should proceed
    /// regardless of whether this succeeds.
    func requestPhoneRelease(completion: @escaping (Bool) -> Void) {
        guard let session, session.isReachable else {
            completion(false)
            return
        }
        session.sendMessage(["request": "requestPhoneRelease"], replyHandler: { _ in
            completion(true)
        }, errorHandler: { _ in
            completion(false)
        })
    }

    private func apply(context: [String: Any]) {
        lastContextReceivedAt = context["updatedAt"] as? Date ?? Date()
        phoneConnectionState = context["connectionState"] as? String ?? "disconnected"
        if let raw = context["liveStatusData"] as? Data {
            latestLiveStatus = PowerCoreBLE.LiveStatus(data: raw)
        }
        if let devicesData = context["knownDevicesData"] as? Data,
           let decoded = try? JSONDecoder().decode([KnownDevice].self, from: devicesData) {
            relayedKnownDevices = decoded
        }
    }
}

extension WatchConnectivitySession: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in
            if let context = session.receivedApplicationContext as [String: Any]?, !context.isEmpty {
                apply(context: context)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in apply(context: applicationContext) }
    }

    // `sessionDidBecomeInactive`/`sessionDidDeactivate` are unavailable on
    // watchOS proper (they only matter for iOS/macOS switching between
    // multiple paired watches), but Xcode also compiles this file under a
    // non-watchOS host triple as part of the embedding iOS scheme's
    // macro-plugin support pass, where the protocol does require them --
    // this satisfies both.
    #if !os(watchOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {}
    #endif
}
