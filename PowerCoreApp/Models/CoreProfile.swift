import Foundation

struct CoreProfile: Codable, Hashable {
    enum Rarity: String, Codable, CaseIterable {
        case common = "COMMON"
        case rare = "RARE"
        case epic = "EPIC"
        case legendary = "LEGENDARY"
    }

    enum CoreType: String, Codable, CaseIterable, Identifiable {
        case rocket = "Rocket Core"
        case dragon = "Dragon Core"
        case ghost = "Ghost Core"
        case storm = "Storm Core"
        case phoenix = "Phoenix Core"
        case titan = "Titan Core"
        case prism = "Prism Core"
        case void = "Void Core"

        var id: String { rawValue }

        var assetName: String {
            switch self {
            case .rocket: return "RocketCore"
            case .dragon: return "DragonCore"
            case .ghost: return "GhostCore"
            case .storm: return "StormCore"
            case .phoenix: return "PhoenixCore"
            case .titan: return "TitanCore"
            case .prism: return "PrismCore"
            case .void: return "VoidCore"
            }
        }

        var symbol: String {
            switch self {
            case .rocket: return "rocket.fill"
            case .dragon: return "flame.fill"
            case .ghost: return "moon.stars.fill"
            case .storm: return "bolt.fill"
            case .phoenix: return "sun.max.fill"
            case .titan: return "shield.fill"
            case .prism: return "sparkles"
            case .void: return "circle.hexagongrid.fill"
            }
        }

        var tagline: String {
            switch self {
            case .rocket: return "Built for impossible speed"
            case .dragon: return "Awaken the fire"
            case .ghost: return "Ride beyond the shadows"
            case .storm: return "Charge the atmosphere"
            case .phoenix: return "Rise stronger every ride"
            case .titan: return "Unbreakable momentum"
            case .prism: return "Every color. Every possibility."
            case .void: return "A signal from beyond"
            }
        }

        var lore: String {
            switch self {
            case .rocket: return "The first shard to wake. It turns motion into a blazing propulsion signal."
            case .dragon: return "A wild core that responds to sharp turns, jumps, and fearless riders."
            case .ghost: return "Quiet at rest, impossible to ignore once the sun goes down."
            case .storm: return "Stores energy from every burst of speed and releases it as light."
            case .phoenix: return "Its signal grows stronger after every fall, restart, and comeback."
            case .titan: return "Dense, ancient, and steady. Titan Cores reward endurance over speed."
            case .prism: return "A rare crystalline shard that refracts the personalities of nearby Cores."
            case .void: return "The least understood shard. It appears only when the network is almost silent."
            }
        }

        var rarity: Rarity {
            switch self {
            case .rocket, .phoenix: return .legendary
            case .dragon, .storm: return .rare
            case .ghost, .prism, .void: return .epic
            case .titan: return .common
            }
        }

        var accentHex: String {
            switch self {
            case .rocket: return "FF6A00"
            case .dragon: return "32FF84"
            case .ghost: return "B15CFF"
            case .storm: return "00B8FF"
            case .phoenix: return "FF8A00"
            case .titan: return "FFC13D"
            case .prism: return "43D9FF"
            case .void: return "8B3DFF"
            }
        }
    }

    var name: String = "Nova"
    var type: CoreType = .storm
    var level: Int = 12
    var energy: Int = 820
    var energyToNextLevel: Int = 1000
    var totalDistanceMeters: Double = 18_420
    var rideStreakDays: Int = 4
    var discoveredCoreIDs: Set<String> = [
        CoreType.rocket.rawValue,
        CoreType.dragon.rawValue,
        CoreType.ghost.rawValue,
        CoreType.storm.rawValue,
        CoreType.phoenix.rawValue,
        CoreType.prism.rawValue,
        CoreType.void.rawValue
    ]

    var energyProgress: Double {
        min(Double(energy) / Double(max(energyToNextLevel, 1)), 1)
    }
}
