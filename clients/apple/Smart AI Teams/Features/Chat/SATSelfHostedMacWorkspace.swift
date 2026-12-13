import SwiftUI
import WebKit

private struct WorkspaceConnectionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private final class DesktopOriginDelegate: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor
final class SelfHostedConnection: NSObject, WKNavigationDelegate, Identifiable {
    let origin: URL
    let web: WKWebView
    private var owner: String
    private var active = true
    private var device: Device?
    private let http: URLSession
    private struct Device: Decodable { let id: String; let token: String; let expires: Double }

    static func origin(for value: String) throws -> URL {
        guard let c = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              !value.contains("\\"), !value.contains("%"), !value.contains(where: { $0.isNewline }),
              c.port.map({ (1...65535).contains($0) }) ?? true,
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil, c.query == nil,
              c.fragment == nil, ["", "/"].contains(c.path),
              c.scheme == "https" || (c.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              let url = c.url else { throw WorkspaceConnectionError("Enter your HTTPS workspace address. A local server can use HTTP on localhost.") }
        guard url.host?.lowercased() == host.lowercased(), url.scheme == c.scheme, url.port == c.port else {
            throw WorkspaceConnectionError("The server address is invalid.")
        }
        return url
    }

    init(address: String, password: String, configuration: URLSessionConfiguration = .ephemeral) throws {
        origin = try Self.origin(for: address)
        guard !password.isEmpty else { throw WorkspaceConnectionError("Enter the owner token from your server.") }
        owner = password
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        let net = configuration
        net.urlCache = nil
        net.requestCachePolicy = .reloadIgnoringLocalCacheData
        net.httpShouldSetCookies = false
        net.urlCredentialStorage = nil
        net.httpCookieStorage = nil
        http = URLSession(configuration: net, delegate: DesktopOriginDelegate(), delegateQueue: nil)
        super.init()
        web.navigationDelegate = self
    }

    private var basic: String { "Basic " + Data(("owner:" + owner).utf8).base64EncodedString() }

    private func request(_ path: String, method: String, auth: String, body: [String: Any]? = nil) async throws -> Data {
        guard active else { throw CancellationError() }
        var req = URLRequest(url: origin.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 120
        req.setValue(auth, forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await http.data(for: req)
        guard active else { throw CancellationError() }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw WorkspaceConnectionError("The workspace declined the request. Check your sign-in and workspace AI configuration.")
        }
        return data
    }

    func connect() async throws {
        let data = try await request("api/workspace", method: "GET", auth: basic)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              result["runs"] is [Any] else { throw WorkspaceConnectionError("This server did not return a Smart AI Teams workspace.") }
        web.load(URLRequest(url: origin))
    }

    func disconnect() {
        active = false
        owner = ""
        device = nil
        http.invalidateAndCancel()
        web.stopLoading()
        web.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                     modifiedSince: .distantPast, completionHandler: {})
        web.navigationDelegate = nil
    }

    private func matches(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == origin.scheme && url.host?.lowercased() == origin.host?.lowercased()
            && (url.port ?? defaultPort) == (origin.port ?? defaultPort) && url.user == nil && url.password == nil
    }
    private var defaultPort: Int { origin.scheme == "https" ? 443 : 80 }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(active && matches(action.request.url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust { completionHandler(.performDefaultHandling, nil); return }
        guard active, !space.isProxy(), space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
              space.protocol == origin.scheme, space.host.lowercased() == origin.host?.lowercased(),
              space.port == (origin.port ?? defaultPort), challenge.previousFailureCount == 0 else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        completionHandler(.useCredential, URLCredential(user: "owner", password: owner, persistence: .none))
    }

    #if targetEnvironment(macCatalyst)
    func currentDraft() async -> String {
        guard active, matches(web.url) else { return "" }
        return (try? await web.evaluateJavaScript("document.querySelector('#prompt')?.value || ''")) as? String ?? ""
    }

    func saveResult(_ summary: String, id: UUID) async throws {
        _ = try await request("api/computer/result", method: "POST", auth: basic,
                              body: ["id": id.uuidString.lowercased(), "result": summary])
    }

    func proposal(image: Data, task: String, app: String) async throws -> MacComputerPlan {
        try await plan(body: ["surface": "desktop", "task": task, "app": app, "elements": [], "reviewedWindowJpeg": image.base64EncodedString()])
    }

    func taskProposal(task: String, app: String, elements: [MacTaskElement], completed: [String]) async throws -> MacComputerPlan {
        guard task.count <= 1500 else { throw WorkspaceConnectionError("Use a task of up to 1,500 characters.") }
        let items = try JSONSerialization.jsonObject(with: JSONEncoder().encode(elements))
        return try await plan(body: ["surface": "desktop", "task": task, "app": app, "elements": items, "completed": completed])
    }

    private func plan(body: [String: Any]) async throws -> MacComputerPlan {
        if (device?.expires ?? 0) <= Date().addingTimeInterval(10).timeIntervalSince1970 * 1000 {
            let data = try await request("api/computer/pair", method: "POST", auth: basic, body: ["surface":"desktop"])
            device = try JSONDecoder().decode(Device.self, from: data)
        }
        guard let device else { throw WorkspaceConnectionError("The workspace could not authorize this Mac.") }
        let auth = "Bearer " + device.token
        struct Reply: Decodable { let id: String; let action: MacComputerAction }
        let data = try await request("api/computer/next", method: "POST", auth: auth, body: body)
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return MacComputerPlan(action: reply.action) { [weak self] in
            guard let self, active else { throw CancellationError() }
            _ = try await request("api/computer/apply", method: "POST", auth: auth, body: ["id":reply.id])
        }
    }
    #endif
}

private struct SelfHostedWeb: UIViewRepresentable {
    let connection: SelfHostedConnection
    func makeUIView(context: Context) -> WKWebView { connection.web }
    func updateUIView(_ web: WKWebView, context: Context) {}
}

struct SATSelfHostedWorkspace: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sat.selfhost.address") private var savedAddress = ""
    @State private var address = ""
    @State private var remember = false
    private let keychainService = "com.smartaiteam.selfhost.mac.owner"
    @State private var password = ""
    @State private var connection: SelfHostedConnection?
    @State private var connecting = false
    @State private var status = ""
    @State private var showDesktop = false
    @State private var draft = ""
    @State private var generation = UUID()
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                if let connection {
                    SelfHostedWeb(connection: connection)
    #if targetEnvironment(macCatalyst)
                    Button("Use this Mac", systemImage: "desktopcomputer") {
                        Task {
                            draft = await connection.currentDraft()
                            if self.connection === connection { showDesktop = true }
                        }
                    }.padding(.horizontal)
    #endif
                } else {
                    Form {
                        TextField("https://teams.example.com", text: $address)
                            .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().disabled(connecting)
                        Text("Use your server’s HTTPS address and SAT_OWNER_TOKEN. Only enter a token issued by that server. On an iPhone, localhost means the phone itself.")
                            .font(.footnote).foregroundStyle(.secondary)
                        SecureField("Workspace owner token", text: $password).disabled(connecting)
                        Toggle("Remember this workspace on this device", isOn: $remember)
                        Button(connecting ? "Connecting…" : "Open workspace") { Task { await connect() } }
                            .disabled(connecting || password.isEmpty || address.isEmpty)
                    }
                }
                if !status.isEmpty { Text(status).font(.callout).padding() }
            }
            .navigationTitle(connection?.origin.host ?? "Self-hosted workspace")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if connection != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Disconnect") {
                            if let saved = connection?.origin { KeychainStore.delete(key: saved.absoluteString, service: keychainService) }
                            generation = UUID()
                            connection?.disconnect()
                            connection = nil
                            address = ""
                            savedAddress = ""
                            password = ""
                            status = ""
                        }
                    }
                }
            }
        }
    #if targetEnvironment(macCatalyst)
        .sheet(isPresented: $showDesktop) {
            if let connection {
                SATMacComputerView(task: draft, destination: connection.origin.host ?? "workspace",
                    shareDescription: "Share this window image with the AI provider configured on your self-hosted server.",
                    recoveryKey: "owner|" + connection.origin.absoluteString,
                    taskPlanner: connection.taskProposal, visualTaskPlanner: connection.proposal,
                    plannerDescription: "Your workspace AI receives the relevant text and can request the selected window image for a visual step.",
                    isCurrent: { self.connection === connection },
                    propose: connection.proposal) { result in
                    status = result
                    Task {
                        do {
                            try await connection.saveResult(result, id: UUID())
                            if self.connection === connection { status = result + " Saved in workspace chat history." }
                        } catch {
                            if self.connection === connection { status = result + " The workspace could not save the result." }
                        }
                    }
                }
            }
        }
    #endif
        .task {
            guard address.isEmpty, !savedAddress.isEmpty else { return }
            address = savedAddress
            if let origin = try? SelfHostedConnection.origin(for: address),
               let saved = KeychainStore.load(key: origin.absoluteString, service: keychainService) {
                remember = true
                password = saved
                await connect()
            }
        }
        .onDisappear {
            if !showDesktop { generation = UUID(); connection?.disconnect(); connection = nil; password = "" }
        }
    }

    private func connect() async {
        guard !connecting else { return }
        let current = generation
        let submittedToken = password
        connecting = true
        defer { connecting = false }
        do {
            let newConnection = try SelfHostedConnection(address: address, password: submittedToken)
            try await newConnection.connect()
            guard current == generation else { newConnection.disconnect(); return }
            let key = newConnection.origin.absoluteString
            status = ""
            if !savedAddress.isEmpty && savedAddress != key {
                KeychainStore.delete(key: savedAddress, service: keychainService)
                savedAddress = ""
            }
            if remember {
                do {
                    try KeychainStore.save(key: key, value: submittedToken, service: keychainService)
                    savedAddress = key
                } catch { status = "Connected for this session. The keychain could not save your sign-in." }
            } else {
                KeychainStore.delete(key: key, service: keychainService)
                savedAddress = ""
            }
            password = ""
            connection = newConnection
        } catch { if current == generation { status = error.localizedDescription } }
    }
}
