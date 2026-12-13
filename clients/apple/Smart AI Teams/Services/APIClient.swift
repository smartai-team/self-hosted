import Foundation

enum APIErrorCode: String {
    case unauthorized = "UNAUTHORIZED"
    case planLimitReached = "PLAN_LIMIT_REACHED"
    case workspaceNotReady = "WORKSPACE_NOT_READY"
    case tenantMismatch = "TENANT_MISMATCH"
    case networkUnavailable = "NETWORK_UNAVAILABLE"
    case taskNotFound = "TASK_NOT_FOUND"
}

enum APIError: LocalizedError {
    case invalidURL
    case http(status: Int, message: String, code: String?)
    case decode
    case transport(Error)

    var errorDescription: String? {
        UserFacingError.message(for: self)
    }

    var statusCode: Int? {
        if case .http(let status, _, _) = self { return status }
        return nil
    }

    var code: String? {
        if case .http(_, _, let code) = self { return code }
        return nil
    }
}

enum UserFacingError {
    static func message(for error: Error) -> String {
        if let talk = error as? SATTalkError {
            return talk.errorDescription ?? "Live Talk couldn’t start. Try again."
        }
        if let api = error as? APIError {
            switch api {
            case .invalidURL:
                return "Invalid server address."
            case .http(let status, let message, let code):
                if status == 401 { return "Your session expired. Sign in again." }
                if status == 402 || code == APIErrorCode.planLimitReached.rawValue {
                    return "Plan limit reached. Upgrade your workspace to continue."
                }
                if status == 409 || code == APIErrorCode.workspaceNotReady.rawValue {
                    return "This workspace is still provisioning. Try again shortly."
                }
                if status == 503 && code == "AGENTS_WAKING" { return "Your agents are waking up. You can keep working while they get ready." }
                if status == 503 && code == "AGENTS_STARTUP_DELAYED" { return "Your agents are taking longer to wake. Your saved work is still available." }
                if code == "RUNTIME_STARTING" { return "Connecting to your workspace. Try again in a moment." }
                if code == "RUNTIME_STARTUP_TIMEOUT" { return "Your workspace is taking longer to connect. Try again in a moment." }
                if code == "WORKSPACE_SYNCING" { return "Your saved work is available while we reconnect." }
                if status >= 500 { return "The server couldn’t complete this request. Try again." }
                return message
            case .decode:
                return "Could not read the server response."
            case .transport(let err):
                let ns = err as NSError
                if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorNotConnectedToInternet {
                    return "You're offline. Check your connection."
                }
                return err.localizedDescription
            }
        }
        return error.localizedDescription
    }
}

final class APIClient {
    let baseURL: URL
    var bearerToken: String?
    private let urlSession: URLSession
    private let bodyEncoder: JSONEncoder
    private let authorizedCache: SATAuthorizedCacheAccess?
    /// Called on 401 to obtain a fresh bearer token (tenant refresh). Return nil to fail.
    var refreshBearer: (@MainActor () async throws -> String?)?

    init(
        baseURL: URL,
        bearerToken: String?,
        refreshBearer: (@MainActor () async throws -> String?)? = nil,
        urlSession: URLSession = SATURLSession.shared,
        bodyEncoder: JSONEncoder = .camelCase,
        authorizedCache: SATAuthorizedCacheAccess? = nil
    ) {
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        self.refreshBearer = refreshBearer
        self.urlSession = urlSession
        self.bodyEncoder = bodyEncoder
        self.authorizedCache = authorizedCache
    }

    @MainActor
    func cachedRead<T: Decodable>(_ path: String) -> T? {
        guard let access = authorizedCache, access.isCurrent(),
              let data = access.cache.read(path, scope: access.scope) else { return nil }
        return try? JSONDecoder.api.decode(T.self, from: data)
    }

    @MainActor
    private func requireCurrentAuthorization(path: String, method: String) throws -> Data? {
        guard let access = authorizedCache else { return nil }
        guard access.isCurrent() else { throw CancellationError() }
        // Authentication validation/refresh does not execute customer work.
        if path == "/auth/mobile/session" || path == "/auth/mobile/refresh" { return nil }
        guard !access.canUseNetwork() else { return nil }
        if method == "GET", let data = access.cache.read(path, scope: access.scope) { return data }
        throw APIError.http(status: 503, message: "Your saved work is available while we reconnect.", code: "WORKSPACE_SYNCING")
    }

    @MainActor
    private func ensureCurrentOwner() throws {
        if let access = authorizedCache, !access.isCurrent() { throw CancellationError() }
    }

    func request<T: Decodable>(
        _ path: String,
        method: String = "GET",
        retryOnUnauthorized: Bool = true,
        diagnosticID: String? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        try await request(path, method: method, body: nil as EmptyRequestBody?, retryOnUnauthorized: retryOnUnauthorized, diagnosticID: diagnosticID, timeout: timeout)
    }

    func request<T: Decodable, B: Encodable>(
        _ path: String,
        method: String = "GET",
        body: B? = nil,
        encoder: JSONEncoder? = nil,
        retryOnUnauthorized: Bool = true,
        diagnosticID: String? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        let encodeWith = encoder ?? bodyEncoder
        if let cached = try await requireCurrentAuthorization(path: path, method: method) {
            guard let value = try? JSONDecoder.api.decode(T.self, from: cached) else { throw APIError.decode }
            return value
        }
        do {
            return try await performRequest(path, method: method, body: body, encoder: encodeWith, diagnosticID: diagnosticID, timeout: timeout)
        } catch let api as APIError {
            guard case .http(401, _, _) = api else { throw api }
            guard retryOnUnauthorized, let refreshBearer else {
                await rejectCachedRead(path, method: method)
                throw api
            }
            let newToken: String?
            do { newToken = try await refreshBearer() }
            catch {
                if let status = (error as? APIError)?.statusCode, status == 401 || status == 403 {
                    await rejectCachedRead(path, method: method)
                }
                throw error
            }
            guard let newToken else { throw api }
            bearerToken = newToken
            do { return try await performRequest(path, method: method, body: body, encoder: encodeWith, diagnosticID: diagnosticID, timeout: timeout) }
            catch {
                if (error as? APIError)?.statusCode == 401 { await rejectCachedRead(path, method: method) }
                throw error
            }
        }
    }

    @MainActor
    private func rejectCachedRead(_ path: String, method: String) {
        guard method == "GET", let access = authorizedCache, access.isCurrent() else { return }
        access.cache.reject(path, scope: access.scope)
    }

    func requestVoid<B: Encodable>(
        _ path: String,
        method: String = "POST",
        body: B? = nil,
        retryOnUnauthorized: Bool = true
    ) async throws {
        let _: APIEnvelope = try await request(path, method: method, body: body, retryOnUnauthorized: retryOnUnauthorized)
    }

    func requestData(_ path: String, retryOnUnauthorized: Bool = true) async throws -> Data {
        do {
            return try await performDataRequest(path)
        } catch let api as APIError {
            guard retryOnUnauthorized, case .http(401, _, _) = api, let refreshBearer else { throw api }
            guard let newToken = try await refreshBearer() else { throw api }
            bearerToken = newToken
            return try await performDataRequest(path)
        }
    }

    /// Download media to a protected temporary file without buffering a video in memory.
    func downloadStudioAsset(_ path: String, maximumBytes: Int = 100 * 1024 * 1024, retryOnUnauthorized: Bool = true, diagnosticID: String? = nil) async throws -> URL {
        _ = try await requireCurrentAuthorization(path: path, method: "GET")
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = AppConfig.requestTimeoutSeconds
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let bearerToken { request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization") }
        request.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
        let requestID = diagnosticID ?? UUID().uuidString
        let began = ContinuousClock.now
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        await SATAgentProfileDiagnostics.shared.record(stage: "imagine_preview.http", outcome: "start", request: requestID, scope: scope, fields: ["has_bearer": String(bearerToken != nil), "retry_allowed": String(retryOnUnauthorized)])
        do {
            let (temporary, response) = try await urlSession.download(for: request)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try await ensureCurrentOwner()
            guard let http = response as? HTTPURLResponse else { throw APIError.decode }
            await SATAgentProfileDiagnostics.shared.record(stage: "imagine_preview.http", outcome: "response", request: requestID, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["status": String(http.statusCode), "mime": SATAgentProfileDiagnostics.mediaKind(http.mimeType)])
            if http.statusCode == 401, retryOnUnauthorized, let refreshBearer, let fresh = try await refreshBearer() {
                bearerToken = fresh
                return try await downloadStudioAsset(path, maximumBytes: maximumBytes, retryOnUnauthorized: false, diagnosticID: requestID)
            }
            guard (200..<300).contains(http.statusCode) else { throw APIError.http(status: http.statusCode, message: "Could not load this media.", code: nil) }
            let size = (try temporary.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            guard size <= maximumBytes else { throw APIError.http(status: 413, message: "This media is too large to preview on mobile.", code: nil) }
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("sat-studio-" + UUID().uuidString + ".mp4")
            do {
                try FileManager.default.copyItem(at: temporary, to: destination)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
                await SATAgentProfileDiagnostics.shared.record(stage: "imagine_preview.http", outcome: "saved", request: requestID, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["bytes": String(size)])
                return destination
            } catch { try? FileManager.default.removeItem(at: destination); throw error }
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "imagine_preview.http", outcome: "failure", request: requestID, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            throw error
        }
    }

    /// Raw image uploads are a single attempt; never replay an uncertain mutation.
    func uploadStudioImage<T: Decodable>(_ path: String, data: Data) async throws -> T {
        _ = try await requireCurrentAuthorization(path: path, method: "POST")
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = AppConfig.requestTimeoutSeconds
        request.httpBody = data
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue("mobile-frame.jpg", forHTTPHeaderField: "X-Imagine-Filename")
        request.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
        if let bearerToken { request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization") }
        let (bytes, response) = try await urlSession.data(for: request)
        try await ensureCurrentOwner()
        guard let http = response as? HTTPURLResponse else { throw APIError.decode }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder.api.decode(APIEnvelope.self, from: bytes)
            throw APIError.http(status: http.statusCode, message: envelope?.error ?? "Image upload failed", code: envelope?.code)
        }
        return try JSONDecoder.api.decode(T.self, from: bytes)
    }

    private func performRequest<T: Decodable, B: Encodable>(
        _ path: String,
        method: String,
        body: B?,
        encoder: JSONEncoder,
        diagnosticID: String?,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        let cacheGeneration = await MainActor.run { authorizedCache.map { $0.cache.generation(for: $0.scope) } }
        let isPlatformMe = path.split(separator: "?").first == "/api/platform/me"
        let isAgentReadiness = path == "/api/health/ready" && method == "GET"
        let automationStage: String? = switch path {
        case "/api/factories?view=assignees": "factories.access"
        case "/api/factories": "factories.list"
        case "/api/cron": "automations.jobs"
        default: nil
        }
        let traced = isPlatformMe || isAgentReadiness || automationStage != nil
        let requestID = diagnosticID ?? (traced ? UUID().uuidString : "")
        let began = ContinuousClock.now
        let diagnosticScope = traced ? SATAgentProfileDiagnostics.scope(baseURL) : ""
        if let automationStage {
            await SATAgentProfileDiagnostics.shared.record(stage: automationStage, outcome: "start", request: requestID, scope: diagnosticScope)
        }
        if isPlatformMe {
            await SATAgentProfileDiagnostics.shared.record(stage: "platform_me.request", outcome: "start", request: requestID, scope: diagnosticScope,
                fields: ["timeoutMs": String(Int((timeout ?? AppConfig.requestTimeoutSeconds) * 1000))])
        }
        if isAgentReadiness {
            await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.request", outcome: "start", request: requestID, scope: diagnosticScope,
                fields: ["timeoutMs": String(Int((timeout ?? 3) * 1000))])
        }
        do {
            if SATNetworkMonitor.shared.isOffline {
                throw APIError.transport(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
            }
            guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidURL }
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.timeoutInterval = timeout ?? AppConfig.requestTimeoutSeconds
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
            if let bearerToken {
                req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            }
            if method == "POST", path.hasPrefix("/api/chat/sessions/"), path.hasSuffix("/runtime-archive") {
                req.setValue("1", forHTTPHeaderField: "X-SAT-Chat-Restore")
            }
            if let body {
                req.httpBody = try encoder.encode(body)
            }

            let isWorkspaceOpen = (path == "/auth/mobile/exchange" || path == "/api/platform/mobile/tenant-launch-token") && method == "POST"
            if automationStage != nil { req.setValue(requestID, forHTTPHeaderField: "X-SAT-Request-ID") }
            if isWorkspaceOpen || isAgentReadiness, let diagnosticID { req.setValue(diagnosticID, forHTTPHeaderField: "X-SAT-Request-ID") }
            let (data, response): (Data, URLResponse)
            if isWorkspaceOpen || isAgentReadiness {
                // URLRequest.timeoutInterval alone is an inactivity timeout and
                // waitsForConnectivity can exceed it. Cancel the actual request
                // at the monotonic deadline; an uncertain outcome is not retried.
                (data, response) = try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
                    group.addTask { [urlSession] in try await urlSession.data(for: req) }
                    group.addTask {
                        try await Task.sleep(for: .seconds(timeout ?? 15))
                        throw URLError(.timedOut)
                    }
                    defer { group.cancelAll() }
                    guard let result = try await group.next() else { throw CancellationError() }
                    return result
                }
            } else {
                (data, response) = try await urlSession.data(for: req)
            }
            guard let http = response as? HTTPURLResponse else { throw APIError.decode }
            try await ensureCurrentOwner()
            if let automationStage {
                await SATAgentProfileDiagnostics.shared.record(stage: automationStage, outcome: "headers", request: requestID, scope: diagnosticScope,
                    elapsed: Self.elapsed(since: began), fields: ["status": String(http.statusCode), "contentType": Self.contentType(http)])
            }
            if isPlatformMe {
                await SATAgentProfileDiagnostics.shared.record(stage: "platform_me.http", outcome: (200..<300).contains(http.statusCode) ? "success" : "failure", request: requestID, scope: diagnosticScope,
                    elapsed: Self.elapsed(since: began), fields: ["status": String(http.statusCode), "contentType": Self.contentType(http), "redirected": String(http.url?.absoluteString != url.absoluteString)])
            }
            if isAgentReadiness {
                await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.http", outcome: (200..<300).contains(http.statusCode) ? "success" : "failure", request: requestID, scope: diagnosticScope,
                    elapsed: Self.elapsed(since: began), fields: ["status": String(http.statusCode), "contentType": Self.contentType(http)])
            }
            let missingFactoryAPI = Self.isFactoryAppShell(path: path, method: method, url: url, response: http, data: data)
            if http.statusCode >= 400 || missingFactoryAPI {
                if method == "GET", missingFactoryAPI || [403, 404].contains(http.statusCode), let access = authorizedCache {
                    await MainActor.run {
                        if access.isCurrent() { access.cache.reject(path, scope: access.scope) }
                    }
                }
                if missingFactoryAPI {
                    throw APIError.http(status: 404, message: "Factories are unavailable in this workspace.", code: "FACTORY_API_UNAVAILABLE")
                }
                if path == "/auth/mobile/exchange", method == "POST",
                   let refusal = SATWorkspaceWakeError.refusal(status: http.statusCode, data: data, retryAfter: http.value(forHTTPHeaderField: "Retry-After"), requestAcceptedHeader: http.value(forHTTPHeaderField: "X-SAT-Request-Accepted")) {
                    throw refusal
                }
                let envelope = try? JSONDecoder.api.decode(APIEnvelope.self, from: data)
                let msg = envelope?.error ?? String(data: data, encoding: .utf8) ?? "Request failed"
                throw APIError.http(status: http.statusCode, message: msg, code: envelope?.code)
            }
            do {
                let value = try JSONDecoder.api.decode(T.self, from: data)
                if let access = authorizedCache {
                    try await MainActor.run {
                        guard access.isCurrent() else { throw CancellationError() }
                        if method == "GET", SATAuthorizedWorkspaceCache.permits(path),
                           cacheGeneration != access.cache.generation(for: access.scope) { throw CancellationError() }
                        if method == "GET", (200..<300).contains(http.statusCode) {
                            access.cache.save(data, path: path, scope: access.scope, expectedGeneration: cacheGeneration)
                        }
                    }
                }
                if let automationStage {
                    await SATAgentProfileDiagnostics.shared.record(stage: automationStage, outcome: "success", request: requestID, scope: diagnosticScope, elapsed: Self.elapsed(since: began))
                }
                if isPlatformMe {
                    await SATAgentProfileDiagnostics.shared.record(stage: "platform_me.decode", outcome: "success", request: requestID, scope: diagnosticScope, elapsed: Self.elapsed(since: began))
                }
                if isAgentReadiness {
                    await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.decode", outcome: "success", request: requestID, scope: diagnosticScope, elapsed: Self.elapsed(since: began))
                }
                return value
            } catch is CancellationError { throw CancellationError() }
            catch {
                // A decoding error can contain response values. Record only schema keys.
                var code = "decode"
                var key = "other"
                if case DecodingError.keyNotFound(let missing, _) = error {
                    code = "decode_missing_key"
                    if ["ok", "id", "name", "iconId", "iconColorId", "identityMd", "memoryFiles", "sessions", "path", "bytes", "modifiedAt"].contains(missing.stringValue) {
                        key = missing.stringValue
                    }
                } else if case DecodingError.typeMismatch(_, let context) = error {
                    code = "decode_type_mismatch"
                    if isAgentReadiness, let last = context.codingPath.last?.stringValue,
                       ["ok", "service", "openclawGateway", "satCli", "version", "wrapperOk"].contains(last) { key = last }
                }
                if isAgentReadiness {
                    await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.decode", outcome: "failure", request: requestID, scope: diagnosticScope,
                        elapsed: Self.elapsed(since: began), fields: ["code": code, "key": key])
                }
                SATLog.error("Response decode failed code=\(code) key=\(key)")
                if isPlatformMe {
                    await SATAgentProfileDiagnostics.shared.record(stage: "platform_me.decode", outcome: "failure", request: requestID, scope: diagnosticScope,
                        elapsed: Self.elapsed(since: began), fields: SATPlatformDecodeDiagnostics.fields(error).merging(SATPlatformDecodeDiagnostics.bodyShape(data), uniquingKeysWith: { old, _ in old }))
                }
                if path.hasPrefix("/api/agents") {
                    await SATAgentProfileDiagnostics.shared.record(stage: "profile.decode", outcome: "failure",
                        request: diagnosticID ?? UUID().uuidString, scope: SATAgentProfileDiagnostics.scope(baseURL), fields: ["code": code, "key": key])
                }
                throw APIError.decode
            }
        } catch {
            if let automationStage {
                await SATAgentProfileDiagnostics.shared.record(stage: automationStage, outcome: "failure", request: requestID, scope: diagnosticScope,
                    elapsed: Self.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            }
            if isAgentReadiness {
                await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.request", outcome: "failure", request: requestID, scope: diagnosticScope,
                    elapsed: Self.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            }
            if isPlatformMe {
                await SATAgentProfileDiagnostics.shared.record(stage: "platform_me.request", outcome: "failure", request: requestID, scope: diagnosticScope,
                    elapsed: Self.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            }
            throw error
        }
    }

    // Older tenants serve their SPA shell for unknown routes. A sign-in redirect,
    // proxy error, or malformed JSON still has an unknown authorization outcome.
    static func isFactoryAppShell(path: String, method: String, url: URL, response: HTTPURLResponse, data: Data) -> Bool {
        guard method == "GET", path == "/api/factories" || path == "/api/factories?view=assignees",
              response.statusCode == 200, response.url?.absoluteURL == url.absoluteURL,
              response.mimeType == "text/html", data.count <= 65_536,
              let html = String(data: data, encoding: .utf8) else { return false }
        return html.contains("<title>Smart AI Team</title>") && html.contains(#"<div id="root"></div>"#)
            && html.contains("/brand/sat-logo-square-sage-glow.png")
    }

    private static func contentType(_ response: HTTPURLResponse) -> String {
        let value = response.mimeType?.lowercased() ?? ""
        return ["application/json", "text/html", "text/plain"].contains(value) ? value : "other"
    }

    private static func elapsed(since start: ContinuousClock.Instant) -> Double {
        let parts = start.duration(to: .now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    private func performDataRequest(_ path: String) async throws -> Data {
        if let cached = try await requireCurrentAuthorization(path: path, method: "GET") { return cached }
        if SATNetworkMonitor.shared.isOffline {
            throw APIError.transport(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
        }
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = AppConfig.requestTimeoutSeconds
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
        if let bearerToken {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await urlSession.data(for: req)
        try await ensureCurrentOwner()
        guard let http = response as? HTTPURLResponse else { throw APIError.decode }
        if http.statusCode >= 400 {
            let envelope = try? JSONDecoder.api.decode(APIEnvelope.self, from: data)
            let msg = envelope?.error ?? String(data: data, encoding: .utf8) ?? "Request failed"
            throw APIError.http(status: http.statusCode, message: msg, code: envelope?.code)
        }
        return data
    }
}

struct APIEnvelope: Decodable {
    let ok: Bool?
    let error: String?
    let code: String?
}

private struct EmptyRequestBody: Encodable {}

enum SATURLSession {
    static let shared: URLSession = make(configuration: .default)

    static func make(configuration: URLSessionConfiguration) -> URLSession {
        let config = configuration
        config.timeoutIntervalForRequest = AppConfig.requestTimeoutSeconds
        config.timeoutIntervalForResource = AppConfig.resourceTimeoutSeconds
        config.waitsForConnectivity = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    static func makeTesting(protocolClasses: [AnyClass]) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = protocolClasses
        config.waitsForConnectivity = false
        return make(configuration: config)
    }
}

extension JSONEncoder {
    /// Responses from tenant/CP APIs use snake_case keys — use only when a route expects snake_case request bodies.
    static let api: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    /// Default for POST/PATCH bodies — tenant Zod schemas and CP mobile routes use camelCase field names.
    static let camelCase: JSONEncoder = JSONEncoder()

    /// Alias for control-plane native auth exchange bodies.
    static let nativeAuth: JSONEncoder = .camelCase
}

extension JSONDecoder {
    static let api: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
}
