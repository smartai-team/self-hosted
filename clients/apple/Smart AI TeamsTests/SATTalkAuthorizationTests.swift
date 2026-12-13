import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATTalkAuthorizationTests: XCTestCase {
    override func tearDown() { AuthFixture.mode = .valid; AuthFixture.paths = []; AuthFixture.bodies = []; super.tearDown() }

    func testValidAccessDoesNotRotateRefreshToken() async throws {
        AuthFixture.mode = .valid; AuthFixture.paths = []
        let app = try app()
        let authority = try XCTUnwrap(app.makeTalkAuthorization())
        let prepared = try await authority.prepare?("fixture-call")
        XCTAssertEqual(prepared, "fixture-access")
        XCTAssertEqual(AuthFixture.paths, ["/auth/mobile/session"])
        XCTAssertEqual(app.tenantRefreshToken, "fixture-refresh")
    }

    func testStartupFailureIsNotMisreportedAsExpiredAuthentication() async throws {
        AuthFixture.mode = .unavailable; AuthFixture.paths = []
        let app = try app()
        let authority = try XCTUnwrap(app.makeTalkAuthorization())
        do { _ = try await authority.prepare?("fixture-call"); XCTFail("Expected startup failure") }
        catch {
            XCTAssertEqual((error as? APIError)?.statusCode, 503)
            XCTAssertFalse(UserFacingError.message(for: error).contains("session expired"))
        }
        XCTAssertEqual(AuthFixture.paths, ["/auth/mobile/session"])
        XCTAssertEqual(app.tenantRefreshToken, "fixture-refresh")
    }

    func testSavedWorkspaceRestoreDoesNotShowAnErrorWhileRecoveryIsStillOpening() async throws {
        AuthFixture.mode = .starting; AuthFixture.paths = []
        let app = try app()
        let workspace = try XCTUnwrap(app.activeWorkspace)
        var recovered = false
        await app.openSavedWorkspace(workspace, connect: {
            XCTAssertEqual(app.phase, .loading)
            XCTAssertNil(app.bannerMessage, "An intermediate startup refusal is not the final opening outcome")
            recovered = true
            app.phase = .active
        })
        XCTAssertTrue(recovered)
        XCTAssertEqual(app.phase, .active)
        XCTAssertNil(app.bannerMessage)
        // Legacy credentials have no verified principal binding. Reconnect uses
        // fresh SSO rather than sending an old person's token for validation.
        XCTAssertEqual(AuthFixture.paths, [])
    }

    func testSavedWorkspaceFinalRecoveryFailureRemainsVisibleAndKeepsAccount() async throws {
        AuthFixture.mode = .starting; AuthFixture.paths = []
        let app = try app()
        let workspace = try XCTUnwrap(app.activeWorkspace)
        await app.openSavedWorkspace(workspace, connect: {
            XCTAssertNil(app.bannerMessage)
            throw APIError.http(status: 401, message: "Fixture unauthorized", code: "UNAUTHORIZED")
        })
        XCTAssertEqual(app.phase, .pickingWorkspace)
        XCTAssertEqual(app.lastError, "Your session expired. Sign in again.")
        XCTAssertEqual(app.cpToken, "fixture-account")
        XCTAssertNil(app.bannerMessage)
    }

    func testRejectedAccessRefreshesOnceAndPreservesActualRefreshFailure() async throws {
        AuthFixture.mode = .expired; AuthFixture.paths = []
        let app = try app()
        let authority = try XCTUnwrap(app.makeTalkAuthorization())
        let token = try await authority.prepare?("fixture-call")
        XCTAssertEqual(token, "fixture-new-access")
        XCTAssertEqual(AuthFixture.paths, ["/auth/mobile/session", "/auth/mobile/refresh"])
        XCTAssertEqual(app.tenantRefreshToken, "fixture-new-refresh")
        AuthFixture.mode = .unavailable; AuthFixture.paths = []
        do { _ = try await authority.refresh(); XCTFail("Expected real refresh error") }
        catch { XCTAssertEqual((error as? APIError)?.statusCode, 503) }
    }

    func testConcurrentRefreshConsumersShareOneRotationAndOldClientGetsCurrentCredential() async throws {
        AuthFixture.mode = .delayedRefresh; AuthFixture.paths = []
        let app = try app()
        let authority = try XCTUnwrap(app.makeTalkAuthorization())
        let first = Task { try await authority.refresh() }
        let second = Task { await app.refreshTenantAccessToken(silent: true) }
        let a = try await first.value
        let b = await second.value
        XCTAssertEqual(a, "fixture-new-access"); XCTAssertEqual(a, b)
        XCTAssertEqual(AuthFixture.paths, ["/auth/mobile/refresh"])
        XCTAssertTrue(authority.isCurrent())
    }

    func testMessageModelIsExplicitAndContinuationDoesNotChangeRouting() async throws {
        AuthFixture.mode = .model; AuthFixture.paths = []; AuthFixture.bodies = []
        let api = TenantAPI(baseURL: URL(string: "https://fixture.invalid")!, accessToken: "fixture-only",
            urlSession: SATURLSession.makeTesting(protocolClasses: [AuthFixture.self]))
        _ = try await api.startChatRunDetailed(sessionId: "fixture", text: "fixture", model: "__auto__")
        _ = try await api.startChatRunDetailed(sessionId: "fixture", text: "fixture", model: "explicit/model", continuation: true)
        _ = try await api.startChatRunDetailed(sessionId: "fixture", text: "fixture")
        let payloads = try AuthFixture.bodies.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        XCTAssertEqual(payloads.count, 3)
        XCTAssertEqual(payloads[0]["model"] as? String, "__auto__")
        XCTAssertNil(payloads[1]["model"])
        XCTAssertNil(payloads[2]["model"])
    }

    private func app() throws -> AppSession {
        let app = AppSession(tenantURLSession: SATURLSession.makeTesting(protocolClasses: [AuthFixture.self]),
            persistTenantCredentials: { _ in }, loadTenantCredentials: { id in
                TenantCredentials(workspaceId: id, tenantBaseURL: "https://fixture.invalid",
                                  accessToken: "fixture-access", refreshToken: "fixture-refresh")
            }, clearTenantCredentials: { _ in })
        app.cpToken = "fixture-account"
        app.activeWorkspace = try JSONDecoder.api.decode(WorkspaceRecord.self, from: Data(#"{"id":"fixture","name":"Fixture","status":"active"}"#.utf8))
        app.tenantBaseURL = URL(string: "https://fixture.invalid")!
        app.tenantToken = "fixture-access"; app.tenantRefreshToken = "fixture-refresh"
        return app
    }
}

private final class AuthFixture: URLProtocol {
    enum Mode { case valid, unavailable, starting, expired, delayedRefresh, model }
    nonisolated(unsafe) static var mode = Mode.valid
    nonisolated(unsafe) static var paths: [String] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    private var work: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        Self.paths.append(path)
        if let data = request.httpBody { Self.bodies.append(data) }
        else if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), bytes = [UInt8](repeating: 0, count: 1024)
            while true { let n = stream.read(&bytes, maxLength: bytes.count); if n <= 0 { break }; data.append(contentsOf: bytes.prefix(n)) }
            Self.bodies.append(data)
        }
        let status: Int
        let payload: String
        switch Self.mode {
        case .valid: status = 200; payload = #"{"ok":true}"#
        case .unavailable: status = 503; payload = #"{"error":"Fixture unavailable","code":"RUNTIME_STARTUP_TIMEOUT"}"#
        case .starting: status = 503; payload = #"{"error":"Fixture starting","code":"RUNTIME_STARTING","requestAccepted":false,"retryable":true}"#
        case .expired where path.hasSuffix("/session"): status = 401; payload = #"{"error":"Fixture unauthorized"}"#
        case .expired, .delayedRefresh:
            status = 200; payload = #"{"ok":true,"accessToken":"fixture-new-access","refreshToken":"fixture-new-refresh","expiresIn":3600,"user":{"email":"fixture@example.invalid"}}"#
        case .model: status = 200; payload = #"{"ok":true,"runId":"fixture-run","immediateMessages":[]}"#
        }
        let work = DispatchWorkItem { [self] in
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(payload.utf8)); client?.urlProtocolDidFinishLoading(self)
        }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (Self.mode == .delayedRefresh ? 0.1 : 0), execute: work)
    }
    override func stopLoading() { work?.cancel() }
}
