import XCTest
import UIKit
@testable import Smart_AI_Teams

@MainActor
final class SATAutomationTemplateTests: XCTestCase {
    override func tearDown() { TemplateRequestProtocol.handler = nil; super.tearDown() }

    func testBundledCatalogHasEverySectionAndMatchingArtwork() throws {
        let catalog = try SATAutomationTemplateCatalog.bundled.get()
        XCTAssertEqual(catalog.templates(for: .pulses).count, 8)
        XCTAssertEqual(catalog.templates(for: .scheduledJobs).count, 12)
        XCTAssertEqual(catalog.templates(for: .workflows).count, 10)
        XCTAssertEqual(Set(catalog.templates.map(\.assetName)).count, 30)
        for template in catalog.templates {
            XCTAssertNotNil(UIImage(named: template.assetName), template.assetName)
            XCTAssertGreaterThan(template.coverRatio, 0)
        }
        XCTAssertEqual(Set(catalog.templates.map(\.coverAspect)), ["1:1", "4:3", "3:4", "16:9"])
    }
    func testPulseTemplatesKeepWeekdayAndWeekendCadences() throws {
        let templates = try SATAutomationTemplateCatalog.bundled.get().templates(for: .pulses)
        let office = try XCTUnwrap(templates.first { $0.id == "office-30m-weekend-4h" })
        XCTAssertEqual(office.scheduleExpr, "*/30 9-17 * * 1-5")
        XCTAssertEqual(office.weekendExpr, "0 */4 * * 0,6")
        let longDay = try XCTUnwrap(templates.first { $0.id == "long-day-weekend" })
        XCTAssertEqual(longDay.scheduleExpr, "*/15 9-21 * * 1-5")
        XCTAssertEqual(longDay.weekendExpr, "0 */3 * * 0,6")
        let primary = SATCronCreationDraft(jobId: "pulse-ops", name: "Board", schedule: .init(expr: office.scheduleExpr, tz: nil, kind: "cron"), message: "Board work", agentId: "ops", deliver: false, timeoutSeconds: 900)
        let weekend = primary.weekend(try XCTUnwrap(office.weekendExpr))
        XCTAssertEqual(weekend.jobId, "pulse-ops-weekend")
        XCTAssertEqual(weekend.schedule.expr, "0 */4 * * 0,6")
        XCTAssertEqual(weekend.agentId, "ops")
        XCTAssertEqual(weekend.message, primary.message)
        XCTAssertFalse(weekend.deliver)
    }
    func testUncertainCronReconciliationRequiresExactPersistedSettings() {
        let draft = SATCronCreationDraft(jobId: "pulse-ops", name: "Board", schedule: .init(expr: "0 * * * *", tz: nil, kind: "cron"), message: "Work", agentId: "ops", deliver: false, timeoutSeconds: 900)
        var matching = CronJobItem(jobId: draft.jobId, name: draft.name, enabled: true, schedule: draft.schedule,
                                  payload: .init(kind: "agentTurn", agentId: "ops", message: "Work", deliver: false, timeoutSeconds: 900))
        XCTAssertTrue(draft.matches(matching))
        matching = .init(jobId: draft.jobId, name: draft.name, enabled: true, schedule: draft.schedule,
                         payload: .init(kind: "agentTurn", agentId: "ops", message: "Work", deliver: true, timeoutSeconds: 900))
        XCTAssertFalse(draft.matches(matching))
        matching = .init(jobId: draft.jobId, name: draft.name, enabled: false, schedule: draft.schedule,
                         payload: .init(kind: "agentTurn", agentId: "other", message: "Work", deliver: false, timeoutSeconds: 900))
        XCTAssertFalse(draft.matches(matching))
    }
    func testWorkflowGraphsPreserveApprovalsAndBranchesWhenAssigningAgent() throws {
        let templates = try SATAutomationTemplateCatalog.bundled.get().templates(for: .workflows)
        var sawHuman = false, sawBranch = false
        for template in templates {
            var draft = try XCTUnwrap(template.workflow)
            XCTAssertTrue(draft.isValid, template.id)
            let originalEdges = draft.edges
            let originalHumanSteps = draft.nodes.filter { $0.kind == "human" }
            draft.assignAgent("founder-ea"); draft.synchronizeTrigger()
            XCTAssertEqual(draft.edges, originalEdges)
            XCTAssertEqual(draft.nodes.filter { $0.kind == "human" }, originalHumanSteps)
            XCTAssertTrue(draft.nodes.filter { $0.kind == "agent" }.allSatisfy { $0.refId == "founder-ea" })
            XCTAssertTrue(originalHumanSteps.allSatisfy { $0.runMode == "approval" })
            sawHuman = sawHuman || !originalHumanSteps.isEmpty
            sawBranch = sawBranch || originalEdges.contains { $0.conditionKind == "output_contains" }
            let nodeIDs = Set(draft.nodes.map(\.id))
            XCTAssertTrue(draft.edges.allSatisfy { nodeIDs.contains($0.fromId) && nodeIDs.contains($0.toId) })
        }
        XCTAssertTrue(sawHuman); XCTAssertTrue(sawBranch)
    }
    func testCustomWorkflowRequiresNameAndInstructionsAndSynchronizesTrigger() {
        var draft = SATWorkflowDraft.blank
        XCTAssertFalse(draft.isValid)
        draft.title = "My workflow"
        XCTAssertFalse(draft.isValid)
        draft.nodes[1].instructions = "Review the board"
        XCTAssertTrue(draft.isValid)
        draft.trigger = .init(type: "cron", schedule: "0 9 * * 1")
        draft.synchronizeTrigger()
        XCTAssertEqual(draft.nodes.first?.trigger, draft.trigger)
        draft.trigger.schedule = "   "
        XCTAssertFalse(draft.isValid)
    }
    func testWorkflowRequestAlwaysPersistsDraftWithoutAIOrExecution() throws {
        let template = try XCTUnwrap(try SATAutomationTemplateCatalog.bundled.get().templates(for: .workflows).first)
        let draft = try XCTUnwrap(template.workflow)
        let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SATWorkflowCreateRequest(draft: draft))) as! [String: Any]
        XCTAssertEqual(value["status"] as? String, "draft")
        XCTAssertEqual(value["createWithAi"] as? Bool, false)
        XCTAssertEqual(value["createdBy"] as? String, "human")
        XCTAssertNil(value["run"])
        let nodes = try XCTUnwrap(value["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.count, draft.nodes.count)
        XCTAssertTrue(nodes.contains { $0["refId"] as? String == "main" })
        XCTAssertNil(nodes.first?["run_mode"])
    }
    func testWorkflowCreateUsesOnlyDraftEndpointAndCamelCaseContract() async throws {
        var calls = 0
        TemplateRequestProtocol.handler = { request in
            calls += 1
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/workflows")
            let body = try JSONSerialization.jsonObject(with: TemplateRequestProtocol.body(request)) as! [String: Any]
            XCTAssertEqual(body["createWithAi"] as? Bool, false)
            XCTAssertEqual(body["status"] as? String, "draft")
            return (200, Data(#"{"ok":true,"workflow":{"id":"new","title":"Review","status":"draft"}}"#.utf8))
        }
        let draft = try XCTUnwrap(try SATAutomationTemplateCatalog.bundled.get().templates(for: .workflows).first?.workflow)
        let result = try await api().createWorkflowDraft(draft)
        XCTAssertEqual(result.id, "new"); XCTAssertEqual(calls, 1)
    }
    func testWorkflowCreateFailureDoesNotAutomaticallyRepeatPost() async throws {
        var calls = 0
        TemplateRequestProtocol.handler = { request in calls += 1; return (500, Data(#"{"ok":false,"error":"Unavailable"}"#.utf8)) }
        let draft = try XCTUnwrap(try SATAutomationTemplateCatalog.bundled.get().templates(for: .workflows).first?.workflow)
        do { _ = try await api().createWorkflowDraft(draft); XCTFail("Expected failure") } catch { XCTAssertEqual((error as? APIError)?.statusCode, 500) }
        XCTAssertEqual(calls, 1)
    }
    func testTemplateCronPayloadPreservesTimeoutAndDisablesExternalDelivery() async throws {
        TemplateRequestProtocol.handler = { request in
            let body = try JSONSerialization.jsonObject(with: TemplateRequestProtocol.body(request)) as! [String: Any]
            let payload = try XCTUnwrap(body["payload"] as? [String: Any])
            XCTAssertEqual(payload["timeoutSeconds"] as? Int, 360)
            XCTAssertEqual(payload["deliver"] as? Bool, false)
            XCTAssertEqual(payload["agentId"] as? String, "ea")
            XCTAssertEqual(payload["message"] as? String, "Read the news")
            XCTAssertEqual(request.url?.path, "/api/cron")
            return (200, Data(#"{"ok":true,"job":{"jobId":"news","enabled":true}}"#.utf8))
        }
        _ = try await api().createCronJob(jobId: "news", name: "News", schedule: .init(expr: "0 9 * * 1", tz: nil, kind: "cron"), message: "Read the news", agentId: "ea", deliver: false, timeoutSeconds: 360)
    }
    func testSplitPulseRetryReconcilesLostWeekendReplyWithoutRepeatingWrites() async throws {
        let primary = SATCronCreationDraft(jobId: "pulse-ea", name: "Board", schedule: .init(expr: "*/30 9-17 * * 1-5", tz: nil, kind: "cron"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: 900)
        let weekend = primary.weekend("0 */4 * * 0,6")
        var saved: [CronJobItem] = [], posts = 0, gets = 0
        TemplateRequestProtocol.handler = { request in
            if request.url?.path == "/api/settings/timezone" { return (200, Data(#"{"ok":true,"timezone":"America/Phoenix"}"#.utf8)) }
            if request.httpMethod == "GET" {
                gets += 1
                struct Response: Encodable { let ok = true; let jobs: [CronJobItem] }
                return (200, try JSONEncoder().encode(Response(jobs: saved)))
            }
            XCTAssertEqual(request.httpMethod, "POST")
            posts += 1
            let spec = (posts == 1 ? primary : weekend).withTimezone("America/Phoenix")
            let body = try JSONSerialization.jsonObject(with: TemplateRequestProtocol.body(request)) as! [String: Any]
            XCTAssertEqual((body["schedule"] as? [String: Any])?["tz"] as? String, "America/Phoenix")
            let job = CronJobItem(jobId: spec.jobId, name: spec.name, enabled: true, schedule: spec.schedule,
                                  payload: .init(kind: "agentTurn", agentId: spec.agentId, message: spec.message, deliver: spec.deliver, timeoutSeconds: spec.timeoutSeconds))
            saved.append(job)
            if posts == 2 { throw URLError(.networkConnectionLost) }
            struct Response: Encodable { let ok = true; let job: CronJobItem }
            return (200, try JSONEncoder().encode(Response(job: job)))
        }
        let progress = SATCronDraftSubmission()
        do { _ = try await progress.submit([primary, weekend], api: api(), current: { true }); XCTFail("Lost reply must surface") } catch { }
        XCTAssertEqual(progress.confirmedJobs.count, 1)
        XCTAssertEqual(progress.drafts?.first?.schedule.tz, "America/Phoenix")
        let result = try await progress.submit([primary, weekend], api: api(), current: { true })
        XCTAssertEqual(result.jobId, primary.jobId)
        XCTAssertEqual(progress.confirmedJobs.count, 2)
        XCTAssertEqual(posts, 2); XCTAssertEqual(gets, 1)
    }
    func testCronRetryNeverOverwritesDifferentExistingJob() async throws {
        let draft = SATCronCreationDraft(jobId: "same-id", name: "Board", schedule: .init(expr: "0 * * * *", tz: nil, kind: "cron"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: 900)
        var posts = 0
        TemplateRequestProtocol.handler = { request in
            if request.url?.path == "/api/settings/timezone" { return (200, Data(#"{"ok":true,"timezone":"America/Phoenix"}"#.utf8)) }
            if request.httpMethod == "POST" { posts += 1; throw URLError(.networkConnectionLost) }
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, Data(#"{"ok":true,"jobs":[{"jobId":"same-id","name":"Someone else's job","enabled":true}]}"#.utf8))
        }
        let progress = SATCronDraftSubmission()
        do { _ = try await progress.submit([draft], api: api(), current: { true }) } catch { }
        do { _ = try await progress.submit([draft], api: api(), current: { true }); XCTFail("Must refuse collision") }
        catch { XCTAssertEqual((error as? APIError)?.statusCode, 409) }
        XCTAssertEqual(posts, 1)
    }
    func testCreationRefusesStaleWorkspaceBeforeAnyRequest() async throws {
        var calls = 0
        TemplateRequestProtocol.handler = { _ in calls += 1; throw URLError(.badURL) }
        let draft = SATCronCreationDraft(jobId: "pulse-ea", name: "Board", schedule: .init(expr: nil, tz: nil, kind: "manual"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: nil)
        do { _ = try await SATCronDraftSubmission().submit([draft], api: api(), current: { false }); XCTFail("Stale workspace") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(calls, 0)
    }

    func testDefinitiveRejectionAllowsCorrectedCronDraft() async throws {
        let invalid = SATCronCreationDraft(jobId: "job-ea", name: String(repeating: "x", count: 201), schedule: .init(expr: nil, tz: nil, kind: "manual"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: nil)
        let corrected = SATCronCreationDraft(jobId: "job-ea", name: "Board", schedule: invalid.schedule, message: "Work", agentId: "ea", deliver: false, timeoutSeconds: nil)
        var posts = 0
        TemplateRequestProtocol.handler = { request in
            posts += 1
            let body = try JSONSerialization.jsonObject(with: TemplateRequestProtocol.body(request)) as! [String: Any]
            if posts == 1 { return (400, Data(#"{"ok":false,"error":"Invalid request body"}"#.utf8)) }
            XCTAssertEqual(body["name"] as? String, "Board")
            return (200, Data(#"{"ok":true,"job":{"jobId":"job-ea","name":"Board","enabled":true}}"#.utf8))
        }
        let progress = SATCronDraftSubmission()
        do { _ = try await progress.submit([invalid], api: api(), current: { true }); XCTFail("Expected validation failure") } catch { }
        XCTAssertFalse(progress.hasStarted)
        XCTAssertFalse(progress.needsReconciliation)
        let result = try await progress.submit([corrected], api: api(), current: { true })
        XCTAssertEqual(result.name, "Board"); XCTAssertEqual(posts, 2)
    }
    func testTimezoneReadCannotContinueCreationAfterWorkspaceChanges() async throws {
        var current = true, posts = 0
        TemplateRequestProtocol.handler = { request in
            if request.httpMethod == "POST" { posts += 1 }
            current = false
            return (200, Data(#"{"ok":true,"timezone":"America/Phoenix"}"#.utf8))
        }
        let draft = SATCronCreationDraft(jobId: "pulse-ea", name: "Board", schedule: .init(expr: "0 * * * *", tz: nil, kind: "cron"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: 900)
        do { _ = try await SATCronDraftSubmission().submit([draft], api: api(), current: { current }); XCTFail("Stale workspace") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(posts, 0)
    }
    func testWorkflowDraftSurvivesAccessRevalidationAndRetainsUnknownOutcome() throws {
        let template = try XCTUnwrap(try SATAutomationTemplateCatalog.bundled.get().templates(for: .workflows).first?.workflow)
        let retained = SATWorkflowCreationState(draft: template)
        retained.draft.title = "Founder edits"
        retained.draft.nodes[1].instructions = "Keep these edits"
        XCTAssertTrue(retained.canSubmit(access: true, currentScope: true))
        XCTAssertFalse(retained.canSubmit(access: nil, currentScope: true))
        XCTAssertEqual(retained.draft.title, "Founder edits")
        XCTAssertEqual(retained.draft.nodes[1].instructions, "Keep these edits")
        XCTAssertTrue(retained.canSubmit(access: true, currentScope: true))
        retained.outcomeUnknown = true
        XCTAssertFalse(retained.canSubmit(access: nil, currentScope: true))
        XCTAssertFalse(retained.canSubmit(access: true, currentScope: true))
        XCTAssertEqual(retained.draft.title, "Founder edits")
    }
    func testTemplateAccessibilityIncludesVisibleConnectorTools() throws {
        let template = try XCTUnwrap(try SATAutomationTemplateCatalog.bundled.get().templates(for: .scheduledJobs).first { $0.id == "morning-brief" })
        for label in ["Calendar", "Gmail", "Slack", "OpenAI"] { XCTAssertTrue(template.accessibilitySummary.contains(label)) }
    }

    func testFailedReconciliationReadNeverForgetsAnUncertainCreate() async throws {
        for deniedStatus in [401, 403, 429] {
            let draft = SATCronCreationDraft(jobId: "pulse-original", name: "Original", schedule: .init(expr: nil, tz: nil, kind: "manual"), message: "Work", agentId: "ea", deliver: false, timeoutSeconds: nil)
            let edited = SATCronCreationDraft(jobId: "pulse-edited", name: "Edited", schedule: draft.schedule, message: "Different", agentId: "ea", deliver: false, timeoutSeconds: nil)
            let saved = CronJobItem(jobId: draft.jobId, name: draft.name, enabled: true, schedule: draft.schedule,
                                    payload: .init(kind: "agentTurn", agentId: draft.agentId, message: draft.message, deliver: false, timeoutSeconds: nil))
            var posts = 0, denyRead = true
            TemplateRequestProtocol.handler = { request in
                if request.httpMethod == "POST" { posts += 1; throw URLError(.networkConnectionLost) }
                XCTAssertEqual(request.httpMethod, "GET")
                if denyRead { return (deniedStatus, Data(#"{"ok":false,"error":"Read unavailable"}"#.utf8)) }
                struct Response: Encodable { let ok = true; let jobs: [CronJobItem] }
                return (200, try JSONEncoder().encode(Response(jobs: [saved])))
            }
            let progress = SATCronDraftSubmission()
            do { _ = try await progress.submit([draft], api: api(), current: { true }); XCTFail("Lost response") } catch { }
            do { _ = try await progress.submit([draft], api: api(), current: { true }); XCTFail("Read rejected") } catch { }
            XCTAssertTrue(progress.hasStarted)
            XCTAssertTrue(progress.needsReconciliation)
            XCTAssertEqual(progress.drafts?.first?.jobId, draft.jobId)
            denyRead = false
            let result = try await progress.submit([edited], api: api(), current: { true })
            XCTAssertEqual(result.jobId, draft.jobId)
            XCTAssertEqual(posts, 1, "Reconciliation status \(deniedStatus) must not repeat a POST")
        }
    }

    private func api() -> TenantAPI {
        TenantAPI(baseURL: URL(string: "https://template.test")!, accessToken: "test", urlSession: SATURLSession.makeTesting(protocolClasses: [TemplateRequestProtocol.self]))
    }
}

private final class TemplateRequestProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    static func body(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let size = stream.read(&buffer, maxLength: buffer.count)
            if size < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            if size == 0 { return data }
            data.append(contentsOf: buffer.prefix(size))
        }
    }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badURL) }
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
