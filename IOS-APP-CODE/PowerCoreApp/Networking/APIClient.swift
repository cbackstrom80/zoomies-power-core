//
//  APIClient.swift
//  Power Core
//
//  Thin client for core-api (BACKEND-CODE/core-api). Holds the current
//  session token (issued by POST /v1/auth/apple, see AccountManager) and
//  attaches it as a bearer token to every authenticated call.
//

import Foundation

struct SoundPackDTO: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let appleProductId: String?
    let previewAssetUrl: String?
    let masterAssetUrl: String?
    let priceDisplay: String?
    let isBuiltIn: Bool
    let compatibleSlots: [String]
    let owned: Bool
    /// "sample" (existing sound-pack pipeline: download + convert + BLE
    /// chunked upload into a SoundSlot) or "voice" (real-time synthesized
    /// on-device — "installing" is just a BLE write of `voiceIndex`, no
    /// asset transfer). See PLANNING plan doc "Core Voices".
    let packType: String
    let voiceIndex: Int?
    let description: String?
}

enum APIClientError: LocalizedError {
    case notSignedIn
    case server(status: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in to continue."
        case .server(let status, let message):
            return message ?? "Server error (\(status))."
        }
    }
}

@MainActor
final class APIClient: ObservableObject {
    /// core-api's ingress host in the target environment. Debug builds
    /// point at the local Helm dev deployment via a `kubectl port-forward`
    /// -- see BACKEND-CODE/README.md. Release builds (including TestFlight)
    /// point at the deployed AWS instance -- see
    /// BACKEND-CODE/infra/aws/DEPLOY.md -- since a tester's phone has no
    /// way to reach a Mac's localhost.
    private let baseURL: URL
    private(set) var sessionToken: String?

    init(baseURL: URL = APIClient.defaultBaseURL) {
        self.baseURL = baseURL
        self.sessionToken = KeychainSessionStore.load()
    }

    nonisolated private static var defaultBaseURL: URL {
        #if DEBUG
        return URL(string: "http://localhost:8080")!
        #else
        // TODO: replace once the AWS deploy in BACKEND-CODE/infra/aws/ is live.
        return URL(string: "https://your-domain.example.com")!
        #endif
    }

    var isSignedIn: Bool { sessionToken != nil }

    /// Not secret (just a UUID, not a credential) -- UserDefaults is fine,
    /// matching the rest of the app's persistence convention. Used as
    /// StoreKit's `appAccountToken` so Apple's own records tie a purchase
    /// back to this account; the actual entitlement grant always goes
    /// through the confirm/webhook JWS-verified paths, never this value.
    private static let accountIdKey = "com.powercore.toys.accountId"

    private(set) var accountId: UUID? {
        get { UserDefaults.standard.string(forKey: Self.accountIdKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.accountIdKey) }
    }

    func completeSignIn(sessionToken: String, accountId: UUID) {
        self.sessionToken = sessionToken
        self.accountId = accountId
        KeychainSessionStore.save(sessionToken)
    }

    func signOut() {
        sessionToken = nil
        accountId = nil
        KeychainSessionStore.clear()
    }

    // MARK: - Accounts

    struct SignInResponse: Decodable {
        let sessionToken: String
        let accountId: String
    }

    func signInWithApple(identityToken: String) async throws -> SignInResponse {
        try await post("/v1/auth/apple", body: ["identityToken": identityToken], authenticated: false)
    }

    // MARK: - Catalog

    struct CatalogResponse: Decodable {
        let soundPacks: [SoundPackDTO]
    }

    func fetchSoundPackCatalog() async throws -> [SoundPackDTO] {
        let response: CatalogResponse = try await get("/v1/catalog/sound-packs")
        return response.soundPacks
    }

    // MARK: - Entitlements

    func confirmEntitlement(jwsRepresentation: String, soundPackId: String) async throws {
        let _: EmptyResponse = try await post(
            "/v1/entitlements/confirm",
            body: ["jwsRepresentation": jwsRepresentation, "soundPackId": soundPackId]
        )
    }

    private struct EmptyResponse: Decodable {}

    // MARK: - Transport

    private func get<Response: Decodable>(_ path: String) async throws -> Response {
        try await send(path: path, method: "GET", body: nil, authenticated: true)
    }

    private func post<Response: Decodable>(
        _ path: String,
        body: [String: String],
        authenticated: Bool = true
    ) async throws -> Response {
        let bodyData = try JSONEncoder().encode(body)
        return try await send(path: path, method: "POST", body: bodyData, authenticated: authenticated)
    }

    private func send<Response: Decodable>(
        path: String,
        method: String,
        body: Data?,
        authenticated: Bool
    ) async throws -> Response {
        if authenticated && sessionToken == nil {
            throw APIClientError.notSignedIn
        }

        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let sessionToken {
            request.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIClientError.server(status: 0, message: "No response")
        }
        guard (200...299).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIClientError.server(status: http.statusCode, message: message)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
