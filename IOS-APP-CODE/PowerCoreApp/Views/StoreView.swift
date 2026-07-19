//
//  StoreView.swift
//  Power Core
//

import SwiftUI
import StoreKit

struct StoreView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var account: AccountManager

    var body: some View {
        NavigationStack {
            ZStack {
                PowerCoreBackground()
                List {
                    if !account.isSignedIn {
                        Section {
                            Button {
                                account.signIn()
                            } label: {
                                if account.isSigningIn {
                                    ProgressView()
                                } else {
                                    Label("Sign in with Apple", systemImage: "apple.logo")
                                }
                            }
                            .disabled(account.isSigningIn)
                        } footer: {
                            Text("Sign in to buy and restore sound packs.")
                        }
                    } else if store.isLoadingProducts {
                        ProgressView("Loading sound packs…")
                    } else if store.products.isEmpty {
                        ContentUnavailableIfAvailable()
                    } else {
                        ForEach(store.products) { product in
                            ProductRow(product: product)
                        }
                    }

                    if account.isSignedIn {
                        Section {
                            Button("Restore Purchases") {
                                Task { await store.restorePurchases() }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Sound Store")
            .refreshable {
                await store.loadCatalog()
            }
            .onChange(of: account.isSignedIn) { _, signedIn in
                if signedIn { Task { await store.loadCatalog() } }
            }
            .alert(
                "Store Error",
                isPresented: .constant(store.lastError != nil),
                actions: { Button("OK") { store.lastError = nil } },
                message: { Text(store.lastError ?? "") }
            )
            .alert(
                "Sign In Failed",
                isPresented: .constant(account.lastError != nil),
                actions: { Button("OK") { account.lastError = nil } },
                message: { Text(account.lastError ?? "") }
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
    let client = APIClient()
    StoreView()
        .environmentObject(StoreManager(apiClient: client))
        .environmentObject(AccountManager(apiClient: client))
}
