import AuthenticationServices
import Foundation
import GoogleSignIn
import UIKit

enum NativeAuthFlow {
    case login
    case signup

    var apiValue: String {
        switch self {
        case .login: return "login"
        case .signup: return "signup"
        }
    }
}

struct NativeAuthResult {
    let cpToken: String
    let user: SATUser
}

private struct NativeAuthExchangeResponse: Decodable {
    let ok: Bool
    let token: String
    let user: SATUser
    let error: String?
}

@MainActor
private final class AppleSignInPresenter: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?

    func requestCredential() async throws -> ASAuthorizationAppleIDCredential {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let provider = ASAuthorizationAppleIDProvider()
            let request = provider.createRequest()
            request.requestedScopes = [.fullName, .email]
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            preconditionFailure("Apple sign-in requires an active window scene.")
        }
        if #available(iOS 26.0, *) {
            return ASPresentationAnchor(windowScene: scene)
        }
        guard let window = scene.keyWindow ?? scene.windows.first else {
            preconditionFailure("Apple sign-in requires an active window.")
        }
        return window
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            continuation?.resume(throwing: APIError.http(status: 401, message: "Unexpected Apple credential type.", code: nil))
            continuation = nil
            return
        }
        continuation?.resume(returning: credential)
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

enum NativeAuthService {
    private static var mobileConfig: MobileConfigResponse?
    private static let applePresenter = AppleSignInPresenter()

    @MainActor
    static func prefetchConfig() async {
        if mobileConfig != nil { return }
        do {
            mobileConfig = try await ControlPlaneAPI().fetchMobileConfig()
            configureGoogleIfNeeded()
        } catch {
            SATLog.debug("Mobile config prefetch failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    static func signInWithApple(flow: NativeAuthFlow) async throws -> NativeAuthResult {
        await prefetchConfig()
        let appleCredential = try await applePresenter.requestCredential()
        return try await signInWithApple(credential: appleCredential, flow: flow)
    }

    @MainActor
    static func signInWithApple(credential: ASAuthorizationAppleIDCredential, flow: NativeAuthFlow) async throws -> NativeAuthResult {
        await prefetchConfig()
        guard let tokenData = credential.identityToken, let idToken = String(data: tokenData, encoding: .utf8) else {
            throw APIError.http(status: 401, message: "Apple did not return an identity token.", code: nil)
        }

        struct AppleBody: Encodable {
            let idToken: String
            let flow: String
            let givenName: String?
            let familyName: String?
        }
        let body = AppleBody(
            idToken: idToken,
            flow: flow.apiValue,
            givenName: credential.fullName?.givenName,
            familyName: credential.fullName?.familyName
        )
        return try await exchangeNativeAuth(path: "/api/platform/mobile/auth/apple", body: body)
    }

    @MainActor
    static func signInWithEmailPassword(
        email: String,
        password: String,
        name: String?,
        flow: NativeAuthFlow
    ) async throws -> NativeAuthResult {
        struct PasswordBody: Encodable {
            let email: String
            let password: String
            let name: String?
        }
        let path = flow == .signup
            ? "/api/platform/mobile/auth/password/signup"
            : "/api/platform/mobile/auth/password/login"
        let body = PasswordBody(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            password: password,
            name: {
                let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmed.isEmpty ? nil : trimmed
            }()
        )
        return try await exchangeNativeAuth(path: path, body: body)
    }

    @MainActor
    static func signInWithGoogle(flow: NativeAuthFlow, presenter: UIViewController) async throws -> NativeAuthResult {
        #if targetEnvironment(macCatalyst)
        let path = flow == .login ? "auth/mobile/google" : "auth/mobile/signup"
        let start = AppConfig.controlPlaneBaseURL.appendingPathComponent(path)
        switch await SATWebAuthentication.present(url: start) {
        case .success(let callback):
            guard let token = macGoogleCallbackToken(callback) else {
                throw APIError.http(status: 400, message: "Google sign-in did not complete. Please try again.", code: nil)
            }
            let user = try await ControlPlaneAPI(token: token).fetchUser()
            return NativeAuthResult(cpToken: token, user: user)
        case .cancelled:
            throw CancellationError()
        case .failed:
            throw APIError.http(status: 400, message: "Could not open or complete Google sign-in. Please try again.", code: nil)
        }
        #else
        await prefetchConfig()
        configureGoogleIfNeeded()
        guard GIDSignIn.sharedInstance.configuration != nil else {
            throw APIError.http(status: 503, message: "Google Sign-In is not configured yet.", code: nil)
        }

        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        if result.user.idToken == nil {
            try await result.user.refreshTokensIfNeeded()
        }
        guard let idToken = result.user.idToken?.tokenString else {
            throw APIError.http(status: 401, message: "Google did not return an ID token.", code: nil)
        }

        struct GoogleBody: Encodable {
            let idToken: String
            let flow: String
        }
        return try await exchangeNativeAuth(path: "/api/platform/mobile/auth/google", body: GoogleBody(idToken: idToken, flow: flow.apiValue))
        #endif
    }

    #if targetEnvironment(macCatalyst)
    // Consume this URL only from the authentication session that the user started.
    static func macGoogleCallbackToken(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == AppConfig.urlScheme, parts.host == "auth",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.path.isEmpty, parts.fragment == nil else { return nil }
        let tokens = (parts.queryItems ?? []).filter { $0.name == "token" }
        guard tokens.count == 1, let token = tokens.first?.value, !token.isEmpty else { return nil }
        return token
    }
    #endif

    @MainActor
    static var isAppleSignInAvailable: Bool {
        mobileConfig?.appleSignInConfigured ?? true
    }

    @MainActor
    static var isGoogleSignInAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        return mobileConfig?.googleOAuthConfigured ?? true
        #else
        return configuredGoogleClientID != nil
        #endif
    }

    // Client IDs are deployment specific. The Google SDK requires its exact
    // reversed callback scheme in the signed application before sign-in.
    @MainActor
    private static var configuredGoogleClientID: String? {
        guard let id = mobileConfig?.googleIosClientId ?? ProcessInfo.processInfo.environment["SAT_GOOGLE_IOS_CLIENT_ID"],
              !id.isEmpty else { return nil }
        let callback = id.split(separator: ".").reversed().joined(separator: ".")
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        return types?.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(callback) == true } == true ? id : nil
    }

    @MainActor
    static func configureGoogleIfNeeded() {
        guard let clientId = configuredGoogleClientID else { return }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientId)
    }

    @MainActor
    static func handleOpenURL(_ url: URL) -> Bool {
        GIDSignIn.sharedInstance.handle(url)
    }

    @MainActor
    private static func exchangeNativeAuth<B: Encodable>(path: String, body: B) async throws -> NativeAuthResult {
        let client = APIClient(baseURL: AppConfig.controlPlaneBaseURL, bearerToken: nil, bodyEncoder: .camelCase)
        let resp: NativeAuthExchangeResponse = try await client.request(
            path,
            method: "POST",
            body: body,
            retryOnUnauthorized: false
        )
        guard resp.ok, !resp.token.isEmpty else {
            throw APIError.http(status: 401, message: resp.error ?? "Sign-in failed.", code: nil)
        }
        return NativeAuthResult(cpToken: resp.token, user: resp.user)
    }
}

enum SATRootPresenter {
    @MainActor
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = scenes.first?.keyWindow?.rootViewController else { return nil }
        var current = root
        while let presented = current.presentedViewController {
            current = presented
        }
        return current
    }
}
