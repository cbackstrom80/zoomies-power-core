//
//  StoreView.swift
//  Power Core
//

import SwiftUI
import StoreKit

struct StoreView: View {
    @EnvironmentObject private var store: StoreManager

    var body: some View {
        NavigationStack {
            List {
                if store.isLoadingProducts {
                    ProgressView("Loading sound packs…")
                } else if store.products.isEmpty {
                    ContentUnavailableIfAvailable()
                } else {
                    ForEach(store.products) { product in
                        ProductRow(product: product)
                    }
                }

                Section {
                    Button("Restore Purchases") {
                        Task { await store.restorePurchases() }
                    }
                }
            }
            .navigationTitle("Sound Store")
            .refreshable {
                await store.loadProducts()
            }
            .alert(
                "Store Error",
                isPresented: .constant(store.lastError != nil),
                actions: { Button("OK") { store.lastError = nil } },
                message: { Text(store.lastError ?? "") }
            )
        }
    }
}

private struct ProductRow: View {
    @EnvironmentObject private var store: StoreManager
    let product: Product

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(product.displayName)
                    .font(.headline)
                Text(product.description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if store.isPurchased(product.id) {
                Label("Owned", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.green)
            } else {
                Button(product.displayPrice) {
                    Task { await store.purchase(product) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// `ContentUnavailableView` is iOS 17+; this keeps the file buildable on
/// slightly older deployment targets without pulling in extra deps.
private struct ContentUnavailableIfAvailable: View {
    var body: some View {
        if #available(iOS 17.0, *) {
            ContentUnavailableView(
                "No Sound Packs Yet",
                systemImage: "cart",
                description: Text("Configure products in App Store Connect or the local .storekit file.")
            )
        } else {
            Text("No sound packs available.")
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    StoreView()
        .environmentObject(StoreManager())
}
