import Foundation

struct CoreEncounter: Identifiable, Codable, Hashable {
    let id: UUID
    let remoteCoreName: String
    let remoteCoreType: CoreProfile.CoreType
    let date: Date
    let energyEarned: Int
    let signalStrength: Int

    static let demo = CoreEncounter(
        id: UUID(),
        remoteCoreName: "Blaze",
        remoteCoreType: .dragon,
        date: Date(),
        energyEarned: 250,
        signalStrength: 82
    )
}
