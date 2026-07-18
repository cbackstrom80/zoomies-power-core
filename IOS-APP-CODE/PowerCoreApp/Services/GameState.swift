import Foundation
import SwiftUI

@MainActor
final class GameState: ObservableObject {
    @Published var profile: CoreProfile
    @Published var missions: [Mission]
    @Published var encounters: [CoreEncounter]
    @Published var guardian: GuardianSettings

    @Published var batteryPercent: Int = 82
    @Published var isInMotion = false
    @Published var nearbyCore: CoreEncounter?

    @Published var isRiding = false
    /// True while real GPS distance is actively being measured (see
    /// LocationManager, wired up in ContentView) -- gates simulateRideTick's
    /// own fake distance increment so demo and GPS distance never double-count.
    @Published var isGPSTrackingActive = false
    @Published var currentSpeedKPH: Double = 0
    @Published var maxSpeedKPH: Double = 0
    @Published var rideElapsedSeconds: TimeInterval = 0
    @Published var rideDistanceKM: Double = 0
    @Published var resonanceStrength: Int = 34
    @Published var lastCrashDetectedAt: Date?

    private let key = "com.powercore.toys.gameState.v3"
    private var rideTask: Task<Void, Never>?
    /// Next rideElapsedSeconds threshold that awards passive ride energy —
    /// a running threshold rather than `Int(rideElapsedSeconds) % 4 == 0`,
    /// which double-fired whenever two consecutive 0.8s ticks floored to the
    /// same multiple of 4.
    private var nextEnergyAwardAt: TimeInterval = 4

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            profile = saved.profile
            missions = saved.missions
            encounters = saved.encounters
            guardian = saved.guardian
        } else {
            profile = CoreProfile()
            missions = Mission.starter
            encounters = []
            guardian = GuardianSettings()
        }
    }

    func startRide() {
        guard !isRiding else { return }
        isRiding = true
        isInMotion = true
        rideElapsedSeconds = 0
        rideDistanceKM = 0
        currentSpeedKPH = 8
        maxSpeedKPH = 8
        nextEnergyAwardAt = 4

        rideTask?.cancel()
        rideTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let self else { return }
                self.simulateRideTick()
            }
        }
    }

    func endRide() {
        rideTask?.cancel()
        rideTask = nil
        isRiding = false
        isInMotion = false
        currentSpeedKPH = 0
        save()
    }

    func simulateRideTick() {
        guard isRiding else { return }
        let target = Double.random(in: 12...31)
        currentSpeedKPH += (target - currentSpeedKPH) * 0.35
        maxSpeedKPH = max(maxSpeedKPH, currentSpeedKPH)
        rideElapsedSeconds += 0.8

        // Real GPS distance (see LocationManager) takes over once active --
        // this fake random-walk increment would otherwise double-count on
        // top of it.
        if !isGPSTrackingActive {
            let distanceIncrementKM = currentSpeedKPH * (0.8 / 3600)
            addRideDistance(distanceIncrementKM)
        }

        resonanceStrength = min(100, max(8, Int(currentSpeedKPH * 2.7 + Double.random(in: -8...8))))

        if rideElapsedSeconds >= nextEnergyAwardAt {
            addEnergy(2, shouldSave: false)
            nextEnergyAwardAt += 4
        }
    }

    /// Adds a chunk of real ride distance -- shared by the demo tick above
    /// and by real GPS updates (see LocationManager, wired up in
    /// ContentView) so both sources go through one accumulation path.
    func addRideDistance(_ deltaKM: Double) {
        guard deltaKM > 0 else { return }
        rideDistanceKM += deltaKM
        profile.totalDistanceMeters += deltaKM * 1000
        if let index = missions.firstIndex(where: { $0.type == .distance && !$0.isComplete }) {
            missions[index].progress = min(missions[index].target, missions[index].progress + deltaKM * 1000)
        }
    }

    func applyLiveStatus(_ status: PowerCoreBLE.LiveStatus) {
        batteryPercent = Int(status.batteryPercent)
        isInMotion = status.inMotion
        currentSpeedKPH = status.speedKPH
        maxSpeedKPH = max(maxSpeedKPH, status.speedKPH)
        resonanceStrength = Int(status.resonanceStrength)
        if status.impactDetected {
            lastCrashDetectedAt = Date()
        }
    }

    func addEnergy(_ amount: Int, shouldSave: Bool = true) {
        profile.energy += amount
        while profile.energy >= profile.energyToNextLevel {
            profile.energy -= profile.energyToNextLevel
            profile.level += 1
            profile.energyToNextLevel = Int(Double(profile.energyToNextLevel) * 1.18)
        }
        if shouldSave { save() }
    }

    func simulateEncounter() {
        nearbyCore = .demo
    }

    func applyEncounterEvent(_ event: PowerCoreBLE.EncounterEvent) {
        let type: CoreProfile.CoreType
        switch event.remoteCoreKind {
        case .rocket: type = .rocket
        case .dragon: type = .dragon
        case .ghost: type = .ghost
        case .storm: type = .storm
        case .phoenix: type = .phoenix
        case .titan: type = .titan
        case .prism: type = .prism
        case .void: type = .void
        }

        let names: [CoreProfile.CoreType: String] = [
            .rocket: "Comet", .dragon: "Blaze", .ghost: "Echo", .storm: "Volt",
            .phoenix: "Ember", .titan: "Atlas", .prism: "Nova", .void: "Nyx"
        ]
        nearbyCore = CoreEncounter(
            id: UUID(),
            remoteCoreName: names[type] ?? "Unknown Shard",
            remoteCoreType: type,
            date: Date(),
            energyEarned: 250,
            signalStrength: Int(event.signalStrength)
        )
    }

    /// Takes the specific encounter the caller showed the user (rather than
    /// implicitly reading `nearbyCore`) and only applies it if it's still the
    /// pending one — guards against a new encounter replacing `nearbyCore`
    /// while an EncounterSheet's confirm action is mid-flight.
    func acceptEncounter(_ encounter: CoreEncounter) {
        guard nearbyCore?.id == encounter.id else { return }
        encounters.insert(encounter, at: 0)
        profile.discoveredCoreIDs.insert(encounter.remoteCoreType.rawValue)
        addEnergy(encounter.energyEarned, shouldSave: false)
        nearbyCore = nil

        if let index = missions.firstIndex(where: { $0.type == .encounter && !$0.isComplete }) {
            missions[index].progress = missions[index].target
        }
        save()
    }

    func selectCore(_ type: CoreProfile.CoreType) {
        profile.type = type
        save()
    }

    func advanceDemoMission() {
        guard let index = missions.firstIndex(where: { !$0.isComplete }) else { return }
        let increment = max(missions[index].target * 0.25, 1)
        missions[index].progress = min(missions[index].target, missions[index].progress + increment)
        if missions[index].isComplete {
            addEnergy(missions[index].rewardEnergy, shouldSave: false)
        }
        save()
    }

    func resetDemoData() {
        rideTask?.cancel()
        profile = CoreProfile()
        missions = Mission.starter
        encounters = []
        guardian = GuardianSettings()
        batteryPercent = 82
        isInMotion = false
        nearbyCore = nil
        isRiding = false
        isGPSTrackingActive = false
        currentSpeedKPH = 0
        maxSpeedKPH = 0
        rideElapsedSeconds = 0
        rideDistanceKM = 0
        resonanceStrength = 34
        lastCrashDetectedAt = nil
        nextEnergyAwardAt = 4
        save()
    }

    func save() {
        if let data = try? JSONEncoder().encode(
            Snapshot(profile: profile, missions: missions, encounters: encounters, guardian: guardian)
        ) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private struct Snapshot: Codable {
        let profile: CoreProfile
        let missions: [Mission]
        let encounters: [CoreEncounter]
        let guardian: GuardianSettings
    }
}
