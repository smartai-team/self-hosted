import XCTest
@testable import Smart_AI_Teams

final class APIClientRetryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MockURLProtocol.capturedRequests = []
        MockURLProtocol.requestHandler = nil
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        MockURLProtocol.responseDelay = 0
        MockURLProtocol.capturedRequests = []
        super.tearDown()
    }

    @MainActor
    func testEncodesRequestBodiesWithCamelCaseKeys() async throws {
        MockURLProtocol.requestHandler = { request in
            let data = try MockURLProtocol.bodyData(in: request)
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(body["agentId"] as? String, "main")
            XCTAssertNil(body["agent_id"])
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (resp, Data(#"{"ok":true,"session":{"id":"s1","agent_id":"main","title":"Chat","mode":"agent_main"}}"#.utf8))
        }

        let session = SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self])
        let api = TenantAPI(
            baseURL: URL(string: "https://tenant.example.com")!,
            accessToken: "token",
            urlSession: session
        )
        _ = try await api.createChatSession(agentId: "main", mode: "agent_main")
        XCTAssertEqual(MockURLProtocol.capturedRequests.count, 1)
    }

    @MainActor
    func testChatVisualCapabilityPreservesTextAndContinuationContract() async throws {
        var bodies: [[String: Any]] = []
        MockURLProtocol.requestHandler = { request in
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: MockURLProtocol.bodyData(in: request)) as? [String: Any])
            bodies.append(body)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data(#"{"ok":true,"runId":"run-test"}"#.utf8))
        }
        let api = TenantAPI(baseURL: URL(string: "https://tenant.example.com")!, accessToken: "test-token", urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]))
        _ = try await api.startChatRunDetailed(sessionId: "saved-session", text: "Compare leads", supportsVisuals: true)
        _ = try await api.startChatRunDetailed(sessionId: "saved-session", text: "Continue", supportsVisuals: true, continuation: true, continuationSourceMessageId: "saved-message")
        _ = try await api.startChatRun(sessionId: "siri-session", text: "Spoken answer")
        XCTAssertEqual(bodies.count, 3)
        XCTAssertEqual(bodies[0]["responseFormat"] as? String, "sat-openui-pilot-v1")
        XCTAssertEqual(bodies[0]["text"] as? String, "Compare leads")
        XCTAssertNil(bodies[0]["model"])
        XCTAssertNil(bodies[1]["responseFormat"])
        XCTAssertEqual(bodies[1]["continuationSourceMessageId"] as? String, "saved-message")
        XCTAssertNil(bodies[2]["responseFormat"])
        XCTAssertEqual(bodies[2]["text"] as? String, "Spoken answer")
    }

    @MainActor
    func testRetriesOnceAfter401AndRefreshesBearer() async throws {
        var callCount = 0
        MockURLProtocol.requestHandler = { request in
            callCount += 1
            if callCount == 1 {
                let body = #"{"ok":false,"error":"expired"}"#
                let resp = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 401,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (resp, Data(body.utf8))
            }
            let body = #"{"ok":true,"user":{"email":"a@b.com"}}"#
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (resp, Data(body.utf8))
        }

        let session = SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self])
        let client = APIClient(
            baseURL: URL(string: "https://tenant.example.com")!,
            bearerToken: "stale",
            refreshBearer: { @MainActor in "fresh" },
            urlSession: session
        )

        struct SessionResp: Decodable { let ok: Bool; let user: SATUser }
        let resp: SessionResp = try await client.request("/auth/mobile/session")
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(client.bearerToken, "fresh")
        XCTAssertEqual(callCount, 2)
        XCTAssertEqual(requestValue(for: 2, header: "Authorization"), "Bearer fresh")
    }

    @MainActor
    func testWorkspaceExchangeHonorsRejectedStartupAndRetryAfter() async throws {
        var count = 0
        var clock: TimeInterval = 0
        var delays: [TimeInterval] = []
        var waiting: [Int] = []
        MockURLProtocol.requestHandler = { request in
            count += 1
            let status = count == 1 ? 503 : 200
            let body = count == 1 ? #"{"ok":false,"code":"RUNTIME_STARTING","retryable":true,"requestAccepted":false}"# : Self.exchangeBody
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Retry-After": "3", "Content-Type": "application/json", "X-SAT-Request-Accepted": "false"])!, Data(body.utf8))
        }
        let policy = SATWorkspaceWakePolicy(maximumDuration: 10, now: { clock }, sleep: { delay in delays.append(delay); clock += delay })
        let result = try await TenantAPI.exchangeSSO(baseURL: URL(string: "https://tenant.example.com")!, ssoToken: "synthetic-sso",
            urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]), wakePolicy: policy, onWaiting: { waiting.append($0) })
        XCTAssertTrue(result.ok)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(delays, [3])
        XCTAssertEqual(waiting, [1])
        for request in MockURLProtocol.capturedRequests {
            XCTAssertEqual(request.url?.path, "/auth/mobile/exchange")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
    }

    @MainActor
    func testWorkspaceExchangeDoesNotReplayUpstreamBodyWithoutProxyAttestation() async throws {
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: ["Retry-After": "1"])!,
             Data(#"{"code":"RUNTIME_STARTING","retryable":true,"requestAccepted":false}"#.utf8))
        }
        do {
            _ = try await TenantAPI.exchangeSSO(baseURL: URL(string: "https://tenant.example.com")!, ssoToken: "synthetic",
                urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]))
            XCTFail("Expected refusal")
        } catch { XCTAssertEqual((error as? APIError)?.statusCode, 503) }
        XCTAssertEqual(MockURLProtocol.capturedRequests.count, 1)
    }

    @MainActor
    func testWorkspaceExchangeNeverReplaysAmbiguousOrAcceptedRequests() async throws {
        let refusals = [
            (503, #"{"code":"RUNTIME_STARTING","retryable":true}"#),
            (503, #"{"code":"RUNTIME_STARTING","retryable":true,"requestAccepted":true}"#),
            (503, #"{"code":"RUNTIME_STARTING","retryable":false,"requestAccepted":false}"#),
            (503, #"{"code":"RUNTIME_STARTUP_TIMEOUT","retryable":false,"requestAccepted":false}"#),
            (500, #"{"code":"RUNTIME_STARTING","retryable":true,"requestAccepted":false}"#),
            (401, #"{"error":"expired"}"#), (503, "invalid json")
        ]
        for (status, body) in refusals {
            MockURLProtocol.capturedRequests = []
            MockURLProtocol.requestHandler = { request in
                (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "1"])!, Data(body.utf8))
            }
            do {
                _ = try await TenantAPI.exchangeSSO(baseURL: URL(string: "https://tenant.example.com")!, ssoToken: "synthetic",
                    urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]))
                XCTFail("Expected refusal")
            } catch { XCTAssertEqual((error as? APIError)?.statusCode, status) }
            XCTAssertEqual(MockURLProtocol.capturedRequests.count, 1)
        }
    }

    @MainActor
    func testWorkspaceExchangeDoesNotReplayTransportFailure() async throws {
        MockURLProtocol.requestHandler = { _ in throw URLError(.timedOut) }
        do {
            _ = try await TenantAPI.exchangeSSO(baseURL: URL(string: "https://tenant.example.com")!, ssoToken: "synthetic",
                urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]))
            XCTFail("Expected timeout")
        } catch { XCTAssertEqual((error as NSError).code, NSURLErrorTimedOut) }
        XCTAssertEqual(MockURLProtocol.capturedRequests.count, 1)
    }

    @MainActor
    func testWorkspaceWakeStopsAtMonotonicBudget() async throws {
        var clock: TimeInterval = 0
        var count = 0
        let policy = SATWorkspaceWakePolicy(maximumDuration: 5, now: { clock }, sleep: { clock += $0 })
        do {
            let _: Bool = try await policy.run { timeout, _ in
                count += 1
                XCTAssertLessThanOrEqual(timeout, 5)
                throw SATWorkspaceWakeError.notAccepted(retryAfter: 3)
            }
            XCTFail("Expected bounded timeout")
        } catch SATWorkspaceWakeError.timedOut { } catch { XCTFail("Wrong error") }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(clock, 3)
    }

    @MainActor
    func testWorkspaceWakeCancellationAndStaleAuthorityStopBeforeNextExchange() async throws {
        var authorityValid = true
        var count = 0
        let policy = SATWorkspaceWakePolicy(sleep: { _ in authorityValid = false })
        do {
            let _: Bool = try await policy.run { _, _ in
                guard authorityValid else { throw CancellationError() }
                count += 1
                throw SATWorkspaceWakeError.notAccepted(retryAfter: 1)
            }
            XCTFail("Expected cancellation")
        } catch is CancellationError { } catch { XCTFail("Wrong error") }
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testStartupParsingIsSpecificToWorkspaceExchange() async throws {
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!,
             Data(#"{"code":"RUNTIME_STARTING","retryable":true,"requestAccepted":false}"#.utf8))
        }
        let client = APIClient(baseURL: URL(string: "https://tenant.example.com")!, bearerToken: "synthetic",
            urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]))
        do {
            let _: APIEnvelope = try await client.request("/api/tasks", method: "POST")
            XCTFail("Expected refusal")
        } catch { XCTAssertEqual((error as? APIError)?.statusCode, 503) }
        XCTAssertEqual(MockURLProtocol.capturedRequests.count, 1)
    }

    @MainActor
    func testRetryAfterHTTPDateAndOversizedDelay() async throws {
        let body = Data(#"{"code":"RUNTIME_STARTING","retryable":true,"requestAccepted":false}"#.utf8)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard case .notAccepted(let delay) = SATWorkspaceWakeError.refusal(status: 503, data: body,
            retryAfter: formatter.string(from: now.addingTimeInterval(7)), requestAcceptedHeader: "false", now: now) else { return XCTFail("Expected date") }
        XCTAssertEqual(delay, 7, accuracy: 0.01)
        var calls = 0
        do {
            let _: Bool = try await SATWorkspaceWakePolicy(maximumDuration: 5).run { _, _ in
                calls += 1; throw SATWorkspaceWakeError.notAccepted(retryAfter: 300)
            }
            XCTFail("Expected bounded deadline")
        } catch SATWorkspaceWakeError.timedOut { } catch { XCTFail("Wrong error") }
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testWorkspaceNetworkDeadlineCancelsDelayedExchangeWithoutReplay() async throws {
        MockURLProtocol.responseDelay = 2
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(Self.exchangeBody.utf8))
        }
        let began = ContinuousClock.now
        do {
            _ = try await TenantAPI.exchangeSSO(baseURL: URL(string: "https://tenant.example.com")!, ssoToken: "synthetic",
                urlSession: SATURLSession.makeTesting(protocolClasses: [MockURLProtocol.self]), wakePolicy: SATWorkspaceWakePolicy(maximumDuration: 0.1))
            XCTFail("Expected absolute timeout")
        } catch { XCTAssertEqual((error as NSError).code, NSURLErrorTimedOut) }
        XCTAssertLessThan(SATAgentProfileDiagnostics.elapsed(since: began), 1.5)
        XCTAssertEqual(MockURLProtocol.capturedRequests.count, 1)
    }

    @MainActor
    func testWorkspaceRestoreFailureCannotUndoSignOutOrNewAccount() async throws {
        let session = AppSession()
        session.cpToken = "original-synthetic-account"
        session.phase = .loading
        let workspace = try JSONDecoder.api.decode(WorkspaceRecord.self, from: Data(#"{"id":"synthetic","name":"Test","status":"active"}"#.utf8))
        await session.reconnectSavedWorkspace(workspace) {
            session.beginSessionRestore(token: nil)
            throw SATWorkspaceWakeError.timedOut
        }
        XCTAssertEqual(session.phase, .signedOut)
        XCTAssertNil(session.lastError)
        session.cpToken = "original-synthetic-account"
        session.phase = .loading
        await session.reconnectSavedWorkspace(workspace) {
            session.cpToken = "new-synthetic-account"
            session.phase = .active
            throw SATWorkspaceWakeError.timedOut
        }
        XCTAssertEqual(session.phase, .active)
        XCTAssertNil(session.lastError)
    }

    @MainActor
    func testWorkspaceRestoreFailurePreservesLoginAndExplainsFailure() async throws {
        let session = AppSession()
        session.cpToken = "synthetic-account"
        session.phase = .loading
        let workspace = try JSONDecoder.api.decode(WorkspaceRecord.self, from: Data(#"{"id":"synthetic","name":"Test","status":"active"}"#.utf8))
        session.workspaces = [workspace]
        await session.reconnectSavedWorkspace(workspace) { throw SATWorkspaceWakeError.timedOut }
        XCTAssertEqual(session.phase, .pickingWorkspace)
        XCTAssertEqual(session.cpToken, "synthetic-account")
        XCTAssertTrue(session.lastError?.contains("taking longer") == true)
        XCTAssertEqual(session.workspaces.count, 1)
    }

    private static let exchangeBody = #"{"ok":true,"accessToken":"synthetic-access","refreshToken":"synthetic-refresh","expiresIn":3600,"user":{"email":"test@example.com"}}"#

    private func requestValue(for attempt: Int, header: String) -> String? {
        guard let request = MockURLProtocol.capturedRequests[safe: attempt - 1] else { return nil }
        return request.value(forHTTPHeaderField: header)
    }
}

private final class MockURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var capturedRequests: [URLRequest] = []
    static var responseDelay: TimeInterval = 0
    private var pendingResponse: DispatchWorkItem?

    /// URLSession may expose an upload as a stream instead of `httpBody`.
    static func bodyData(in request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        let chunkSize = 4096
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var body = Data()
        while true {
            let count = stream.read(&buffer, maxLength: chunkSize)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            if count == 0 { return body }
            body.append(contentsOf: buffer.prefix(count))
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.capturedRequests.append(request)
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let delivery = DispatchWorkItem { [self] in
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
        }
        pendingResponse = delivery
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.responseDelay, execute: delivery)
    }

    override func stopLoading() { pendingResponse?.cancel() }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}
