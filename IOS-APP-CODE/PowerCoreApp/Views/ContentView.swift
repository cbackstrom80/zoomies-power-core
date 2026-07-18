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
        .environmentObject(bleManager)
        .environmentObject(apiClient)
        .environmentObject(accountManager)
        .environmentObject(storeManager)
        .environmentObject(knownDeviceStore)
        .environmentObject(gameState)
        .task { bleManager.attemptAutoReconnect() }
        .task { phoneConnectivity.activate(bleManager: bleManager, knownDeviceStore: knownDeviceStore) }
        .onReceive(bleManager.$liveStatus.compactMap { $0 }) { status in
            gameState.applyLiveStatus(status)
        }
        .onReceive(bleManager.$encounterEvent.compactMap { $0 }) { event in
            gameState.applyEncounterEvent(event)
        }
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
    case home, ride, archive, missions, guardian
}

#Preview { ContentView() }
