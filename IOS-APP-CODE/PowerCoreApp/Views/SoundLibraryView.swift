//
//  SoundLibraryView.swift
//  Power Core
//

import SwiftUI
import UniformTypeIdentifiers

struct SoundLibraryView: View {
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var store: StoreManager
    @State private var isImporterPresented = false
    @State private var isSlotPickerPresented = false
    @State private var pendingImportURL: URL?
    @State private var isInstallSlotPickerPresented = false
    @State private var pendingInstallPack: SoundPackDTO?
    @State private var isStorePresented = false
    @State private var conversionError: String?

    /// Purchased/entitled sample packs, excluding built-ins (those already
    /// ship with the app and are listed separately above).
    private var ownedPacks: [SoundPackDTO] {
        store.catalog.filter { $0.owned && !$0.isBuiltIn && $0.packType == "sample" }
    }

    /// Core Voices this account is entitled to (built-in + purchased) --
    /// "installing" one is just a BLE write of its voiceIndex, no
    /// download/convert/chunked-upload, since voices are synthesized
    /// on-device rather than sample-based. See PLANNING plan doc
    /// "Core Voices — Unlockable Synthesized Sounds".
    private var ownedVoicePacks: [SoundPackDTO] {
        store.catalog.filter { $0.owned && $0.packType == "voice" }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                List {
                    Section("Built-in") {
                        ForEach(SoundPack.builtIns) { pack in
                            HStack {
                                Image(systemName: "waveform")
                                Text(pack.name)
                                Spacer()
                            }
                        }
                    }

                    Section("Core Voices") {
                        ForEach(ownedVoicePacks) { pack in
                            Button {
                                if let voiceIndex = pack.voiceIndex {
                                    ble.setActiveVoice(voiceIndex)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "waveform.circle")
                                    VStack(alignment: .leading) {
                                        Text(pack.name)
                                        if let description = pack.description {
                                            Text(description)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if ble.activeVoice == pack.voiceIndex {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                            .disabled(!isConnected)
                        }

                        Button {
                            isStorePresented = true
                        } label: {
                            Label("Get More Voices", systemImage: "cart")
                        }
                    }

                    Section("Your Sounds") {
                        if ownedPacks.isEmpty {
                            Text("Purchased packs will appear here once installed.")
                                .foregroundStyle(.secondary)
                                .font(.footnote)
                        } else {
                            ForEach(ownedPacks) { pack in
                                Button {
                                    pendingInstallPack = pack
                                    isInstallSlotPickerPresented = true
                                } label: {
                                    HStack {
                                        Image(systemName: "waveform")
                                        Text(pack.name)
                                        Spacer()
                                        Text("INSTALL").font(.caption.bold())
                                    }
                                }
                                .disabled(!isConnected || isUploading)
                            }
                        }

                        Button {
                            isStorePresented = true
                        } label: {
                            Label("Get More Sounds", systemImage: "cart")
                        }
                    }

                    Section {
                        Button {
                            isImporterPresented = true
                        } label: {
                            Label("Import Audio File…", systemImage: "square.and.arrow.down")
                        }
                        .disabled(!isConnected || isUploading)
                    } footer: {
                        Text("Clips are converted to mono 16kHz PCM and sent to the device over Bluetooth. Keep clips under \(Int(AudioConverter.maxClipSeconds))s.")
                    }

                    if case .uploading(let progress) = ble.transferState {
                        Section("Uploading") {
                            ProgressView(value: progress)
                            Button("Cancel", role: .destructive) {
                                ble.cancelUpload()
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Sounds")
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [.audio],
                onCompletion: handleImport
            )
            .confirmationDialog(
                "Assign to which slot?",
                isPresented: $isSlotPickerPresented,
                titleVisibility: .visible
            ) {
                ForEach(PowerCoreBLE.SoundSlot.allCases) { slot in
                    Button(slot.displayName) {
                        startUpload(to: slot)
                    }
                }
                Button("Cancel", role: .cancel) { pendingImportURL = nil }
            }
            .confirmationDialog(
                "Assign to which slot?",
                isPresented: $isInstallSlotPickerPresented,
                titleVisibility: .visible
            ) {
                ForEach(PowerCoreBLE.SoundSlot.allCases) { slot in
                    Button(slot.displayName) {
                        if let pack = pendingInstallPack {
                            installPack(pack, to: slot)
                        }
                    }
                }
                Button("Cancel", role: .cancel) { pendingInstallPack = nil }
            }
            .sheet(isPresented: $isStorePresented) {
                StoreView()
            }
            .alert(
                "Couldn't Import Sound",
                isPresented: .constant(conversionError != nil),
                actions: {
                    Button("OK") { conversionError = nil }
                },
                message: {
                    Text(conversionError ?? "")
                }
            )
        }
    }

    private var isConnected: Bool {
        if case .connected = ble.connectionState { return true }
        return false
    }

    /// A second import started while one is already uploading would clobber
    /// BLEManager's pendingUpload and interleave two transfers — block it here too.
    private var isUploading: Bool {
        if case .uploading = ble.transferState { return true }
        return false
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            pendingImportURL = url
            isSlotPickerPresented = true
        case .failure(let error):
            conversionError = error.localizedDescription
        }
    }

    private func startUpload(to slot: PowerCoreBLE.SoundSlot) {
        guard let url = pendingImportURL else { return }
        pendingImportURL = nil

        Task {
            let didAccessScope = url.startAccessingSecurityScopedResource()
            defer { if didAccessScope { url.stopAccessingSecurityScopedResource() } }

            do {
                let pcmData = try await AudioConverter.convertToDeviceFormat(sourceURL: url)
                ble.uploadAudio(pcmData, to: slot)
            } catch {
                conversionError = error.localizedDescription
            }
        }
    }

    /// Store-bought sounds run through the exact same convert/upload
    /// pipeline as a user-imported clip (startUpload above) -- the only
    /// difference is where the source file comes from: a presigned
    /// download URL from core-api's catalog instead of the file picker.
    private func installPack(_ pack: SoundPackDTO, to slot: PowerCoreBLE.SoundSlot) {
        pendingInstallPack = nil
        guard let urlString = pack.masterAssetUrl, let remoteURL = URL(string: urlString) else {
            conversionError = "This sound isn't available to download yet."
            return
        }

        Task {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("audio")
            defer { try? FileManager.default.removeItem(at: tempURL) }

            do {
                let (data, _) = try await URLSession.shared.data(from: remoteURL)
                try data.write(to: tempURL)
                let pcmData = try await AudioConverter.convertToDeviceFormat(sourceURL: tempURL)
                ble.uploadAudio(pcmData, to: slot)
            } catch {
                conversionError = error.localizedDescription
            }
        }
    }
}

#Preview {
    let client = APIClient()
    SoundLibraryView()
        .environmentObject(BLEManager(knownDeviceStore: KnownDeviceStore()))
        .environmentObject(StoreManager(apiClient: client))
}
