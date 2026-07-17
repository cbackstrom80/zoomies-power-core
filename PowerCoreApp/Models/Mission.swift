import Foundation

struct Mission: Identifiable, Codable, Hashable {
    enum MissionType: String, Codable {
        case distance, encounter, streak, nightRide
    }

    let id: UUID
    let title: String
    let story: String
    let type: MissionType
    let target: Double
    var progress: Double
    let rewardEnergy: Int
    let expiresAt: Date?

    var isComplete: Bool { progress >= target }
    var progressFraction: Double { min(progress / max(target, 0.001), 1) }

    var progressLabel: String {
        switch type {
        case .distance:
            return String(format: "%.1f / %.1f km", progress / 1000, target / 1000)
        case .encounter:
            return "\(Int(progress)) / \(Int(target)) resonance"
        case .streak:
            return "\(Int(progress)) / \(Int(target)) days"
        case .nightRide:
            return "\(Int(progress)) / \(Int(target)) night ride"
        }
    }

    static let starter: [Mission] = [
        Mission(
            id: UUID(),
            title: "Charge the Core",
            story: "The shard is hungry. Ride 5 km to restore its signal.",
            type: .distance,
            target: 5_000,
            progress: 1_650,
            rewardEnergy: 500,
            expiresAt: Calendar.current.date(byAdding: .day, value: 1, to: Date())
        ),
        Mission(
            id: UUID(),
            title: "Find Another Shard",
            story: "A nearby Power Core is broadcasting. Get close enough to resonate.",
            type: .encounter,
            target: 1,
            progress: 0,
            rewardEnergy: 400,
            expiresAt: nil
        ),
        Mission(
            id: UUID(),
            title: "Keep the Signal Alive",
            story: "Ride three days in a row before the cosmic trail fades.",
            type: .streak,
            target: 3,
            progress: 2,
            rewardEnergy: 300,
            expiresAt: nil
        ),
        Mission(
            id: UUID(),
            title: "After-Dark Transmission",
            story: "Activate your lights on one supervised evening ride.",
            type: .nightRide,
            target: 1,
            progress: 0,
            rewardEnergy: 350,
            expiresAt: nil
        )
    ]
}
