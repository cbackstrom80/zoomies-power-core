//
//  PowerCoreWatchApp.swift
//  PowerCoreWatchApp
//
//  Standalone watchOS entry point. Constructs its own BLEManager/GameState
//  (same classes the phone app uses — see PowerCoreApp/) so the watch can
//  connect directly to a Core when the phone isn't available, in addition
//  to showing data relayed from the phone when it is.
//

import SwiftUI

@main
struct PowerCoreWatchApp: App {
    @StateObject private var knownDeviceStore: KnownDeviceStore
    @StateObject private var bleManager: BLEManager
    @StateObject private var gameState = GameState()
    @StateObject private var connectivity = WatchConnectivitySession()

    init() {
        let store = KnownDeviceStore()
        _knownDeviceStore = StateObject(wrappedValue: store)
        _bleManager = StateObject(wrappedValue: BLEManager(knownDeviceStore: store))
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(bleManager)
                .environmentObject(knownDeviceStore)
                .environmentObject(gameState)
                .environmentObject(connectivity)
                .task {
                    connectivity.activate()
                    // Only useful once the watch has connected directly at
                    // least once before (see WatchRootView's "Connect
                    // Directly" comment) — harmlessly no-ops otherwise.
                    bleManager.attemptAutoReconnect()
                }
                .onReceive(bleManager.$liveStatus.compactMap { $0 }) { status in
                    gameState.applyLiveStatus(status)
                }
                .onReceive(bleManager.$encounterEvent.compactMap { $0 }) { event in
                    gameState.applyEncounterEvent(event)
                }
                .onReceive(connectivity.$latestLiveStatus.compactMap { $0 }) { status in
                    // A live direct connection is always the source of
                    // truth — don't let a stale phone-relay tick stomp a
                    // fresher direct read.
                    guard bleManager.connectionState != .connected else { return }
                    gameState.applyLiveStatus(status)
                }
        }
    }
}
