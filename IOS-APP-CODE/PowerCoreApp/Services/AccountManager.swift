//
//  AccountManager.swift
//  Power Core
//
//  Sign in with Apple, verified once here to establish the account (see
//  BACKEND-CODE/core-api/src/lib/auth.ts) -- core-api then issues its own
//  session token, which this class hands to APIClient for every
//  subsequent request. Only needed for Store/Sound Library; the rest of
//  the app works fully signed-out.
//

import AuthenticationServices
import Foundation
import UIKit

@MainActor
final class AccountManager: NSObject, ObservableObject {
    @Published private(set) var isSignedIn: Bool
    @Published var lastError: String?
    @Published var isSigningIn = false

    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
        self.isSignedIn = apiClient.isSignedIn
        super.init()
    }

    func signIn() {
        guard !isSigningIn else { return }
        isSigningIn = true
        lastError = nil

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.email]

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        controller.performRequests()
    }

    func signOut() {
        apiClient.signOut()
        isSignedIn = false
    }

    fileprivate func handle(identityToken: Data) {
        guard let token = String(data: identityToken, encoding: .utf8) else {
            isSigningIn = false
            lastError = "Couldn't read Apple's response."
            return
        }
        Task {
            do {
                let response = try await apiClient.signInWithApple(identityToken: token)
                guard let accountId = UUID(uuidString: response.accountId) else {
                    throw APIClientError.server(status: 0, message: "Malformed account id from server")
                }
                apiClient.completeSignIn(sessionToken: response.sessionToken, accountId: accountId)
                isSignedIn = true
            } catch {
                lastError = error.localizedDescription
            }
            isSigningIn = false
        }
    }
}

extension AccountManager: ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let identityToken = credential.identityToken else {
            isSigningIn = false
            lastError = "Apple didn't return an identity token."
            return
        }
        handle(identityToken: identityToken)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        isSigningIn = false
        // .canceled is the user backing out of the sheet -- not a real error.
        if (error as? ASAuthorizationError)?.code != .canceled {
            lastError = error.localizedDescription
        }
    }
}

extension AccountManager: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first ?? ASPresentationAnchor()
    }
}
