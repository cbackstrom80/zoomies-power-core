import SwiftUI

struct CosmicArchiveView: View {
    @EnvironmentObject private var game: GameState
    @State private var filter: ArchiveFilter = .all
    @State private var selectedCore: CoreProfile.CoreType?

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        filterPicker
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(filteredCores) { type in
                                archiveCard(type)
                            }
                        }
                        archiveProgress
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedCore) { type in
                CoreDetailSheet(type: type)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("COSMIC ARCHIVE")
                .font(PowerCoreTheme.displayFont(28))
            Text("Your collection. Your universe.")
                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.62))
            HStack {
                StatusPill(title: "\(discoveredCount) / \(CoreProfile.CoreType.allCases.count) collected", systemImage: "cube.fill", color: PowerCoreTheme.orange)
                Spacer()
            }
        }
        .padding(.top, 12)
    }

    private var filterPicker: some View {
        Picker("Archive filter", selection: $filter) {
            ForEach(ArchiveFilter.allCases) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
    }

    private func archiveCard(_ type: CoreProfile.CoreType) -> some View {
        let unlocked = isUnlocked(type)
        let active = type == game.profile.type
        let accent = Color(hex: type.accentHex)

        return Button {
            if unlocked { selectedCore = type }
        } label: {
            NeonCard(accent: active ? accent : PowerCoreTheme.textPrimary.opacity(0.18), padding: 10) {
                VStack(spacing: 6) {
                    ZStack {
                        CoreArtView(type: type, size: 135, animated: active)
                            .saturation(unlocked ? 1 : 0)
                            .opacity(unlocked ? 1 : 0.22)
                        if !unlocked {
                            Image(systemName: "lock.fill")
                                .font(.title2)
                                .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.68))
                        }
                    }
                    Text(unlocked ? type.rawValue.uppercased() : "UNDISCOVERED")
                        .font(.caption.bold())
                        .tracking(0.7)
                        .foregroundStyle(PowerCoreTheme.textPrimary)
                        .lineLimit(1)
                    if unlocked {
                        RarityBadge(rarity: type.rarity)
                    } else {
                        Text("FIND IN MISSIONS")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.42))
                    }
                    if active {
                        StatusPill(title: "Active", systemImage: "checkmark", color: accent)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .disabled(!unlocked)
    }

    private var archiveProgress: some View {
        NeonCard(accent: PowerCoreTheme.energyBlue) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("ARCHIVE PROGRESS")
                        .font(.caption.bold())
                        .tracking(1)
                    Spacer()
                    Text("\(discoveredCount) / \(CoreProfile.CoreType.allCases.count)")
                        .font(.caption.monospacedDigit().bold())
                }
                EnergyBar(
                    progress: Double(discoveredCount) / Double(CoreProfile.CoreType.allCases.count),
                    color: PowerCoreTheme.energyBlue
                )
            }
        }
    }

    private var discoveredCount: Int {
        CoreProfile.CoreType.allCases.filter(isUnlocked).count
    }

    private func isUnlocked(_ type: CoreProfile.CoreType) -> Bool {
        game.profile.discoveredCoreIDs.contains(type.rawValue) || type == game.profile.type
    }

    private var filteredCores: [CoreProfile.CoreType] {
        CoreProfile.CoreType.allCases.filter { type in
            switch filter {
            case .all: return true
            case .collected: return isUnlocked(type)
            case .legendary: return type.rarity == .legendary
            case .locked: return !isUnlocked(type)
            }
        }
    }
}

private enum ArchiveFilter: String, CaseIterable, Identifiable {
    case all = "ALL"
    case collected = "CORES"
    case legendary = "LEGEND"
    case locked = "LOCKED"
    var id: String { rawValue }
}

private struct CoreDetailSheet: View {
    @EnvironmentObject private var game: GameState
    let type: CoreProfile.CoreType
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            PowerCoreBackground()
            VStack(spacing: 18) {
                Capsule().fill(PowerCoreTheme.textPrimary.opacity(0.25)).frame(width: 44, height: 5)
                CoreArtView(type: type, size: 250)
                RarityBadge(rarity: type.rarity)
                Text(type.rawValue.uppercased())
                    .font(PowerCoreTheme.displayFont(28))
                Text(type.tagline)
                    .font(.headline)
                    .foregroundStyle(Color(hex: type.accentHex))
                Text(type.lore)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.7))
                Button {
                    game.selectCore(type)
                    dismiss()
                } label: {
                    Label(type == game.profile.type ? "ACTIVE CORE" : "ACTIVATE CORE", systemImage: "bolt.fill")
                }
                .buttonStyle(PrimaryGlowButtonStyle(color: Color(hex: type.accentHex)))
                .disabled(type == game.profile.type)
            }
            .padding()
        }
        .presentationDetents([.large])
    }
}
