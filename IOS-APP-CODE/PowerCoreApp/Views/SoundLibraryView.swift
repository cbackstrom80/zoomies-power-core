//
//  SoundLibraryView.swift
//  Power Core
//

import SwiftUI
import UniformTypeIdentifiers

struct SoundLibraryView: View {
    @EnvironmentObject private var ble: BLEManager
    @State private var isImporterPresented = false
    @State private var isSlotPickerPresented = false
    @State private var pendingImportURL: URL?
    @State private var conversionError: String?

    var body: some View {
        NavigationStack {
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

                Section("Your Sounds") {
                    Text("Purchased packs will appear here once installed.")
                        .foregroundStyle(.secondary)
                        .font(.footnote)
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
}

#Preview {
    SoundLibraryView()
        .environmentObject(BLEManager(knownDeviceStore: KnownDeviceStore()))
}
