import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATCronMutationTests: XCTestCase {
    override func tearDown() {
        AutomationFlowProtocol.handler = nil; AutomationFlowProtocol.hold = nil
        super.tearDown()
    }
    private func api(refresh: (@MainActor () async throws -> String?)? = nil) -> TenantAPI {
        TenantAPI(baseURL: URL(string: "https://automation.test")!, accessToken: "fixture", refreshBearer: refresh,
            urlSession: SATURLSession.makeTesting(protocolClasses: [AutomationFlowProtocol.self]))
    }
    func testCreateDefaultsToNoDeliveryAndRetainsSelectedTimezoneModelAndEnabled() async throws {
        var calls = 0
        AutomationFlowProtocol.handler = { request in
            calls += 1; XCTAssertEqual(request.httpMethod, "POST")
            let body = try AutomationFlowProtocol.jsonBody(request)
            XCTAssertEqual(body["enabled"] as? Bool, false)
            let schedule = try XCTUnwrap(body["schedule"] as? [String: Any])
            XCTAssertEqual(schedule["expr"] as? String, "0 */12 * * *"); XCTAssertEqual(schedule["tz"] as? String, "Asia/Kolkata")
            let payload = try XCTUnwrap(body["payload"] as? [String: Any])
            XCTAssertEqual(payload["deliver"] as? Bool, false); XCTAssertEqual(payload["model"] as? String, "__agent_default__")
            XCTAssertNil(payload["channel"]); XCTAssertNil(payload["to"])
            return (200, Data(#"{"ok":true,"job":{"jobId":"selected","enabled":false}}"#.utf8))
        }
        _ = try await api().createCronJob(jobId: "selected", name: "Selected", schedule: .init(expr: "0 */12 * * *", tz: "Asia/Kolkata", kind: "cron"), message: "Review", agentId: "ea", enabled: false, model: "__agent_default__")
        XCTAssertEqual(calls, 1)
    }
    func testUnexpectedCreationIdentityIsNotAccepted() async {
        AutomationFlowProtocol.handler = { _ in (200, Data(#"{"ok":true,"job":{"jobId":"unrelated"}}"#.utf8)) }
        do {
            _ = try await api().createCronJob(jobId: "selected", name: "Selected", schedule: .init(expr: nil, tz: nil, kind: "manual"), message: "Review", agentId: "ea")
            XCTFail("Must not publish an unrelated job as the created result")
        } catch { }
    }
    func testSplitDraftSubmissionKeepsExplicitTimezoneDisabledStateAndModel() async throws {
        let primary = SATCronCreationDraft(jobId: "pulse-ea", name: "Pulse: @ea", schedule: .init(expr: "*/30 9-17 * * 1-5", tz: "Europe/London", kind: "cron"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: 900, enabled: false, model: "test/model")
        let drafts = [primary, primary.weekend("0 */4 * * 0,6")]
        var posts = 0
        AutomationFlowProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST", "An explicit timezone must not be replaced by a settings read")
            let body = try AutomationFlowProtocol.jsonBody(request)
            let payload = try XCTUnwrap(body["payload"] as? [String: Any])
            let schedule = try XCTUnwrap(body["schedule"] as? [String: Any])
            let draft = drafts[posts]; posts += 1
            XCTAssertEqual(schedule["tz"] as? String, "Europe/London"); XCTAssertEqual(schedule["expr"] as? String, draft.schedule.expr)
            XCTAssertEqual(body["enabled"] as? Bool, false); XCTAssertEqual(payload["model"] as? String, "test/model"); XCTAssertEqual(payload["deliver"] as? Bool, false)
            let job = CronJobItem(jobId: draft.jobId, name: draft.name, enabled: false, schedule: draft.schedule,
                payload: .init(kind: "agentTurn", agentId: "ea", message: "Work", deliver: false, timeoutSeconds: 900, model: "test/model"))
            struct Response: Encodable { let ok = true; let job: CronJobItem }
            return (200, try JSONEncoder().encode(Response(job: job)))
        }
        _ = try await SATCronDraftSubmission().submit(drafts, api: api(), current: { true })
        XCTAssertEqual(posts, 2)
    }
    func testExistingPulseEditRetainsLegacyFieldsIncludingDisabledDelivery() async throws {
        for deliver in [false, true] {
            var calls: [String] = []
            let payload: [String: Any] = ["kind": "agentTurn", "agentId": "ea", "message": "Legacy instructions", "deliver": deliver,
                "channel": "telegram", "to": "legacy-destination", "model": "legacy/model", "thinking": "high", "timeoutSeconds": 600]
            AutomationFlowProtocol.handler = { request in
                calls.append(request.httpMethod ?? "")
                if request.httpMethod == "GET" {
                    let job: [String: Any] = ["jobId": "pulse-ea", "name": "Legacy name", "enabled": false,
                        "sessionTarget": "isolated", "wakeMode": "next-heartbeat", "schedule": ["kind": "cron", "expr": "0 9 * * *", "tz": "Europe/London"], "payload": payload]
                    return (200, try JSONSerialization.data(withJSONObject: ["ok": true, "jobs": [job]]))
                }
                XCTAssertEqual(request.httpMethod, "PUT")
                let body = try AutomationFlowProtocol.jsonBody(request)
                XCTAssertEqual(body["name"] as? String, "Legacy name"); XCTAssertEqual(body["enabled"] as? Bool, false)
                XCTAssertEqual(body["sessionTarget"] as? String, "isolated"); XCTAssertEqual(body["wakeMode"] as? String, "next-heartbeat")
                XCTAssertEqual(body["payload"] as? NSDictionary, payload as NSDictionary)
                XCTAssertEqual((body["schedule"] as? [String: String]), ["kind": "cron", "expr": "0 */3 * * *", "tz": "Europe/London"])
                XCTAssertNil(body["jobId"])
                return (200, Data(#"{"ok":true}"#.utf8))
            }
            try await api().upgradeAgentPulseToSchedule(agentId: "ea")
            XCTAssertEqual(calls, ["GET", "PUT"])
        }
    }
    func testExistingPulseEditStopsIfSystemTimezoneCannotBeRead() async {
        var methods: [String] = []
        AutomationFlowProtocol.handler = { request in
            methods.append(request.httpMethod ?? "")
            if request.url?.path == "/api/cron" { return (200, Data(#"{"ok":true,"jobs":[{"jobId":"pulse-ea","enabled":true,"schedule":{"kind":"manual"},"payload":{"kind":"agentTurn","agentId":"ea","message":"Work","deliver":false}}]}"#.utf8)) }
            return (200, Data(#"{"ok":false}"#.utf8))
        }
        do { try await api().upgradeAgentPulseToSchedule(agentId: "ea"); XCTFail("Missing timezone must not invent a device timezone") } catch { }
        XCTAssertEqual(methods, ["GET", "GET"])
    }
    func testDeletionWaitsForAcknowledgedDisableAndUsesSameEncodedJob() async throws {
        var methods: [String] = [], urls: [String] = []
        AutomationFlowProtocol.handler = { request in
            methods.append(request.httpMethod ?? ""); urls.append(request.url!.absoluteString)
            if request.httpMethod == "PATCH" {
                let body = try AutomationFlowProtocol.jsonBody(request)
                XCTAssertEqual(body.count, 1); XCTAssertEqual(body["enabled"] as? Bool, false)
            } else { XCTAssertEqual(methods, ["PATCH", "DELETE"]) }
            return (200, Data(#"{"ok":true}"#.utf8))
        }
        try await api().disableAndDeleteCronJob(jobId: "selected/job?x")
        XCTAssertEqual(methods, ["PATCH", "DELETE"]); XCTAssertEqual(urls[0], urls[1]); XCTAssertTrue(urls[0].contains("selected%2Fjob%3Fx"))
    }
    func testUnconfirmedDisableNeverSendsDelete() async {
        for response in [(200, #"{"ok":false}"#), (200, "unreadable"), (500, #"{"ok":false}"#)] {
            var calls = 0
            AutomationFlowProtocol.handler = { request in calls += 1; XCTAssertEqual(request.httpMethod, "PATCH"); return (response.0, Data(response.1.utf8)) }
            do { try await api().disableAndDeleteCronJob(jobId: "selected"); XCTFail("Disable was not acknowledged") }
            catch { XCTAssertTrue(error is SATCronDeletionError) }
            XCTAssertEqual(calls, 1)
        }
    }
    func testLostDisableResponseNeverAutomaticallyRetries() async {
        var calls = 0
        AutomationFlowProtocol.handler = { request in calls += 1; XCTAssertEqual(request.httpMethod, "PATCH"); throw URLError(.networkConnectionLost) }
        do { try await api().disableAndDeleteCronJob(jobId: "selected"); XCTFail("Unknown disable outcome") } catch { }
        XCTAssertEqual(calls, 1)
    }
    func testUnconfirmedDeleteNeedsRefreshAndDoesNotRepeatDeletion() async throws {
        for response in [(200, #"{"ok":false}"#), (200, "unreadable"), (500, #"{"ok":false}"#)] {
            var methods: [String] = []
            AutomationFlowProtocol.handler = { request in
                methods.append(request.httpMethod ?? "")
                return request.httpMethod == "PATCH" ? (200, Data(#"{"ok":true}"#.utf8)) : (response.0, Data(response.1.utf8))
            }
            let state = SATCronDeletion()
            do { _ = try await state.delete(jobID: "selected", api: api(), current: { true }); XCTFail("Delete was not acknowledged") } catch { }
            XCTAssertFalse(state.isWorking); XCTAssertTrue(state.requiresRefresh)
            let repeated = try await state.delete(jobID: "selected", api: api(), current: { true })
            XCTAssertFalse(repeated)
            XCTAssertEqual(methods, ["PATCH", "DELETE"])
            state.didRefresh(state.beginRefresh()); XCTAssertFalse(state.requiresRefresh)
        }
    }
    func testLostDeleteResponseIsNotRetried() async {
        var methods: [String] = []
        AutomationFlowProtocol.handler = { request in
            methods.append(request.httpMethod ?? "")
            if request.httpMethod == "DELETE" { throw URLError(.networkConnectionLost) }
            return (200, Data(#"{"ok":true}"#.utf8))
        }
        do { try await api().disableAndDeleteCronJob(jobId: "selected"); XCTFail("Unknown delete outcome") } catch { }
        XCTAssertEqual(methods, ["PATCH", "DELETE"])
    }
    func testNoAutomaticUnauthorizedRetryInEitherDeletionStage() async {
        for denied in ["PATCH", "DELETE"] {
            var methods: [String] = [], refreshes = 0
            AutomationFlowProtocol.handler = { request in
                methods.append(request.httpMethod ?? "")
                return request.httpMethod == denied ? (401, Data(#"{"ok":false}"#.utf8)) : (200, Data(#"{"ok":true}"#.utf8))
            }
            do { try await api(refresh: { refreshes += 1; return "fresh-fixture" }).disableAndDeleteCronJob(jobId: "selected"); XCTFail("Unauthorized") } catch { }
            XCTAssertEqual(refreshes, 0); XCTAssertEqual(methods, denied == "PATCH" ? ["PATCH"] : ["PATCH", "DELETE"])
        }
    }
    func testWorkspaceChangeAfterDisableStopsBeforeDelete() async {
        var current = true, calls = 0
        AutomationFlowProtocol.handler = { request in
            calls += 1; XCTAssertEqual(request.httpMethod, "PATCH"); current = false
            return (200, Data(#"{"ok":true}"#.utf8))
        }
        do { try await api().disableAndDeleteCronJob(jobId: "selected", current: { current }); XCTFail("Stale workspace") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(calls, 1)
    }
    func testRepeatedTapWhileDisablePendingDoesNotStartAnotherSequence() async throws {
        let arrived = expectation(description: "Disable held before acknowledgement")
        var held: AutomationFlowProtocol?, calls: [String] = []
        AutomationFlowProtocol.hold = { request in
            guard request.request.httpMethod == "PATCH" else { return false }
            held = request; calls.append("PATCH"); arrived.fulfill(); return true
        }
        AutomationFlowProtocol.handler = { request in calls.append(request.httpMethod ?? ""); return (200, Data(#"{"ok":true}"#.utf8)) }
        let state = SATCronDeletion(), service = api()
        let first = Task { try await state.delete(jobID: "selected", api: service, current: { true }) }
        await fulfillment(of: [arrived], timeout: 2)
        XCTAssertTrue(state.isWorking)
        let repeated = try await state.delete(jobID: "selected", api: service, current: { true })
        XCTAssertFalse(repeated)
        XCTAssertEqual(calls, ["PATCH"])
        try XCTUnwrap(held).reply(200, Data(#"{"ok":true}"#.utf8))
        let result = try await first.value
        XCTAssertTrue(result); XCTAssertEqual(calls, ["PATCH", "DELETE"])
        XCTAssertTrue(state.requiresRefresh); state.didRefresh(state.beginRefresh()); XCTAssertFalse(state.requiresRefresh)
    }
    func testScopeRevocationAfterDiagnosticAwaitPreventsNextWrite() async {
        for revokeAt in [2, 4] {
            var checks = 0, methods: [String] = []
            AutomationFlowProtocol.handler = { request in
                methods.append(request.httpMethod ?? "")
                return (200, Data(#"{"ok":true}"#.utf8))
            }
            do {
                try await api().disableAndDeleteCronJob(jobId: "selected", current: { checks += 1; return checks < revokeAt })
                XCTFail("Revoked scope must stop dispatch")
            } catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(checks, revokeAt)
            XCTAssertEqual(methods, revokeAt == 2 ? [] : ["PATCH"])
        }
    }
    func testPulseUpgradeStopsAfterEitherReadIfScopeChanges() async {
        for revokedPath in ["/api/cron", "/api/settings/timezone"] {
            var current = true, methods: [String] = []
            AutomationFlowProtocol.handler = { request in
                methods.append(request.httpMethod ?? "")
                if request.url?.path == revokedPath { current = false }
                if request.url?.path == "/api/cron" {
                    return (200, Data(#"{"ok":true,"jobs":[{"jobId":"pulse-ea","enabled":true,"schedule":{"kind":"manual"},"payload":{"kind":"agentTurn","agentId":"ea","message":"Work","deliver":false}}]}"#.utf8))
                }
                return (200, Data(#"{"ok":true,"timezone":"Europe/London"}"#.utf8))
            }
            do { try await api().upgradeAgentPulseToSchedule(agentId: "ea", current: { current }); XCTFail("Stale scope") }
            catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(methods, revokedPath == "/api/cron" ? ["GET"] : ["GET", "GET"])
        }
    }
    func testCancelledPulseUpgradeWithHeldReadNeverSendsPUT() async throws {
        let arrived = expectation(description: "Upgrade read held")
        var calls: [String] = []
        AutomationFlowProtocol.hold = { request in
            calls.append(request.request.httpMethod ?? ""); arrived.fulfill(); return true
        }
        let service = api()
        let task = Task { try await service.upgradeAgentPulseToSchedule(agentId: "ea") }
        await fulfillment(of: [arrived], timeout: 2)
        task.cancel()
        do { try await task.value; XCTFail("Cancelled read") } catch { }
        XCTAssertEqual(calls, ["GET"])
    }
    func testSnapshotStartedDuringDeletionCannotReleaseBarrierAfterFailedFreshRead() async throws {
        let patchArrived = expectation(description: "Patch held")
        let readArrived = expectation(description: "Mid-deletion read held")
        var patch: AutomationFlowProtocol?, oldRead: AutomationFlowProtocol?
        AutomationFlowProtocol.hold = { request in
            if request.request.httpMethod == "PATCH" { patch = request; patchArrived.fulfill(); return true }
            if request.request.httpMethod == "GET", oldRead == nil { oldRead = request; readArrived.fulfill(); return true }
            return false
        }
        AutomationFlowProtocol.handler = { _ in (500, Data(#"{"ok":false}"#.utf8)) }
        let state = SATCronDeletion(), service = api()
        let before = state.beginRefresh()
        let deletion = Task { try await state.delete(jobID: "selected", api: service, current: { true }) }
        await fulfillment(of: [patchArrived], timeout: 2)
        let during = state.beginRefresh()
        let delayed = Task {
            let jobs = try await service.fetchCronJobs()
            return jobs.ok && state.didRefresh(during)
        }
        await fulfillment(of: [readArrived], timeout: 2)
        try XCTUnwrap(patch).reply(200, Data(#"{"ok":true}"#.utf8))
        do { _ = try await deletion.value; XCTFail("Unknown DELETE outcome") } catch { }
        XCTAssertTrue(state.requiresRefresh)
        XCTAssertFalse(state.didRefresh(before))
        let fresh = state.beginRefresh()
        do {
            let response = try await service.fetchCronJobs()
            if response.ok { state.didRefresh(fresh) }
            XCTFail("Fresh refresh must fail")
        } catch { }
        try XCTUnwrap(oldRead).reply(200, Data(#"{"ok":true,"jobs":[{"jobId":"selected","enabled":true}]}"#.utf8))
        let accepted = try await delayed.value
        XCTAssertFalse(accepted)
        XCTAssertTrue(state.requiresRefresh)
        XCTAssertFalse(state.isWorking)
        AutomationFlowProtocol.hold = nil
        AutomationFlowProtocol.handler = { _ in (200, Data(#"{"ok":true,"jobs":[{"jobId":"selected","enabled":false},{"jobId":"other","enabled":true}]}"#.utf8)) }
        let settled = state.beginRefresh()
        let response = try await service.fetchCronJobs()
        XCTAssertTrue(response.ok); XCTAssertTrue(state.didRefresh(settled))
        XCTAssertFalse(state.requiresRefresh)
        XCTAssertEqual(response.jobs.first { $0.jobId == "selected" }?.enabled, false)
        XCTAssertEqual(response.jobs.first { $0.jobId == "other" }?.enabled, true)
    }
    func testPublicModelCatalogWorksWhenTenantFailsAndRetainsOptionsAcrossRefreshFailure() async throws {
        let suite = "sat-public-catalog-fixture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var clock = Date(timeIntervalSince1970: 1_794_780_000), calls = 0
        struct CatalogFixture: Encodable { let at: Date; let catalog: Data }
        let staleCatalog = Data(#"{"ok":true,"schema":1,"purpose":"supported-models","version":"2026-11-16.1","models":["test/stale"],"featuredModelIds":[]}"#.utf8)
        let cacheKey = "sat.public-supported-models.v1.https://catalog.test/api/public/chat-model-catalog"
        defaults.set(try JSONEncoder().encode(CatalogFixture(at: clock, catalog: staleCatalog)), forKey: cacheKey)
        let catalog = SATPublicModelCatalog(defaults: defaults, baseURL: URL(string: "https://catalog.test")!,
            now: { clock }, protocolClasses: [AutomationFlowProtocol.self])
        let state = SATAutomationModels(), service = api()
        AutomationFlowProtocol.handler = { request in
            calls += 1
            XCTAssertEqual(request.url?.host, "catalog.test")
            XCTAssertEqual(request.url?.path, "/api/public/chat-model-catalog")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            return (503, Data(#"{"ok":false}"#.utf8))
        }
        await state.load(api: service, catalog: catalog, current: { true })
        XCTAssertNil(state.error); XCTAssertFalse(state.loading)
        XCTAssertEqual(state.models, SATSupportedModelCatalog.bundled.models.sorted())
        await catalog.waitForPendingRefresh()
        XCTAssertEqual(calls, 1)
        clock.addTimeInterval(61)
        AutomationFlowProtocol.handler = { request in
            calls += 1
            XCTAssertEqual(request.url?.host, "catalog.test")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, staleCatalog)
        }
        await state.load(api: service, catalog: catalog, current: { true })
        await catalog.waitForPendingRefresh()
        await state.load(api: service, catalog: catalog, current: { true })
        XCTAssertNil(state.error); XCTAssertFalse(state.loading)
        XCTAssertEqual(state.models, SATSupportedModelCatalog.bundled.models.sorted())
        XCTAssertEqual(calls, 2)
        clock.addTimeInterval(61)
        AutomationFlowProtocol.handler = { _ in
            calls += 1
            return (200, Data(#"{"ok":true,"schema":1,"purpose":"supported-models","version":"2026-12-01.10","models":["test/model"],"featuredModelIds":[]}"#.utf8))
        }
        await state.load(api: service, catalog: catalog, current: { true })
        await catalog.waitForPendingRefresh()
        await state.load(api: service, catalog: catalog, current: { true })
        XCTAssertEqual(state.models, ["test/model"])
        XCTAssertEqual(calls, 3)
        let reloaded = SATPublicModelCatalog(defaults: defaults, baseURL: URL(string: "https://catalog.test")!, now: { clock })
        XCTAssertEqual(reloaded.models, ["test/model"])
        clock.addTimeInterval(301)
        AutomationFlowProtocol.handler = { request in
            calls += 1; XCTAssertEqual(request.url?.host, "catalog.test")
            return (503, Data(#"{"ok":false}"#.utf8))
        }
        await state.load(api: service, catalog: catalog, current: { true })
        await catalog.waitForPendingRefresh()
        XCTAssertNil(state.error); XCTAssertEqual(state.models, ["test/model"]); XCTAssertEqual(calls, 4)
    }

}

private final class AutomationFlowProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    static var hold: ((AutomationFlowProtocol) -> Bool)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if Self.hold?(self) == true { return }
        do {
            guard let handler = Self.handler else { throw URLError(.badURL) }
            let (status, data) = try handler(request); reply(status, data)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    func reply(_ status: Int, _ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    static func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
                if count == 0 { break }; data.append(contentsOf: bytes.prefix(count))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
