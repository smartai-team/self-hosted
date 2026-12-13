import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATAutomationSectionsTests: XCTestCase {
    func testWorkflowsRequireExplicitAccessAndSelectionFallsBack() {
        for enabled in [nil, false] as [Bool?] {
            XCTAssertEqual(SATAutomationSection.available(workflowsEnabled: enabled), [.pulses, .scheduledJobs])
            XCTAssertEqual(SATAutomationSection.workflows.resolved(workflowsEnabled: enabled), .pulses)
            XCTAssertEqual(SATAutomationSection.scheduledJobs.resolved(workflowsEnabled: enabled), .scheduledJobs)
        }
        XCTAssertEqual(SATAutomationSection.available(workflowsEnabled: true), [.pulses, .scheduledJobs, .workflows])
        XCTAssertEqual(SATAutomationSection.workflows.resolved(workflowsEnabled: true), .workflows)
    }

    func testSectionsFollowWebPulseClassifierAndKeepHistorySeparate() {
        let pulse = job("pulse-main", name: "Board work", kind: "agentTurn")
        let namedPulse = job("legacy", name: "Pulse · Ops", kind: "agentTurn")
        let scheduled = job("daily-ops", name: "Daily sweep", kind: "agentTurn")
        let notAnAgentPulse = job("pulse-not-agent", name: "Pulse", kind: "systemEvent")
        let jobs = [pulse, namedPulse, scheduled, notAnAgentPulse]
        XCTAssertEqual(jobs.filter(SATAutomationSection.pulses.includes).map(\.id), ["pulse-main", "legacy"])
        XCTAssertEqual(jobs.filter(SATAutomationSection.scheduledJobs.includes).map(\.id), ["daily-ops", "pulse-not-agent"])
        let runs = [run("1", job: "pulse-main"), run("2", job: "daily-ops"), run("3", job: "unknown"), run("4", job: nil)]
        XCTAssertEqual(SATAutomationSection.pulses.runs(runs, jobs: jobs).map(\.id), ["1"])
        XCTAssertEqual(SATAutomationSection.scheduledJobs.runs(runs, jobs: jobs).map(\.id), ["2"])
        XCTAssertTrue(SATAutomationSection.workflows.runs(runs, jobs: jobs).isEmpty)
    }

    func testFeatureAccessMissingOrDisabledStaysClosed() throws {
        for json in [#"{"ok":true}"#, #"{"ok":true,"featureAccess":null}"#, #"{"ok":true,"featureAccess":{}}"#, #"{"ok":true,"featureAccess":{"workflows":false}}"#] {
            let value = try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data(json.utf8))
            XCTAssertFalse(value.featureAccess?.workflows == true)
        }
        let enabled = try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data(#"{"ok":true,"featureAccess":{"workflows":true}}"#.utf8))
        XCTAssertTrue(enabled.ok && enabled.featureAccess?.workflows == true)
        XCTAssertThrowsError(try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data(#"{"ok":true,"featureAccess":{"workflows":"true"}}"#.utf8)))
    }

    func testCacheCannotSeedDifferentWorkspaceAccountOrHost() {
        let scope = SATAutomationWorkspaceScope(workspaceID: "one", baseURL: URL(string: "https://one.example"), account: "owner@example.com")
        let snapshot = SATAutomationsMemory.Snapshot(jobs: [job("private-job", name: "Private", kind: "agentTurn")], pulseRuns: [], heartbeats: [:])
        SATAutomationsMemory.store(snapshot, for: scope)
        XCTAssertEqual(SATAutomationsMemory.snapshot(for: scope)?.jobs.first?.id, "private-job")
        for other in [
            SATAutomationWorkspaceScope(workspaceID: "two", baseURL: scope.baseURL, account: scope.account),
            SATAutomationWorkspaceScope(workspaceID: "one", baseURL: scope.baseURL, account: "another@example.com"),
            SATAutomationWorkspaceScope(workspaceID: "one", baseURL: URL(string: "https://another.example"), account: scope.account),
            SATAutomationWorkspaceScope(workspaceID: "one", baseURL: scope.baseURL, account: scope.account, preview: true)
        ] {
            XCTAssertNil(SATAutomationsMemory.snapshot(for: other))
        }
    }

    func testWorkflowModelsDecodeNativeReadContractAndHistoryOutcomes() throws {
        let data = Data(#"{"ok":true,"workflows":[{"id":"wf1","title":"Review","status":"active","trigger":{"type":"manual","schedule":null},"nodes":[{"id":"a","kind":"human","label":"Approve","runMode":"approval"}]}]}"#.utf8)
        let response = try JSONDecoder.api.decode(SATWorkflowsResponse.self, from: data)
        XCTAssertEqual(response.workflows.first?.nodes?.first?.runMode, "approval")
        XCTAssertEqual(response.workflows.first?.scheduleLabel, "Manual")
        for status in ["completed", "failed", "running", "waiting_approval", "cancelled"] {
            let run = SATWorkflowRun(id: status, workflowId: "wf1", status: status, queuedAt: "2026-10-25T10:00:00Z", startedAt: nil, finishedAt: nil, resultSummary: nil, error: nil)
            let buckets = SATAutomationHistory.buckets(samples: [try XCTUnwrap(run.historySample)], now: try XCTUnwrap(SATDateFormat.parseISO("2026-10-25T12:00:00Z")))
            let totals = SATAutomationHistory.totals(buckets)
            XCTAssertEqual(totals.succeeded, status == "completed" ? 1 : 0)
            XCTAssertEqual(totals.failed, status == "failed" ? 1 : 0)
            XCTAssertEqual(totals.running, ["running", "waiting_approval"].contains(status) ? 1 : 0)
        }
    }

    func testScheduledHistoryUsesLatestStatusWithoutMixingPulseLedger() throws {
        let jobs = [job("pulse-main", name: "Pulse", kind: "agentTurn"), job("daily", name: "Daily", kind: "agentTurn"), job("failed", name: "Failed", kind: "agentTurn"), job("live", name: "Live", kind: "agentTurn"), job("unknown", name: "Unknown", kind: "agentTurn")]
        let at = "2026-10-25T10:00:00Z"
        let status = try JSONDecoder.api.decode(PulseStatusResponse.self, from: Data(#"{"ok":true,"jobId":"daily","exists":true,"running":false,"lastFinishedAt":"2026-10-25T10:00:00Z","lastOutcome":"ok"}"#.utf8))
        let beats: [String: AutomationHeartbeat] = [
            "pulse-main": .init(lastOutcome: "ok", lastFinishedAt: at),
            "daily": .init(lastOutcome: status.lastOutcome, lastFinishedAt: status.lastFinishedAt),
            "failed": .init(lastOutcome: "error", lastFinishedAt: at),
            "live": .init(running: true, lastOutcome: "ok", lastFinishedAt: at),
            "unknown": .init(lastFinishedAt: at)
        ]
        let samples = SATAutomationSection.scheduledHistory(jobs: jobs, heartbeats: beats, now: try XCTUnwrap(SATDateFormat.parseISO(at)))
        XCTAssertEqual(samples.map(\.jobId), ["daily", "failed", "live"])
        XCTAssertEqual(samples.map(\.outcome), ["ok", "error", "running"])
    }

    func testScheduledCreationRequiresConfirmedPlanAccess() throws {
        let missing = try JSONDecoder.api.decode(CronListResponse.self, from: Data(#"{"ok":true,"jobs":[]}"#.utf8))
        XCTAssertFalse(SATAutomationSection.scheduledJobs.canCreate(paidPlanAutomation: missing.paidPlanAutomation))
        for access in [nil, false] as [Bool?] {
            XCTAssertFalse(SATAutomationSection.scheduledJobs.canCreate(paidPlanAutomation: access))
            XCTAssertTrue(SATAutomationSection.pulses.canCreate(paidPlanAutomation: access))
        }
        XCTAssertTrue(SATAutomationSection.scheduledJobs.canCreate(paidPlanAutomation: true))
        XCTAssertFalse(SATAutomationSection.workflows.canCreate(paidPlanAutomation: true))
    }

    func testEitherConcurrentWorkflowReadDenialIsObservedDespiteOtherFailure() async {
        var denied = false
        async let list: Result<[SATWorkflow], Error> = SATWorkflowAccessRead.result(operation: {
            throw APIError.http(status: 500, message: "Unavailable", code: nil)
        }, onDenied: { denied = true })
        let runs: Result<[SATWorkflowRun], Error> = await SATWorkflowAccessRead.result(operation: {
            throw APIError.http(status: 403, message: "Disabled", code: "WORKFLOWS_BETA")
        }, onDenied: { denied = true })
        XCTAssertTrue(denied)
        guard case .failure = await list, case .failure = runs else { return XCTFail("Both reads must fail") }
    }

    func testWorkflowRunDenialIsObservedBeforeDelayedListCompletes() async {
        var denied = false
        var listFinished = false
        async let list: Result<[SATWorkflow], Error> = SATWorkflowAccessRead.result(operation: {
            try await Task.sleep(for: .milliseconds(50))
            listFinished = true
            return []
        }, onDenied: { denied = true })
        let _: Result<[SATWorkflowRun], Error> = await SATWorkflowAccessRead.result(operation: {
            throw APIError.http(status: 403, message: "Disabled", code: nil)
        }, onDenied: { denied = true })
        XCTAssertTrue(denied)
        XCTAssertFalse(listFinished)
        _ = await list
    }

    private func job(_ id: String, name: String, kind: String) -> CronJobItem {
        CronJobItem(jobId: id, name: name, enabled: true, schedule: nil, payload: CronPayload(kind: kind, agentId: "main", message: nil))
    }
    private func run(_ id: String, job: String?) -> PulseRunRecord {
        PulseRunRecord(id: id, jobId: job, name: nil, agentId: nil, startedAt: "2026-10-25T10:00:00Z", finishedAt: nil, outcome: "ok", summary: nil, error: nil, createdAt: nil)
    }
}
