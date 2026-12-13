import SwiftUI
import WebKit

/// In-app browser for tenant artifact previews; injects Bearer auth on navigations to allowed hosts.
enum SATPreviewAuthorization {
    static func matches(_ url: URL, origin: URL?) -> Bool {
        guard let origin, let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              scheme == origin.scheme?.lowercased(), let host = url.host?.lowercased(),
              host == origin.host?.lowercased(), url.user == nil, url.password == nil else { return false }
        let port = scheme == "https" ? 443 : 80
        return (url.port ?? port) == (origin.port ?? port)
    }
}

struct SATAuthenticatedWebView: UIViewRepresentable {
    let url: URL
    let accessToken: String?
    let credentialOrigin: URL?

    var onLoadFinished: (() -> Void)?
    var onLoadFailed: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            accessToken: accessToken,
            credentialOrigin: credentialOrigin,
            onLoadFinished: onLoadFinished,
            onLoadFailed: onLoadFailed
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.load(url: url, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastLoadedURL != url else { return }
        context.coordinator.load(url: url, in: webView)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let accessToken: String?
        let credentialOrigin: URL?
        var onLoadFinished: (() -> Void)?
        var onLoadFailed: ((String) -> Void)?
        private(set) var lastLoadedURL: URL?

        init(
            accessToken: String?,
            credentialOrigin: URL?,
            onLoadFinished: (() -> Void)?,
            onLoadFailed: ((String) -> Void)?
        ) {
            self.accessToken = accessToken
            self.credentialOrigin = credentialOrigin
            self.onLoadFinished = onLoadFinished
            self.onLoadFailed = onLoadFailed
        }

        func load(url: URL, in webView: WKWebView) {
            lastLoadedURL = url
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if shouldAuthenticate(url: url), let accessToken, !accessToken.isEmpty {
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            }
            request.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
            webView.load(request)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            preferences: WKWebpagePreferences,
            decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow, preferences)
                return
            }
            if let header = navigationAction.request.value(forHTTPHeaderField: "Authorization"),
               let accessToken, header == "Bearer " + accessToken {
                if !shouldAuthenticate(url: url) {
                    decisionHandler(.cancel, preferences)
                    if ["GET", "HEAD"].contains(navigationAction.request.httpMethod ?? "GET") {
                        var clean = URLRequest(url: url)
                        clean.httpMethod = navigationAction.request.httpMethod
                        webView.load(clean)
                    }
                    return
                }
                decisionHandler(.allow, preferences)
                return
            }
            if shouldAuthenticate(url: url), let accessToken, !accessToken.isEmpty {
                var request = navigationAction.request
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                request.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
                webView.load(request)
                decisionHandler(.cancel, preferences)
                return
            }
            decisionHandler(.allow, preferences)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoadFinished?()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onLoadFailed?(UserFacingError.message(for: error))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            onLoadFailed?(UserFacingError.message(for: error))
        }

        private func shouldAuthenticate(url: URL) -> Bool {
            SATPreviewAuthorization.matches(url, origin: credentialOrigin)
        }
    }
}
