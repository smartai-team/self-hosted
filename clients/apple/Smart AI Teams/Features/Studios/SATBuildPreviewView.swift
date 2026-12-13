import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// The user project has an isolated origin and data store. Its JavaScript never receives tenant credentials.
struct SATBuildPreviewView: View {
    @Environment(AppSession.self) private var session
    let agent: String
    let root: String
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    @State private var error: String?
    @State private var reload = UUID()
    var body: some View {
        Group { content }
            .id(reload)
            .overlay {
                if let error {
                    VStack(spacing: 12) {
                        Text(error).font(.satBody)
                        Button("Retry preview") { self.error = nil; reload = UUID() }
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
                }
            }
    }
    @ViewBuilder private var content: some View {
        if !canUse() || scope != SATWorkspaceScope(session: session) { SATStudioAccessPlaceholder() }
        else if session.usePreviewData {
            SATBuildIsolatedPreview(root: root, load: { path in
                Data(SATStudioPreview.read(path: path, root: root, scope: scope).utf8)
            }, onError: { error = $0 })
        } else if canUse(), scope == SATWorkspaceScope(session: session), let api = session.makeTenantAPI()?.studio {
            SATBuildIsolatedPreview(root: root, load: { path in
                guard canUse(), scope == SATWorkspaceScope(session: session) else { throw CancellationError() }
                let bytes = try await api.previewAsset(agent: agent, path: path, root: root)
                guard !Task.isCancelled, canUse(), scope == SATWorkspaceScope(session: session) else { throw CancellationError() }
                return bytes
            }, onError: { error = $0 })
        } else { SATStudioAccessPlaceholder() }
    }
}

struct SATBuildIsolatedPreview: UIViewRepresentable {
    let root: String
    // Explicit actor isolation avoids Swift6.2 async callback argument miscompilation (#86332).
    var load: @MainActor (String) async throws -> Data
    var onError: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(root: root, load: load, onError: onError) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "sat-preview")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: "sat-preview://project/index.html")!))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.load = load }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { view.stopLoading(); coordinator.cancel() }
    final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
        let root: String
        var load: @MainActor (String) async throws -> Data
        var onError: (String) -> Void
        var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
        init(root: String, load: @escaping @MainActor (String) async throws -> Data, onError: @escaping (String) -> Void) { self.root = root; self.load = load; self.onError = onError }
        deinit { }
        func cancel() { for task in tasks.values { task.cancel() }; tasks.removeAll() }
        func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
            let key = ObjectIdentifier(urlSchemeTask)
            guard let url = urlSchemeTask.request.url, url.scheme == "sat-preview", url.host == "project" else { urlSchemeTask.didFailWithError(APIError.invalidURL); return }
            let relative = String(url.path.dropFirst())
            guard SATBuildPaths.validRelative(relative) else { urlSchemeTask.didFailWithError(APIError.invalidURL); return }
            tasks[key] = Task { @MainActor in
                defer { tasks.removeValue(forKey: key) }
                do {
                    let raw = try await load(root + "/" + relative)
                    let bytes = try ["html", "htm"].contains(url.pathExtension.lowercased()) ? SATBuildPreviewPolicy.html(raw) : raw
                    guard !Task.isCancelled, tasks[key] != nil else { return }
                    guard bytes.count <= 25 * 1024 * 1024 else { throw APIError.http(status: 413, message: "Preview asset is too large.", code: nil) }
                    let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    urlSchemeTask.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: bytes.count, textEncodingName: mime.hasPrefix("text/") ? "utf-8" : nil))
                    urlSchemeTask.didReceive(bytes); urlSchemeTask.didFinish()
                } catch {
                    guard !Task.isCancelled, tasks[key] != nil else { return }
                    if relative == "index.html" { onError(UserFacingError.message(for: error)) }
                    urlSchemeTask.didFailWithError(error)
                }
            }
        }
        func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) { tasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel() }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            decisionHandler(url?.scheme == "sat-preview" && url?.host == "project" ? .allow : .cancel)
        }
    }
}
