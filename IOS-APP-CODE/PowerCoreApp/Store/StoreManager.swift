//
//  StoreManager.swift
//  Power Core
//
//  StoreKit 2 wrapper for purchasing sound packs. Product IDs are expected
//  to match SoundPack.id for non-built-in packs, e.g. "com.powercore.toys.sound.airhorn".
//
//  Setup checklist (do these in Xcode, not in code):
//   1. Add a StoreKit Configuration file for local testing (PowerCore.storekit).
//   2. Create matching In-App Purchase products in App Store Connect
//      (Consumable or Non-Consumable — likely Non-Consumable per sound pack).
//   3. Enable the "In-App Purchase" capability on the app target.
//

import Foundation
import StoreKit

@MainActor
final class StoreManager: ObservableObject {

    @Published private(set) var products: [Product] = []
    @Published private(set) var purchasedProductIDs: Set<String> = []
    @Published private(set) var isLoadingProducts = false
    @Published var lastError: String?

    /// Populate with real product IDs once they exist in App Store Connect
    /// / the local .storekit config. Keep in sync with the sound catalog.
    private let productIDs: [String] = [
        "com.powercore.toys.sound.airhorn",
        "com.powercore.toys.sound.laser",
        "com.powercore.toys.sound.turbo"
    ]

    private var updateListenerTask: Task<Void, Error>?

    init() {
        updateListenerTask = listenForTransactionUpdates()
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    deinit {
        updateListenerTask?.cancel()
    }

    // MARK: - Loading

    func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            products = try await Product.products(for: productIDs)
        } catch {
            lastError = "Failed to load products: \(error.localizedDescription)"
        }
    }

    // MARK: - Purchasing

    func purchase(_ product: Product) async {
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                purchasedProductIDs.insert(transaction.productID)
                await transaction.finish()
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            lastError = "Purchase failed: \(error.localizedDescription)"
        }
    }

    func restorePurchases() async {
        do {
            try await AppStore.sync()
            await refreshEntitlements()
        } catch {
            lastError = "Restore failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Entitlements

    func isPurchased(_ productID: String) -> Bool {
        purchasedProductIDs.contains(productID)
    }

    private func refreshEntitlements() async {
        var owned: Set<String> = []
        for await result in Transaction.currentEntitlements {
            if let transaction = try? checkVerified(result) {
                owned.insert(transaction.productID)
            }
        }
        purchasedProductIDs = owned
    }

    private func listenForTransactionUpdates() -> Task<Void, Error> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                guard let self, let transaction = try? self.checkVerified(result) else { continue }
                await MainActor.run {
                    // A revoked/refunded transaction must drop the entitlement, not
                    // just add to it — otherwise a refund never removes "Owned".
                    if transaction.revocationDate != nil {
                        self.purchasedProductIDs.remove(transaction.productID)
                    } else {
                        self.purchasedProductIDs.insert(transaction.productID)
                    }
                }
                await transaction.finish()
            }
        }
    }

    nonisolated private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw StoreError.failedVerification
        case .verified(let safe):
            return safe
        }
    }

    enum StoreError: Error {
        case failedVerification
    }
}
