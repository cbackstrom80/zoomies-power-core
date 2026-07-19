import SwiftUI
import Combine

struct ContentView: View {
    @StateObject private var knownDeviceStore: KnownDeviceStore
    @StateObject private var bleManager: BLEManager
    @StateObject private var apiClient: APIClient
    @StateObject private var accountManager: AccountManager
    @StateObject private var storeManager: StoreManager
    @StateObject private var gameState = GameState()
    @StateObject private var phoneConnectivity = PhoneConnectivitySession()
    @StateObject private var locationManager = LocationManager()
    @StateObject private var skinManager = SkinManager()
    @AppStorage("powercore.didCompleteOnboarding") private var didCompleteOnboarding = false
    @State private var selectedTab: AppTab = .home

    init() {
        let store = KnownDeviceStore()
        _knownDeviceStore = StateObject(wrappedValue: store)
        _bleManager = StateObject(wrappedValue: BLEManager(knownDeviceStore: store))

        let client = APIClient()
        _apiClient = StateObject(wrappedValue: client)
        _accountManager = StateObject(wrappedValue: AccountManager(apiClient: client))
        _storeManager = StateObject(wrappedValue: StoreManager(apiClient: client))
    }

    var body: some View {
        Group {
            if didCompleteOnboarding {
                mainTabs
            } else {
                OnboardingView {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        didCompleteOnboarding = true
                    }
                }
            }
        }
        .id(skinManager.current)
        .preferredColorScheme(skinManager.current == .cosmicMeteor ? .dark : .light)
        .environmentObject(bleManager)
        .environmentObject(apiClient)
        .environmentObject(accountManager)
        .environmentObject(storeManager)
        .environmentObject(knownDeviceStore)
        .environmentObject(gameState)
        .environmentObject(locationManager)
        .environmentObject(skinManager)
        .task { bleManager.attemptAutoReconnect() }
        .task { phoneConnectivity.activate(bleManager: bleManager, knownDeviceStore: knownDeviceStore) }
        .onReceive(bleManager.$liveStatus.compactMap { $0 }) { status in
            gameState.applyLiveStatus(status)
        }
        .onReceive(bleManager.$encounterEvent.compactMap { $0 }) { event in
            gameState.applyEncounterEvent(event)
        }
        .onChange(of: gameState.isRiding) { _, riding in
            if riding && gameState.guardian.locationSharingEnabled {
                locationManager.startTracking()
            } else {
                locationManager.stopTracking()
            }
        }
        .onReceive(locationManager.$isActivelyTracking) { gameState.isGPSTrackingActive = $0 }
        .onReceive(locationManager.distanceDeltaPublisher) { gameState.addRideDistance($0) }
        .task { await storeManager.loadCatalog() }
        .onChange(of: storeManager.catalog) { _, _ in syncVoiceEntitlements() }
        .onChange(of: bleManager.connectionState) { _, state in
            if case .connected = state { syncVoiceEntitlements() }
        }
    }

    /// Pushes every voice this account owns (built-in + purchased) to the
    /// toy as a bitmap, so it enforces the unlock even offline. Triggered
    /// whenever the catalog refreshes or a new connection completes --
    /// either could mean the toy's current bitmap is stale.
    private func syncVoiceEntitlements() {
        let ownedVoiceIndices = Set(
            storeManager.catalog
                .filter { $0.owned && $0.packType == "voice" }
                .compactMap { $0.voiceIndex }
        )
        guard !ownedVoiceIndices.isEmpty else { return }
        bleManager.syncVoiceEntitlements(ownedVoiceIndices)
    }

    private var mainTabs: some View {
        TabView(selection: $selectedTab) {
            CoreHomeView(startRide: { selectedTab = .ride })
                .tag(AppTab.home)
                .tabItem { Label("Home", systemImage: "house.fill") }

            RideModeView()
                .tag(AppTab.ride)
                .tabItem { Label("Ride", systemImage: "bicycle") }

            CosmicArchiveView()
                .tag(AppTab.archive)
                .tabItem { Label("Cores", systemImage: "cube.fill") }

            SoundLibraryView()
                .tag(AppTab.sounds)
                .tabItem { Label("Sounds", systemImage: "waveform") }

            MissionsView()
                .tag(AppTab.missions)
                .tabItem { Label("Missions", systemImage: "flag.fill") }

            GuardianView()
                .tag(AppTab.guardian)
                .tabItem { Label("Guardian", systemImage: "shield.fill") }
        }
        .tint(PowerCoreTheme.orange)
        .toolbarBackground(PowerCoreTheme.space.opacity(0.96), for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}

enum AppTab: Hashable {
    case home, ride, archive, sounds, missions, guardian
}

#Preview { ContentView() }
