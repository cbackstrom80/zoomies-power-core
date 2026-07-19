//
//  AppSkin.swift
//  Power Core
//
//  Two visual directions from the 2026-07-18 ChatGPT reference images
//  (see BRANDING/reference/chatgpt-2026-07-18/), wired in as a runtime-
//  switchable skin rather than a one-time rebrand.
//

import Foundation
import SwiftUI

enum AppSkin: String, CaseIterable, Codable {
    case cosmicMeteor
    case cleanMinimal

    var displayName: String {
        switch self {
        case .cosmicMeteor: return "Cosmic"
        case .cleanMinimal: return "Minimal"
        }
    }
}

/// The one piece of shared mutable state every `PowerCoreTheme` token
/// reads. Setting `current` updates `PowerCoreTheme.activeSkin`
/// immediately; `ContentView` forces a full view-tree re-render on change
/// via `.id(skinManager.current)`, so the 80+ existing
/// `PowerCoreTheme.xxx` call sites across the app pick up the new values
/// with no per-view changes needed.
@MainActor
final class SkinManager: ObservableObject {
    @AppStorage("powercore.appSkin") private var storedRawValue = AppSkin.cosmicMeteor.rawValue
    @Published private(set) var current: AppSkin

    init() {
        let initial = AppSkin(rawValue: UserDefaults.standard.string(forKey: "powercore.appSkin") ?? "") ?? .cosmicMeteor
        current = initial
        PowerCoreTheme.activeSkin = initial
    }

    func setSkin(_ skin: AppSkin) {
        current = skin
        storedRawValue = skin.rawValue
        PowerCoreTheme.activeSkin = skin
    }
}
