//
//  SoundPack.swift
//  Power Core
//

import Foundation

/// A purchasable or built-in sound available to assign to a device slot.
struct SoundPack: Identifiable, Hashable, Codable {
    let id: String                  // matches a StoreKit product ID for paid packs
    let name: String
    let previewAssetName: String    // bundled short preview clip, or remote URL string
    let isBuiltIn: Bool
    let priceDisplay: String?       // nil for built-in / already-owned sounds
    let compatibleSlots: [PowerCoreBLE.SoundSlot]

    static let builtIns: [SoundPack] = [
        SoundPack(
            id: "builtin.bump",
            name: "Classic Bump",
            previewAssetName: "bump",
            isBuiltIn: true,
            priceDisplay: nil,
            compatibleSlots: [.bump]
        ),
        SoundPack(
            id: "builtin.speedloop",
            name: "Classic Speed Loop",
            previewAssetName: "speed_loop",
            isBuiltIn: true,
            priceDisplay: nil,
            compatibleSlots: [.speedLoop]
        )
    ]
}

/// Local ownership + install status, separate from the catalog metadata above.
/// Kept apart from `SoundPack` so StoreKit entitlement refreshes don't need
/// to touch catalog data, and so we can track "purchased but not yet
/// transferred to the device" independently of "purchased."
struct SoundOwnership: Codable {
    var isPurchased: Bool
    var installedSlot: PowerCoreBLE.SoundSlot?
}
