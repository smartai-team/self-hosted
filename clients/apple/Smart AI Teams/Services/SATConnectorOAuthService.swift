import AuthenticationServices
import Foundation
import UIKit

enum SATConnectorOAuthOutcome: Equatable {
    case success(connectorId: String, instanceId: String)
    case cancelled
    case failed(message: String)
}

enum SATConnectorOAuthService {
    private static let callbackHost = "connector-oauth"

    @MainActor
    static func connect(
        connectorId: String,
        session: AppSession,
        instance: String = "default"
    ) async -> SATConnectorOAuthOutcome {
        if session.usePreviewData {
            try? await Task.sleep(for: .milliseconds(600))
            return .success(connectorId: connectorId, instanceId: instance)
        }

        guard let api = session.makeTenantAPI() else {
            return .failed(message: "Workspace not connected")
        }

        do {
            let start = try await api.startMobileConnectorOAuth(connectorId: connectorId, instance: instance)
            guard start.ok else {
                return .failed(message: start.error ?? "Could not start connector sign-in")
            }

            if start.immediate == true {
                return .success(
                    connectorId: start.connectorId ?? connectorId,
                    instanceId: start.instanceId ?? instance
                )
            }

            guard let authorizeUrlString = start.authorizeUrl,
                  let authorizeURL = URL(string: authorizeUrlString) else {
                return .failed(message: "Invalid OAuth URL from workspace")
            }

            let callback = await SATWebAuthentication.present(url: authorizeURL)
            switch callback {
            case .success(let url):
                return parseCallback(url, fallbackConnectorId: connectorId, fallbackInstance: instance)
            case .cancelled:
                return .cancelled
            case .failed(let message):
                return .failed(message: message)
            }
        } catch let api as APIError {
            if case .http(let status, let message, let code) = api {
                if status == 404 {
                    return .failed(message: "Connector sign-in is not available on this workspace yet. Update the tenant runtime, or use the web.")
                }
                if code == "web_setup_required" {
                    return .failed(message: message)
                }
            }
            return .failed(message: UserFacingError.message(for: api))
        } catch {
            return .failed(message: UserFacingError.message(for: error))
        }
    }

    static func parseDeepLink(_ url: URL) -> SATConnectorOAuthOutcome? {
        guard url.scheme == AppConfig.urlScheme, url.host == callbackHost else { return nil }
        return parseCallback(url, fallbackConnectorId: "", fallbackInstance: "default")
    }

    private static func parseCallback(
        _ url: URL,
        fallbackConnectorId: String,
        fallbackInstance: String
    ) -> SATConnectorOAuthOutcome {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let error = value("oauth_error"), !error.isEmpty {
            let detail = value("oauth_detail")
            let message = humanizeOAuthError(error, detail: detail)
            return .failed(message: message)
        }

        if let success = value("oauth_success"), !success.isEmpty {
            return .success(
                connectorId: success,
                instanceId: value("oauth_instance") ?? fallbackInstance
            )
        }

        if !fallbackConnectorId.isEmpty {
            return .failed(message: "Connector sign-in did not complete")
        }
        return .failed(message: "Connector sign-in did not complete")
    }

    private static func humanizeOAuthError(_ code: String, detail: String?) -> String {
        switch code {
        case "provider_denied":
            return detail?.isEmpty == false ? "Provider denied access: \(detail!)" : "Provider denied access"
        case "sign_in_required", "session_mismatch":
            return "Session expired. Sign in again and retry."
        case "connector_oauth_not_configured", "github_oauth_not_configured", "bitbucket_oauth_not_configured":
            return "This connector is not configured on the workspace yet."
        case "state_invalid":
            return "OAuth session expired. Try again."
        default:
            if let detail, !detail.isEmpty { return detail }
            return code.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

}

enum SATWebAuthentication {
    enum Result {
        case success(URL)
        case cancelled
        case failed(String)
    }

    @MainActor
    static func present(url: URL) async -> Result {
        await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: AppConfig.urlScheme) { callbackURL, error in
                if let error = error as NSError? {
                    if error.domain == ASWebAuthenticationSessionErrorDomain,
                       error.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(returning: .cancelled)
                        return
                    }
                    continuation.resume(returning: .failed(error.localizedDescription))
                    return
                }
                guard let callbackURL else {
                    continuation.resume(returning: .failed("Connector sign-in did not return a result"))
                    return
                }
                continuation.resume(returning: .success(callbackURL))
            }

            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = SATWebAuthPresentationContext.shared
            if !session.start() {
                continuation.resume(returning: .failed("Could not open the sign-in browser"))
            }
        }
    }
}

@MainActor
private final class SATWebAuthPresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SATWebAuthPresentationContext()

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = scene?.keyWindow ?? scene?.windows.first {
            return window
        }
        guard let scene else {
            preconditionFailure("Connector OAuth requires an active window scene.")
        }
        return ASPresentationAnchor(windowScene: scene)
    }
}

extension Notification.Name {
    static let satConnectorOAuthFinished = Notification.Name("sat.connectorOAuthFinished")
}
