import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATAuthorizedWorkspaceCacheTests: XCTestCase {
    private var root: URL!
    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() {
        CacheHTTPFixture.releaseAll()
        CacheHTTPFixture.reply = nil; CacheHTTPFixture.delay = 0
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }
    private func entry() -> SATAuthorizedWorkspaceCache.Entry {
        .init(user: SATUser(email: "fixture@example.com", name: "Fixture", picture: nil),
              workspaces: [workspace()], selectedWorkspaceID: "one", tenantOrigin: "https://one.example.com")
    }
    private func workspace() -> WorkspaceRecord {
        WorkspaceRecord(id: "one", tenantId: "one", workspaceName: "One", status: "active",
                        customDomainUrl: "https://one.example.com", cloudRunUrl: nil)
    }
    func testEntrySurvivesRelaunchOnlyForSameCredentialContinuity() throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "synthetic-account-a")
        let relaunched = SATAuthorizedWorkspaceCache(root: root)
        XCTAssertEqual(relaunched.loadEntry(token: "synthetic-account-a"), entry())
        XCTAssertNil(relaunched.loadEntry(token: "synthetic-account-b"))
    }
    func testConversationReadsArePartitionedByAccountWorkspaceAndOrigin() throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: origin))
        let path = "/api/chat/sessions/chat_one"
        cache.save(Data("saved response".utf8), path: path, scope: scope)
        XCTAssertNotNil(cache.read(path, scope: scope))
        for other in [cache.scope(token: "b", workspaceID: "one", origin: origin),
                      cache.scope(token: "a", workspaceID: "two", origin: origin),
                      cache.scope(token: "a", workspaceID: "one", origin: URL(string: "https://two.example.com")!)] {
            XCTAssertNil(cache.read(path, scope: try XCTUnwrap(other)))
        }
        XCTAssertNil(cache.scope(token: "a", workspaceID: "one", origin: URL(string: "http://one.example.com")!))
    }
    func testExpiryClockRollbackAndCorruptionFailClosed() throws {
        let start = Date(timeIntervalSince1970: 100_000)
        let cache = SATAuthorizedWorkspaceCache(root: root, now: { start })
        cache.saveEntry(entry(), token: "fixture")
        XCTAssertNil(SATAuthorizedWorkspaceCache(root: root, now: { start.addingTimeInterval(-1) }).loadEntry(token: "fixture"))
        cache.saveEntry(entry(), token: "fixture")
        XCTAssertNil(SATAuthorizedWorkspaceCache(root: root, now: { start.addingTimeInterval(8 * 24 * 3600) }).loadEntry(token: "fixture"))
    }
    func testSignOutFencesLateWritesAndRemovesDiskData() throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: URL(string: "https://one.example.com")!))
        cache.saveEntry(entry(), token: "a")
        cache.invalidate(token: "a")
        cache.save(Data("late".utf8), path: "/api/chat/sessions", scope: scope)
        cache.saveEntry(entry(), token: "a")
        XCTAssertNil(cache.read("/api/chat/sessions", scope: scope))
        XCTAssertNil(SATAuthorizedWorkspaceCache(root: root).loadEntry(token: "a"))
    }
    func testOnlyExplicitReadSurfacesCanBeCached() {
        for path in ["/auth/mobile/session", "/api/health/ready", "/api/settings/connectors", "/api/chat/runs",
                     "/api/chat/sessions/a/messages", "/api/chat/sessions/a?secret=hidden", "/api/chat/sessions/%2e%2e"] {
            XCTAssertFalse(SATAuthorizedWorkspaceCache.permits(path), path)
        }
    }
    func testCachedEntryPublishesLockedReadOnlyShellWithoutNetwork() throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        let prefs = UserDefaults(suiteName: UUID().uuidString)!
        prefs.set(true, forKey: AppConfig.biometricLockDefaultsKey)
        let state = AppSession(appLockDefaults: prefs, loadTenantCredentials: { _ in
            TenantCredentials(workspaceId: "one", tenantBaseURL: "https://one.example.com", accessToken: "synthetic", refreshToken: "synthetic-refresh", ownerEmail: "fixture@example.com")
        }, workspaceCache: cache)
        state.beginSessionRestore(token: "fixture")
        XCTAssertTrue(state.restoreCachedWorkspace(token: "fixture"))
        XCTAssertEqual(state.phase, .active)
        XCTAssertTrue(state.isBiometricLocked)
        XCTAssertTrue(state.isShowingCachedWorkspace)
        XCTAssertNil(state.tenantToken)
        XCTAssertNil(state.tenantRefreshToken)
        XCTAssertNil(state.makeTalkAuthorization())
    }
    func testOriginMismatchCannotOpenCachedShell() {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        let state = AppSession(loadTenantCredentials: { _ in
            TenantCredentials(workspaceId: "one", tenantBaseURL: "https://other.example.com", accessToken: "synthetic", refreshToken: "synthetic-refresh")
        }, workspaceCache: cache)
        state.beginSessionRestore(token: "fixture")
        XCTAssertFalse(state.restoreCachedWorkspace(token: "fixture"))
        XCTAssertEqual(state.phase, .loading)
    }
    func testCacheCanBeReadWhileMutationsFailBeforeTransport() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: origin))
        cache.save(Data("{\"ok\":true}".utf8), path: "/api/chat/sessions", scope: scope)
        let api = APIClient(baseURL: origin, bearerToken: "synthetic", authorizedCache:
            SATAuthorizedCacheAccess(cache: cache, scope: scope, isCurrent: { true }, canUseNetwork: { false }))
        let read: APIEnvelope = try await api.request("/api/chat/sessions")
        XCTAssertEqual(read.ok, true)
        do {
            let _: APIEnvelope = try await api.request("/api/chat/runs", method: "POST")
            XCTFail("Cached authorization must not send work")
        } catch let error as APIError { XCTAssertEqual(error.code, "WORKSPACE_SYNCING") }
    }

    func testPreviousPrincipalAndUnboundLegacyCredentialsCannotOpenCache() {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        for owner in [nil, "previous@example.com"] {
            let state = AppSession(loadTenantCredentials: { _ in
                TenantCredentials(workspaceId: "one", tenantBaseURL: "https://one.example.com", accessToken: "synthetic", refreshToken: "synthetic-refresh", ownerEmail: owner)
            }, workspaceCache: cache)
            state.beginSessionRestore(token: "fixture")
            XCTAssertFalse(state.restoreCachedWorkspace(token: "fixture"))
            XCTAssertNil(state.tenantToken)
        }
    }

    func testKnownDenialPurgesWorkspaceAndFencesOlderSuccessfulRead() throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: URL(string: "https://one.example.com")!))
        let other = try XCTUnwrap(cache.scope(token: "a", workspaceID: "two", origin: URL(string: "https://two.example.com")!))
        let path = "/api/chat/sessions/private"
        let bytes = Data("previously authorized".utf8)
        cache.save(bytes, path: path, scope: scope)
        cache.save(bytes, path: path, scope: other)
        let old = cache.generation(for: scope)
        cache.reject(path, scope: scope)
        cache.save(bytes, path: path, scope: scope, expectedGeneration: old)
        XCTAssertNil(cache.read(path, scope: scope))
        XCTAssertNil(SATAuthorizedWorkspaceCache(root: root).read(path, scope: scope))
        XCTAssertEqual(cache.read(path, scope: other), bytes)
    }

    func testHTTPDenialCannotBeReadAfterReopening() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: origin))
        let path = "/api/chat/sessions/private"
        cache.save(Data("{\"ok\":true}".utf8), path: path, scope: scope)
        CacheHTTPFixture.reply = { _ in (403, Data("{\"error\":\"Denied\"}".utf8)) }
        let api = APIClient(baseURL: origin, bearerToken: "synthetic", urlSession: SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self]),
            authorizedCache: .init(cache: cache, scope: scope, isCurrent: { true }, canUseNetwork: { true }))
        do { let _: APIEnvelope = try await api.request(path); XCTFail("Expected denial") }
        catch let error as APIError { XCTAssertEqual(error.statusCode, 403) }
        let reopened: APIEnvelope? = api.cachedRead(path)
        XCTAssertNil(reopened)
        XCTAssertNil(SATAuthorizedWorkspaceCache(root: root).read(path, scope: scope))
    }

    func testOwnershipChangeDuringReadRemainsCancellation() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: origin))
        var current = true
        CacheHTTPFixture.delay = 0.1
        CacheHTTPFixture.reply = { _ in (200, Data("{\"ok\":true}".utf8)) }
        let api = APIClient(baseURL: origin, bearerToken: "synthetic", urlSession: SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self]),
            authorizedCache: .init(cache: cache, scope: scope, isCurrent: { current }, canUseNetwork: { true }))
        let pending = Task { let _: APIEnvelope = try await api.request("/api/chat/sessions") }
        try await Task.sleep(for: .milliseconds(20)); current = false
        do { try await pending.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(cache.read("/api/chat/sessions", scope: scope))
    }

    func testSuccessfulRefreshCannotOverrideCurrentTenantDenial() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        var validations = 0
        CacheHTTPFixture.reply = { request in
            switch request.url!.path {
            case "/auth/user": return (200, Data("{\"ok\":true,\"user\":{\"email\":\"fixture@example.com\"}}".utf8))
            case "/api/platform/mobile/workspaces": return (200, Data("{\"ok\":true,\"workspaces\":[{\"id\":\"one\",\"tenantId\":\"one\",\"status\":\"active\"}]}".utf8))
            case "/auth/mobile/session":
                validations += 1
                return (401, Data("{\"error\":\"No longer authorized\"}".utf8))
            case "/auth/mobile/refresh": return (200, Data("{\"ok\":true,\"accessToken\":\"renewed\",\"refreshToken\":\"renewed-refresh\",\"expiresIn\":3600,\"user\":{\"email\":\"fixture@example.com\"},\"tenantId\":\"one\"}".utf8))
            default: XCTFail("Unexpected request"); return (500, Data())
            }
        }
        let network = SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self])
        let state = AppSession(tenantURLSession: network, controlPlaneURLSession: network,
            persistTenantCredentials: { _ in }, loadTenantCredentials: { _ in
                TenantCredentials(workspaceId: "one", tenantBaseURL: "https://one.example.com", accessToken: "synthetic", refreshToken: "synthetic-refresh", ownerEmail: "fixture@example.com")
            }, clearTenantCredentials: { _ in }, workspaceCache: cache)
        state.beginSessionRestore(token: "fixture")
        XCTAssertTrue(state.restoreCachedWorkspace(token: "fixture"))
        await state.synchronizeControlPlaneSession(token: "fixture")
        XCTAssertEqual(validations, 2)
        XCTAssertEqual(state.phase, .pickingWorkspace)
        XCTAssertNil(state.tenantToken)
        XCTAssertNil(cache.loadEntry(token: "fixture"))
    }

    func testReadDenialPreservesCompletedMutationReceiptWithoutReplay() async throws {
        struct Receipt: Decodable { let id: String }
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: origin))
        let began = expectation(description: "mutation dispatched once")
        let lock = NSLock(); var mutationCalls = 0
        CacheHTTPFixture.hold("/api/chat/runs")
        CacheHTTPFixture.reply = { request in
            if request.httpMethod == "POST" {
                lock.withLock { mutationCalls += 1 }; began.fulfill()
                return (200, Data("{\"id\":\"saved-receipt\"}".utf8))
            }
            return (403, Data("{\"error\":\"Denied\"}".utf8))
        }
        let api = APIClient(baseURL: origin, bearerToken: "synthetic", urlSession: SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self]),
            authorizedCache: .init(cache: cache, scope: scope, isCurrent: { true }, canUseNetwork: { true }))
        let pending = Task { () throws -> Receipt in try await api.request("/api/chat/runs", method: "POST") }
        await fulfillment(of: [began], timeout: 1)
        CacheHTTPFixture.delay = 0
        do { let _: APIEnvelope = try await api.request("/api/chat/sessions/private"); XCTFail("Expected denied read") }
        catch let error as APIError { XCTAssertEqual(error.statusCode, 403) }
        CacheHTTPFixture.release("/api/chat/runs")
        let receipt = try await pending.value
        XCTAssertEqual(receipt.id, "saved-receipt")
        XCTAssertEqual(lock.withLock { mutationCalls }, 1)
        XCTAssertNil(cache.read("/api/chat/runs", scope: scope))
    }

    func testFinalUnauthorizedAfterRefreshPurgesButTransientRefreshKeepsRead() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "a", workspaceID: "one", origin: origin))
        let path = "/api/chat/sessions/private"
        let saved = Data("{\"ok\":true}".utf8)
        CacheHTTPFixture.reply = { _ in (401, Data("{\"error\":\"No access\"}".utf8)) }
        let transport = SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self])
        let policy = SATAuthorizedCacheAccess(cache: cache, scope: scope, isCurrent: { true }, canUseNetwork: { true })
        cache.save(saved, path: path, scope: scope)
        let temporary = APIClient(baseURL: origin, bearerToken: "synthetic", refreshBearer: {
            throw APIError.http(status: 503, message: "Starting", code: "RUNTIME_STARTING")
        }, urlSession: transport, authorizedCache: policy)
        do { let _: APIEnvelope = try await temporary.request(path); XCTFail("Expected transient failure") }
        catch let error as APIError { XCTAssertEqual(error.statusCode, 503) }
        XCTAssertEqual(cache.read(path, scope: scope), saved)
        let denied = APIClient(baseURL: origin, bearerToken: "synthetic", refreshBearer: { "renewed" },
                               urlSession: transport, authorizedCache: policy)
        do { let _: APIEnvelope = try await denied.request(path); XCTFail("Expected final unauthorized") }
        catch let error as APIError { XCTAssertEqual(error.statusCode, 401) }
        XCTAssertNil(cache.read(path, scope: scope))
        XCTAssertNil(SATAuthorizedWorkspaceCache(root: root).read(path, scope: scope))
    }

    func testRevokedMembershipDuringReconnectRemovesCachedShell() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        let transport = SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self])
        CacheHTTPFixture.reply = { request in
            switch request.url!.path {
            case "/auth/user": return (200, Data("{\"ok\":true,\"user\":{\"email\":\"fixture@example.com\"}}".utf8))
            case "/api/platform/mobile/workspaces": return (200, Data("{\"ok\":true,\"workspaces\":[{\"id\":\"one\",\"tenantId\":\"one\",\"status\":\"active\"}]}".utf8))
            case "/auth/mobile/session": return (503, Data("{\"error\":\"Starting\",\"code\":\"RUNTIME_STARTING\"}".utf8))
            case "/api/platform/mobile/tenant-launch-token": return (404, Data("{\"error\":\"No workspace\",\"code\":\"WORKSPACE_NOT_FOUND\"}".utf8))
            default: XCTFail("Unexpected request"); return (500, Data())
            }
        }
        let state = AppSession(tenantURLSession: transport, controlPlaneURLSession: transport,
            persistTenantCredentials: { _ in }, loadTenantCredentials: { _ in
                TenantCredentials(workspaceId: "one", tenantBaseURL: "https://one.example.com", accessToken: "synthetic", refreshToken: "synthetic-refresh", ownerEmail: "fixture@example.com")
            }, clearTenantCredentials: { _ in }, workspaceCache: cache)
        state.beginSessionRestore(token: "fixture")
        XCTAssertTrue(state.restoreCachedWorkspace(token: "fixture"))
        await state.synchronizeControlPlaneSession(token: "fixture")
        XCTAssertEqual(state.phase, .pickingWorkspace)
        XCTAssertNil(state.activeWorkspace)
        XCTAssertNil(state.tenantToken)
        XCTAssertNil(cache.loadEntry(token: "fixture"))
    }

    func testLateRestoreCannotReconnectAnOldWorkspaceAfterSelectionChanges() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        let began = expectation(description: "old validation held")
        let transport = SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self])
        var launches = 0
        CacheHTTPFixture.hold("/auth/mobile/session")
        CacheHTTPFixture.reply = { request in
            switch request.url!.path {
            case "/auth/user": return (200, Data("{\"ok\":true,\"user\":{\"email\":\"fixture@example.com\"}}".utf8))
            case "/api/platform/mobile/workspaces": return (200, Data("{\"ok\":true,\"workspaces\":[{\"id\":\"one\",\"tenantId\":\"one\",\"status\":\"active\"},{\"id\":\"two\",\"tenantId\":\"two\",\"status\":\"active\"}]}".utf8))
            case "/auth/mobile/session":
                began.fulfill()
                return (200, Data("{\"ok\":true,\"user\":{\"email\":\"fixture@example.com\"},\"tenantId\":\"one\"}".utf8))
            case "/api/platform/mobile/tenant-launch-token":
                launches += 1
                return (200, Data("{\"ok\":true,\"workspaceId\":\"two\",\"tenantId\":\"two\",\"tenantBaseUrl\":\"https://two.example.com\",\"ssoToken\":\"synthetic\",\"expiresInSeconds\":120}".utf8))
            case "/auth/mobile/exchange": return (200, Data("{\"ok\":true,\"accessToken\":\"two-access\",\"refreshToken\":\"two-refresh\",\"expiresIn\":3600,\"user\":{\"email\":\"fixture@example.com\"},\"tenantId\":\"two\"}".utf8))
            case "/api/notifications": return (200, Data("{\"ok\":true,\"notifications\":[]}".utf8))
            default: XCTFail("Unexpected request"); return (500, Data())
            }
        }
        let state = AppSession(tenantURLSession: transport, controlPlaneURLSession: transport,
            persistTenantCredentials: { _ in }, loadTenantCredentials: { id in
                id == "one" ? TenantCredentials(workspaceId: "one", tenantBaseURL: "https://one.example.com", accessToken: "synthetic", refreshToken: "synthetic-refresh", ownerEmail: "fixture@example.com") : nil
            }, clearTenantCredentials: { _ in }, workspaceCache: cache)
        state.beginSessionRestore(token: "fixture")
        XCTAssertTrue(state.restoreCachedWorkspace(token: "fixture"))
        let pending = Task { await state.synchronizeControlPlaneSession(token: "fixture") }
        await fulfillment(of: [began], timeout: 2)
        CacheHTTPFixture.delay = 0
        let newer = WorkspaceRecord(id: "two", tenantId: "two", workspaceName: "Two", status: "active", customDomainUrl: "https://two.example.com", cloudRunUrl: nil)
        try await state.connectWorkspace(newer)
        CacheHTTPFixture.release("/auth/mobile/session")
        await pending.value
        XCTAssertEqual(state.activeWorkspace?.id, "two")
        XCTAssertEqual(state.tenantBaseURL?.host, "two.example.com")
        XCTAssertEqual(launches, 1, "Old restore cannot dispatch another launch")
        XCTAssertEqual(cache.loadEntry(token: "fixture")?.selectedWorkspaceID, "two")
    }

    func testTransientSyncExposesReconnectAndRecoversWithoutDiscardingCachedReads() async throws {
        let cache = SATAuthorizedWorkspaceCache(root: root)
        cache.saveEntry(entry(), token: "fixture")
        let origin = URL(string: "https://one.example.com")!
        let scope = try XCTUnwrap(cache.scope(token: "fixture", workspaceID: "one", origin: origin))
        let saved = Data("{\"ok\":true,\"sessions\":[]}".utf8)
        cache.save(saved, path: "/api/chat/sessions", scope: scope)
        var available = false
        let began = expectation(description: "sync request pending")
        CacheHTTPFixture.hold("/auth/user")
        CacheHTTPFixture.reply = { request in
            if !available { began.fulfill(); return (503, Data("{\"error\":\"Unavailable\"}".utf8)) }
            switch request.url!.path {
            case "/auth/user": return (200, Data("{\"ok\":true,\"user\":{\"email\":\"fixture@example.com\",\"name\":\"Fixture\"}}".utf8))
            case "/api/platform/mobile/workspaces": return (200, Data("{\"ok\":true,\"workspaces\":[{\"id\":\"one\",\"tenantId\":\"one\",\"status\":\"active\"}]}".utf8))
            case "/auth/mobile/session": return (200, Data("{\"ok\":true,\"user\":{\"email\":\"fixture@example.com\"},\"tenantId\":\"one\"}".utf8))
            default: XCTFail("Unexpected reconnect request"); return (500, Data())
            }
        }
        let transport = SATURLSession.makeTesting(protocolClasses: [CacheHTTPFixture.self])
        let state = AppSession(tenantURLSession: transport, controlPlaneURLSession: transport,
            persistTenantCredentials: { _ in }, loadTenantCredentials: { _ in
                TenantCredentials(workspaceId: "one", tenantBaseURL: origin.absoluteString, accessToken: "synthetic", refreshToken: "synthetic-refresh", ownerEmail: "fixture@example.com")
            }, clearTenantCredentials: { _ in }, workspaceCache: cache)
        state.beginSessionRestore(token: "fixture"); XCTAssertTrue(state.restoreCachedWorkspace(token: "fixture"))
        let pending = Task { await state.synchronizeControlPlaneSession(token: "fixture") }
        await fulfillment(of: [began], timeout: 2)
        XCTAssertTrue(state.isWorkspaceSynchronizing)
        CacheHTTPFixture.release("/auth/user"); await pending.value
        XCTAssertTrue(state.isShowingCachedWorkspace)
        XCTAssertFalse(state.isWorkspaceSynchronizing, "Stopped recovery must expose Reconnect rather than imply ongoing work")
        XCTAssertEqual(cache.read("/api/chat/sessions", scope: scope), saved)
        available = true
        await state.refreshActiveSessionIfNeeded()
        XCTAssertEqual(state.phase, .active)
        XCTAssertFalse(state.isShowingCachedWorkspace)
        XCTAssertFalse(state.isWorkspaceSynchronizing)
        XCTAssertEqual(state.activeWorkspace?.id, "one")
        XCTAssertEqual(cache.read("/api/chat/sessions", scope: scope), saved)
    }
}

private final class CacheHTTPFixture: URLProtocol {
    nonisolated(unsafe) static var reply: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var delay: TimeInterval = 0
    private var delivery: DispatchWorkItem?
    private static let holdLock = NSLock()
    nonisolated(unsafe) private static var heldPaths: Set<String> = []
    nonisolated(unsafe) private static var heldDeliveries: [String: [DispatchWorkItem]] = [:]
    static func hold(_ path: String) { holdLock.withLock { _ = heldPaths.insert(path) } }
    static func release(_ path: String) {
        let deliveries = holdLock.withLock {
            heldPaths.remove(path)
            return heldDeliveries.removeValue(forKey: path) ?? []
        }
        for delivery in deliveries { DispatchQueue.global().async(execute: delivery) }
    }
    static func releaseAll() {
        let paths = holdLock.withLock { Array(heldPaths) }
        for path in paths { release(path) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let reply = Self.reply else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
        let (status, data) = reply(request)
        let work = DispatchWorkItem { [self] in
            guard let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        delivery = work
        let held = Self.holdLock.withLock {
            guard Self.heldPaths.contains(request.url!.path) else { return false }
            Self.heldDeliveries[request.url!.path, default: []].append(work)
            return true
        }
        if !held { DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay, execute: work) }
    }
    override func stopLoading() { delivery?.cancel() }
}
