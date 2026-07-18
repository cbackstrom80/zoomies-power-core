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
//   4. Enable the "Sign in with Apple" capability on the app target
//      (Signing & Capabilities tab — adds a PowerCoreApp.entitlements file
//      with com.apple.developer.applesignin). Required for AccountManager.
//

import Foundation
import StoreKit

@MainActor
final class StoreManager: ObservableObject {

    @Published private(set) var products: [Product] = []
    @Published private(set) var purchasedProductIDs: Set<String> = []
    @Published private(set) var catalog: [SoundPackDTO] = []
    @Published private(set) var isLoadingProducts = false
    @Published var lastError: String?

    private let apiClient: APIClient
    private var updateListenerTask: Task<Void, Error>?

    init(apiClient: APIClient) {
        self.apiClient = apiClient
        updateListenerTask = listenForTransactionUpdates()
        Task {
            await loadCatalog()
            await refreshEntitlements()
        }
    }

    deinit {
        updateListenerTask?.cancel()
    }

    // MARK: - Loading

    /// Backend-driven catalog (BACKEND-CODE/core-api's /v1/catalog/sound-packs)
    /// replaces what used to be a hardcoded product ID array here -- adding
    /// a paid pack becomes an App Store Connect + backend change, never an
    /// app binary release. Falls back to no paid products (built-ins still
    /// work from SoundPack.swift) if the catalog call fails, e.g. signed out.
    func loadCatalog() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            catalog = try await apiClient.fetchSoundPackCatalog()
            let productIDs = catalog.compactMap(\.appleProductId)
            guard !productIDs.isEmpty else { return }
            products = try await Product.products(for: productIDs)
        } catch {
            lastError = "Failed to load sound packs: \(error.localizedDescription)"
        }
    }

    // MARK: - Purchasing

    func purchase(_ product: Product) async {
        do {
            var options: Set<Product.PurchaseOption> = []
            if let accountId = apiClient.accountId {
                options.insert(.appAccountToken(accountId))
            }

            let result = try await product.purchase(options: options)
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                purchasedProductIDs.insert(transaction.productID)
                await confirmEntitlement(for: transaction, jwsRepresentation: verification.jwsRepresentation)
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

    /// Re-verifies with core-api (which independently re-checks Apple's
    /// signature -- see BACKEND-CODE/core-api/src/lib/apple.ts) so the
    /// purchase becomes a real, server-known entitlement rather than only
    /// living in on-device StoreKit state. Best-effort: the App Store
    /// Server Notifications webhook is the durable path if this fails
    /// (e.g. offline right after purchasing).
    private func confirmEntitlement(for transaction: Transaction, jwsRepresentation: String) async {
        guard let soundPackId = catalog.first(where: { $0.appleProductId == transaction.productID })?.id else { return }
        do {
            try await apiClient.confirmEntitlement(jwsRepresentation: jwsRepresentation, soundPackId: soundPackId)
        } catch {
            lastError = "Purchase succeeded, but confirming it with the server failed: \(error.localizedDescription)"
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
