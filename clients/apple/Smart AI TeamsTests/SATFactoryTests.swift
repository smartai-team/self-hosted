import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATFactoryTests: XCTestCase {
    func testOnlyBrandedFactoryFallbackOnOriginalURLMeansUnsupported() throws {
        let path = "/api/factories?view=assignees"
        let url = try XCTUnwrap(URL(string: "https://tenant.example" + path))
        let html = Data(#"<title>Smart AI Team</title><div id="root"></div>/brand/sat-logo-square-sage-glow.png"#.utf8)
        func detect(_ data: Data, route: String = "/api/factories?view=assignees", responseURL: URL? = nil, status: Int = 200) -> Bool {
            let response = HTTPURLResponse(url: responseURL ?? url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
            return APIClient.isFactoryAppShell(path: route, method: "GET", url: url, response: response, data: data)
        }
        XCTAssertTrue(detect(html))
        XCTAssertFalse(detect(html, route: "/api/cron"))
        XCTAssertFalse(detect(html, responseURL: url.deletingLastPathComponent()))
        XCTAssertFalse(detect(html, status: 503))
        XCTAssertFalse(detect(Data("<html>Sign in</html>".utf8)))
    }

    func testAnOpenDraftCannotFollowWorkspaceSwitchAndReturn() {
        let session = AppSession()
        session.enterPreviewMode()
        let original = SATFactorySessionScope(session: session)
        let workspace = session.activeWorkspace
        XCTAssertTrue(original.isCurrent(in: session))

        session.isBiometricLocked = true
        XCTAssertFalse(original.isCurrent(in: session))
        XCTAssertTrue(original.matchesIdentity(in: session))
        session.isBiometricLocked = false

        session.activeWorkspace = nil
        XCTAssertFalse(original.isCurrent(in: session))
        session.activeWorkspace = workspace
        XCTAssertFalse(original.isCurrent(in: session))
        XCTAssertTrue(SATFactorySessionScope(session: session).isCurrent(in: session))
    }

    func testOldScheduleReadCannotClearUnknownOutcomeAfterReopening() {
        let factory = SATFactory(id: "factory", name: "Research", objective: "Collect evidence", steps: [],
                                 approvalLevel: .l1, context: .fresh, overseerAgentId: nil, agentMode: "dedicated",
                                 agentId: nil, cadence: .paused, scheduleState: "paused", revision: 1)
        let session = AppSession()
        session.enterPreviewMode()
        let original = SATFactoryFloorState(factory: factory, tickets: [])
        session.factoryFloorStates[factory.id] = original
        let oldReadGeneration = original.scheduleGeneration

        original.scheduleGeneration += 1
        original.pendingCadence = .hourly
        let reopened = session.factoryFloorStates[factory.id]
        XCTAssertTrue(reopened === original)
        XCTAssertEqual(reopened?.pendingCadence, .hourly)

        original.pendingCadence = nil
        original.scheduleGeneration += 1
        original.needsRefresh = true
        XCTAssertFalse(original.acceptRead(factory, tickets: [], generation: oldReadGeneration, sequence: 1))
        XCTAssertTrue(reopened?.needsRefresh == true)
        XCTAssertTrue(original.acceptRead(factory, tickets: [], generation: original.scheduleGeneration, sequence: 2))
        XCTAssertFalse(original.needsRefresh)
    }

    func testOlderDirectoryReadCannotOverwriteNewTicketProgressAtSameFactoryRevision() {
        let factory = SATFactory(id: "release", name: "Release", objective: "", steps: [], approvalLevel: .l1,
                                 context: nil, overseerAgentId: nil, agentMode: "dedicated", agentId: nil,
                                 cadence: .paused, scheduleState: "paused", revision: 1)
        let ticket = SATFactoryTicket(id: "task", title: "Ship", status: "done", storyPoints: 1,
                                      factoryIds: ["release"], factoryRun: nil)
        let session = AppSession()
        let floor = SATFactoryFloorState(factory: factory, tickets: [])
        let first = session.beginFactoryRead()
        let second = session.beginFactoryRead()
        XCTAssertTrue(floor.acceptRead(factory, tickets: [ticket], generation: 0, sequence: second))
        XCTAssertFalse(floor.acceptRead(factory, tickets: [], generation: 0, sequence: first))
        XCTAssertEqual(floor.tickets.first?.status, "done")
    }

    func testFactoryDenialRedactsOpenFloorsAndRejectsLateReadsUntilFreshAuthorization() {
        let session = AppSession()
        let factory = SATFactory(id: "release", name: "Release", objective: "", steps: [], approvalLevel: .l1,
                                 context: nil, overseerAgentId: nil, agentMode: "dedicated", agentId: nil,
                                 cadence: .paused, scheduleState: "paused", revision: 1)
        let first = session.beginFactoryRead()
        XCTAssertTrue(session.confirmFactoryAccess(true, read: first))
        session.factoryFloorStates[factory.id] = SATFactoryFloorState(factory: factory, tickets: [])
        let delayedProfile = session.beginFactoryRead()
        let denial = session.beginFactoryRead()
        XCTAssertTrue(session.confirmFactoryAccess(false, read: denial))
        XCTAssertTrue(session.factoryFloorStates.isEmpty)
        XCTAssertFalse(session.confirmFactoryAccess(true, read: delayedProfile))
        XCTAssertFalse(session.factoryAccess.allowed)
        let renewed = session.beginFactoryRead()
        XCTAssertTrue(session.confirmFactoryAccess(true, read: renewed))
        XCTAssertFalse(session.confirmFactoryAccess(false, read: delayedProfile))
        XCTAssertTrue(session.factoryAccess.allowed)
        XCTAssertEqual(session.factoryAccess.deniedThrough, denial)
        XCTAssertTrue(session.factoryFloorStates.isEmpty)
    }

    func testMissingFloorCannotBeReopenedByAnEarlierListOrDispatchALateEdit() {
        let session = AppSession()
        let factory = SATFactory(id: "f", name: "Release", objective: "", steps: [], approvalLevel: .l1,
                                 context: nil, overseerAgentId: nil, agentMode: "dedicated", agentId: nil,
                                 cadence: .paused, scheduleState: "paused", revision: 1)
        let initial = session.beginFactoryRead()
        let oldFloor = SATFactoryFloorState(factory: factory, tickets: [], readSequence: initial)
        session.confirmFactoryAccess(true, read: initial)
        session.installFactoryFloor(oldFloor, read: initial)
        let delayed = session.beginFactoryRead()
        let missing = session.beginFactoryRead()
        session.markFactoryMissing(oldFloor, read: missing)
        session.installFactoryFloor(oldFloor, read: delayed)
        XCTAssertNil(session.factoryFloorStates[factory.id])
        let fresh = session.beginFactoryRead()
        let reopened = SATFactoryFloorState(factory: factory, tickets: [], readSequence: fresh)
        session.installFactoryFloor(reopened, read: fresh)
        XCTAssertTrue(session.hasFactoryFloor(reopened))
        XCTAssertFalse(session.hasFactoryFloor(oldFloor))
        session.confirmFactoryAccess(false, read: session.beginFactoryRead())
        XCTAssertFalse(session.hasFactoryFloor(reopened))
    }

    func testTransientFactoryCheckDoesNotRevokeAccess() {
        for status in [401, 403, 404] {
            XCTAssertTrue(SATFactoryAccess.isDenied(APIError.http(status: status, message: "", code: nil)))
        }
        XCTAssertFalse(SATFactoryAccess.isDenied(APIError.http(status: 503, message: "", code: nil)))
        XCTAssertFalse(SATFactoryAccess.isDenied(APIError.decode))
    }

    func testProfileRolesMatchEffectiveAssignmentsInWorkflowOrder() {
        var steps = SATFactorySettings().orderedSteps
        steps[1].agentId = "planner"
        steps.append(.init(id: SATFactoryStep.review, name: "Independent review", instructions: "", agentId: "reviewer"))
        steps[steps.count - 2].agentId = "finisher"
        func factory(_ mode: String, approval: SATFactoryApproval) -> SATFactory {
            SATFactory(id: "release", name: "Release", objective: "", steps: steps, approvalLevel: approval,
                       context: nil, overseerAgentId: nil, agentMode: mode, agentId: "writer", cadence: .paused,
                       scheduleState: "paused", revision: 1)
        }
        let dedicated = factory("dedicated", approval: .l1)
        XCTAssertEqual(dedicated.roles(for: "main"), ["Oversee", "Ingest", "Execute", "Evaluate"])
        XCTAssertEqual(dedicated.roles(for: "planner"), ["Plan"])
        XCTAssertEqual(dedicated.roles(for: "reviewer"), [])
        let single = factory("single", approval: .l2)
        XCTAssertEqual(single.roles(for: "writer"), ["Plan", "Execute", "Evaluate"])
        XCTAssertEqual(single.roles(for: "reviewer"), ["Independent review"])
        XCTAssertEqual(single.roles(for: "finisher"), ["Done"])
        XCTAssertEqual(single.roles(for: "planner"), [])
        XCTAssertEqual(single.roles(for: "main"), ["Oversee", "Ingest"])
    }

    func testFactoryTabAccessIsIndependentFromWorkflows() {
        XCTAssertEqual(SATAutomationSection.available(workflowsEnabled: false, factoriesEnabled: true),
                       [.pulses, .scheduledJobs, .factories])
        XCTAssertEqual(SATAutomationSection.available(workflowsEnabled: true, factoriesEnabled: true),
                       [.pulses, .scheduledJobs, .workflows, .factories])
        XCTAssertFalse(SATAutomationSection.available(workflowsEnabled: true).contains(.factories))
    }

    func testNewFactorySendsNullableAgentAssignments() throws {
        let settings = SATFactorySettings()
        let encoded = try JSONEncoder().encode(SATFactorySave(settings: settings, revision: nil))
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let payload = try XCTUnwrap(request["settings"] as? [String: Any])
        let steps = try XCTUnwrap(payload["steps"] as? [[String: Any]])
        XCTAssertTrue(payload["agentId"] is NSNull)
        XCTAssertEqual(payload["overseerAgentId"] as? String, "main")
        XCTAssertNil(payload["shareHandoffs"])
        XCTAssertEqual(steps.compactMap { $0["name"] as? String }, ["Ingest", "Plan", "Execute", "Evaluate", "Done"])
        XCTAssertTrue(steps.allSatisfy { $0["agentId"] is NSNull })
    }

    func testLiveContractKeepsOverseerAndStepContextWhenSavingLevelTwo() throws {
        var settings = SATFactorySettings()
        settings.approvalLevel = .l2
        settings.overseerAgentId = "coordinator"
        settings.agentMode = "single"
        settings.agentId = "worker"
        settings.steps[1].context = .shared
        settings.steps[4].agentId = "closer"
        let data = try JSONEncoder().encode(settings)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let steps = try XCTUnwrap(payload["steps"] as? [[String: Any]])
        XCTAssertEqual(steps.compactMap { $0["name"] as? String }, ["Ingest", "Plan", "Execute", "Evaluate", "L2 Review", "Done"])
        XCTAssertEqual(steps[1]["context"] as? String, "shared")
        XCTAssertEqual(steps.last?["agentId"] as? String, "closer")

        var response = payload
        response["id"] = "fixture"
        response["cadence"] = "paused"
        response["scheduleState"] = "paused"
        response["revision"] = 4
        let factory = try JSONDecoder().decode(SATFactory.self, from: JSONSerialization.data(withJSONObject: response))
        XCTAssertEqual(factory.settings.overseerAgentId, "coordinator")
        XCTAssertEqual(factory.settings.orderedSteps[1].context, .shared)
        XCTAssertEqual(factory.steps.map { factory.agent(for: $0) }, ["coordinator", "worker", "worker", "worker", "main", "closer"])
        XCTAssertEqual(factory.agentLabel(for: .doneStep), "Automatic")
    }

    func testScheduleRecoveryWaitsForThePersistedLease() throws {
        let payload = """
            {"id":"fixture","name":"Factory","objective":"Validate",
             "steps":[],"agentMode":"dedicated","cadence":"hourly",
             "scheduleState":"syncing","revision":2,"updatedAt":"2026-12-02T05:00:00.123Z"}
            """
        var factory = try JSONDecoder().decode(SATFactory.self, from: Data(payload.utf8))
        let updatedAt = try XCTUnwrap(SATDateFormat.parseISO(factory.updatedAt))
        XCTAssertFalse(factory.canRetrySchedule(at: updatedAt.addingTimeInterval(599)))
        XCTAssertTrue(factory.canRetrySchedule(at: updatedAt.addingTimeInterval(600)))
        factory.updatedAt = nil
        XCTAssertFalse(factory.canRetrySchedule(at: updatedAt.addingTimeInterval(600)))
    }

    func testUncertainFactoryCreationCannotBeRetriedFromTheSameDraft() {
        XCTAssertTrue(SATFactorySave.creationUnconfirmed(after: APIError.decode))
        XCTAssertTrue(SATFactorySave.creationUnconfirmed(after: APIError.transport(URLError(.timedOut))))
        XCTAssertTrue(SATFactorySave.creationUnconfirmed(after: APIError.http(status: 502, message: "", code: nil)))
        XCTAssertFalse(SATFactorySave.creationUnconfirmed(after: APIError.http(status: 400, message: "", code: nil)))
        XCTAssertFalse(SATFactorySave.creationUnconfirmed(after: APIError.invalidURL))
    }

    func testReassignedTicketDoesNotShowPreviousFactoryAsRunning() {
        let ticket = SATFactoryTicket(id: "task_fixture", title: "Research", status: "assigned", storyPoints: 3,
                                      factoryIds: ["destination"], factoryRun: .init(factoryId: "source", state: "running",
                                                                                     cursor: 2, completion: nil))
        XCTAssertEqual(ticket.label(in: "source"), "Running")
        XCTAssertEqual(ticket.label(in: "destination"), "Previous Factory run")
        XCTAssertNil(ticket.run(in: "destination"))
    }
}
