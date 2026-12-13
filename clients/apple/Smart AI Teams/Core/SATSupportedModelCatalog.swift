import Foundation

/// Display metadata only, never a statement of funding, access or live readiness.
struct SATSupportedModelCatalog: Codable {
    let ok: Bool
    let schema: Int
    let purpose: String
    let version: String
    let models: [String]
    let featuredModelIds: [String]
    static let maximumBytes = 32_768

    static func parse(_ data: Data) -> Self? {
        guard data.count <= maximumBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == Set(["ok", "schema", "purpose", "version", "models", "featuredModelIds"]),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.ok, value.schema == 1, value.purpose == "supported-models",
              value.version.range(of: #"^\d{4}-\d{2}-\d{2}\.\d{1,4}$"#, options: .regularExpression) != nil,
              !value.models.isEmpty, value.models.count <= 200, value.featuredModelIds.count <= 16,
              Set(value.models).count == value.models.count,
              Set(value.featuredModelIds).count == value.featuredModelIds.count,
              value.models.allSatisfy({ id in id.count <= 160 && id.range(of: #"^[a-z0-9][a-z0-9._-]*(?:/[a-z0-9][a-z0-9._-]*)+$"#, options: .regularExpression) != nil }),
              value.featuredModelIds.allSatisfy({ value.models.contains($0) }) else { return nil }
        return value
    }

    static let bundled: Self = {
        guard let url = Bundle.main.url(forResource: "chatModelCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url), let catalog = parse(data) else {
            preconditionFailure("INVALID_BUNDLED_PUBLIC_MODEL_CATALOG")
        }
        return catalog
    }()

    func isAtLeastAsRecent(as current: Self) -> Bool {
        let candidate = version.split(separator: ".")
        let baseline = current.version.split(separator: ".")
        guard candidate.count == 2, baseline.count == 2,
              let revision = Int(candidate[1]), let currentRevision = Int(baseline[1]) else { return false }
        return candidate[0] > baseline[0] || (candidate[0] == baseline[0] && revision >= currentRevision)
    }
}

private final class SATPublicCatalogRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

/// Shared public cache is intentionally separate from all tenant API clients.
/// No token/cookies, private fallback, startup polling or tenant wake.
@MainActor final class SATPublicModelCatalog {
    static let shared = SATPublicModelCatalog()
    private var catalog = SATSupportedModelCatalog.bundled
    private var fetchedAt = Date.distantPast
    private var attemptedAt = Date.distantPast
    private var refreshTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private let now: () -> Date
    private let protocolClasses: [AnyClass]?
    private let endpoint: URL
    private let key: String
    private struct Cached: Codable { let at: Date; let catalog: Data }

    init(defaults: UserDefaults = .standard, baseURL: URL = AppConfig.controlPlaneBaseURL,
         now: @escaping () -> Date = Date.init, protocolClasses: [AnyClass]? = nil) {
        self.defaults = defaults; self.now = now; self.protocolClasses = protocolClasses
        // Use only the configured control-plane origin, never a tenant URL.
        var origin = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        origin.user = nil; origin.password = nil; origin.query = nil; origin.fragment = nil
        origin.path = "/api/public/chat-model-catalog"
        self.endpoint = origin.url!
        self.key = "sat.public-supported-models.v1." + self.endpoint.absoluteString
        if let data = defaults.data(forKey: key), data.count <= SATSupportedModelCatalog.maximumBytes * 2,
           let cached = try? JSONDecoder().decode(Cached.self, from: data),
           cached.at <= now(), now().timeIntervalSince(cached.at) < 7 * 24 * 60 * 60,
           let parsed = SATSupportedModelCatalog.parse(cached.catalog), parsed.isAtLeastAsRecent(as: catalog) {
            catalog = parsed; fetchedAt = cached.at
        }
    }
    var models: [String] { catalog.models }
    /// Await an already-started refresh; never starts work or wakes a tenant.
    func waitForPendingRefresh() async { await refreshTask?.value }
    func refreshIfNeeded() {
        guard refreshTask == nil, now().timeIntervalSince(fetchedAt) >= 300,
              now().timeIntervalSince(attemptedAt) >= 60, endpoint.scheme == "https" else { return }
        attemptedAt = now()
        refreshTask = Task {
            defer { refreshTask = nil }
            let config = URLSessionConfiguration.ephemeral
            if let protocolClasses { config.protocolClasses = protocolClasses }
            config.httpCookieStorage = nil; config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil; config.timeoutIntervalForRequest = 3
            config.timeoutIntervalForResource = 3
            let session = URLSession(configuration: config, delegate: SATPublicCatalogRedirectGuard(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                var request = URLRequest(url: endpoint)
                request.httpShouldHandleCookies = false
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      response.expectedContentLength <= SATSupportedModelCatalog.maximumBytes else { return }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < SATSupportedModelCatalog.maximumBytes else { return }
                    data.append(byte)
                }
                guard !Task.isCancelled, let parsed = SATSupportedModelCatalog.parse(data),
                      parsed.isAtLeastAsRecent(as: catalog) else { return }
                catalog = parsed; fetchedAt = now()
                if let cached = try? JSONEncoder().encode(Cached(at: fetchedAt, catalog: data)) { defaults.set(cached, forKey: key) }
            } catch { /* Existing/bundled models remain available on error. */ }
        }
    }
}
