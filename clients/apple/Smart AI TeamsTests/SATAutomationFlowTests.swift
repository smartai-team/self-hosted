import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATAutomationFlowTests: XCTestCase {
    private var agent: AgentSummary { .init(id: "ea", name: "EA", emoji: nil, role: nil, disabled: false, connected: true) }
    private func stored(_ id: String, name: String? = nil, agentID: String? = "ea") -> CronJobItem {
        .init(jobId: id, name: name, enabled: true, schedule: .init(expr: nil, tz: nil, kind: "manual"), payload: .init(kind: "agentTurn", agentId: agentID, message: "Work"))
    }
    func testScheduledOrderValidationAndBackRetainEntireDraft() throws {
        var draft = SATAutomationWizardDraft(section: .scheduledJobs, agentID: "ea")
        XCTAssertEqual(draft.steps, [.work, .agent, .when, .name]); XCTAssertEqual(draft.step, .work)
        XCTAssertFalse(draft.canAdvance(agents: [agent], systemTimezone: "America/Phoenix"))
        draft.instructions = "Summarize the task board"
        XCTAssertTrue(draft.canAdvance(agents: [agent], systemTimezone: "America/Phoenix")); draft.forward()
        XCTAssertEqual(draft.step, .agent); draft.forward(); XCTAssertEqual(draft.step, .when)
        draft.intervalID = "custom"; draft.customExpression = "0 9 * * 1"; draft.timezoneOverride = "Asia/Kolkata"
        draft.enabled = false; draft.model = "test/model"; draft.advancedExpanded = true
        draft.forward(); XCTAssertEqual(draft.step, .name)
        draft.name = "   "; XCTAssertFalse(draft.canAdvance(agents: [agent], systemTimezone: "America/Phoenix"))
        draft.name = "Monday review"; XCTAssertTrue(draft.canAdvance(agents: [agent], systemTimezone: "America/Phoenix"))
        for _ in 0..<3 { draft.back() }; XCTAssertEqual(draft.step, .work)
        for _ in 0..<3 { draft.forward() }
        let saved = try XCTUnwrap(draft.creationDrafts(existing: [], systemTimezone: "America/Phoenix")?.first)
        XCTAssertEqual(saved.name, "Monday review"); XCTAssertEqual(saved.message, "Summarize the task board")
        XCTAssertEqual(saved.schedule, .init(expr: "0 9 * * 1", tz: "Asia/Kolkata", kind: "cron"))
        XCTAssertEqual(saved.model, "test/model"); XCTAssertFalse(saved.enabled); XCTAssertFalse(saved.deliver)
    }
    func testPulseIsTwoStepsOrOneForLockedAgentAndAdvancedStartsCollapsed() {
        let unlocked = SATAutomationWizardDraft(section: .pulses, agentID: "ea")
        XCTAssertEqual(unlocked.steps, [.agent, .when]); XCTAssertEqual(unlocked.step, .agent)
        XCTAssertFalse(unlocked.advancedExpanded)
        let locked = SATAutomationWizardDraft(section: .pulses, lockedAgentID: "ea")
        XCTAssertEqual(locked.steps, [.when]); XCTAssertEqual(locked.step, .when); XCTAssertEqual(locked.agentID, "ea")
    }
    func testInvalidOrDisabledAgentCannotContinue() {
        var draft = SATAutomationWizardDraft(section: .pulses, agentID: "ea")
        XCTAssertTrue(draft.validAgent(in: [agent]))
        draft.agentID = "other"; XCTAssertFalse(draft.validAgent(in: [agent]))
        draft.agentID = "Bad Agent"; XCTAssertFalse(draft.validAgent(in: [agent]))
        let disabled = AgentSummary(id: "ea", name: "EA", emoji: nil, role: nil, disabled: true, connected: false)
        draft.agentID = "ea"; XCTAssertFalse(draft.validAgent(in: [disabled]))
    }
    func testAutomaticPulseIdentityAvoidsNamesIDsAndReservedWeekend() {
        let jobs = [stored("pulse-ea", name: "Legacy board"), stored("old-ea", name: "pulse: @ea (02)"), stored("pulse-ea-3-weekend")]
        let plain = SATAutomationCatalog.nextPulseIdentity(agentID: "ea", existing: jobs)
        XCTAssertEqual(plain.jobID, "pulse-ea-3"); XCTAssertEqual(plain.name, "Pulse: @ea (3)")
        let split = SATAutomationCatalog.nextPulseIdentity(agentID: "ea", existing: jobs, reserveWeekend: true)
        XCTAssertEqual(split.jobID, "pulse-ea-4"); XCTAssertEqual(split.name, "Pulse: @ea (4)")
    }
    func testOtherAgentNamesDoNotConsumePulseNumbersButAllJobIDsDo() {
        let jobs = [stored("foreign", name: "Pulse: @ea", agentID: "other"), stored("pulse-ea-2", name: "Other", agentID: "other")]
        XCTAssertEqual(SATAutomationCatalog.nextPulseIdentity(agentID: "ea", existing: jobs).jobID, "pulse-ea")
    }
    func testPulseTemplateAndAdvancedFieldsSurviveBackAndPersistBothSchedules() throws {
        let template = try XCTUnwrap(try SATAutomationTemplateCatalog.bundled.get().templates(for: .pulses).first { $0.id == "office-30m-weekend-4h" })
        var draft = SATAutomationWizardDraft(section: .pulses, agentID: "ea", template: template)
        draft.forward(); draft.extraInstructions = "Prioritize overdue cards"; draft.timezoneOverride = "Europe/London"; draft.enabled = false
        draft.back(); draft.forward()
        let jobs = try XCTUnwrap(draft.creationDrafts(existing: [], systemTimezone: "America/Phoenix"))
        XCTAssertEqual(jobs.count, 2); XCTAssertEqual(jobs.map(\.schedule.expr), ["*/30 9-17 * * 1-5", "0 */4 * * 0,6"])
        XCTAssertTrue(jobs.allSatisfy { $0.schedule.tz == "Europe/London" && !$0.enabled && !$0.deliver && $0.model == "__agent_default__" })
        XCTAssertTrue(jobs.allSatisfy { $0.message.contains("Prioritize overdue cards") })
        XCTAssertEqual(jobs[1].jobId, jobs[0].jobId + "-weekend")
    }
    func testManualNeedsNoTimezoneAndCustomRequiresValidScheduleAndResolvedZone() {
        var draft = SATAutomationWizardDraft(section: .pulses, lockedAgentID: "ea")
        XCTAssertTrue(draft.validSchedule(systemTimezone: ""))
        XCTAssertEqual(draft.creationDrafts(existing: [], systemTimezone: "")?.first?.schedule.kind, "manual")
        draft.intervalID = "custom"; XCTAssertFalse(draft.validSchedule(systemTimezone: ""))
        draft.timezoneOverride = "America/Phoenix"; draft.customExpression = "0 25 * * *"
        XCTAssertFalse(draft.validSchedule(systemTimezone: "")); XCTAssertNil(draft.creationDrafts(existing: [], systemTimezone: ""))
        draft.customExpression = "0 9 * * 1-5"; XCTAssertTrue(draft.validSchedule(systemTimezone: ""))
    }
    func testSystemTimezoneSelectionIsResolvedExplicitlyAndSystemModelIsOmitted() throws {
        var draft = SATAutomationWizardDraft(section: .scheduledJobs, agentID: "ea")
        draft.instructions = "Review"; draft.name = "Review"; draft.model = "__system_default__"
        let saved = try XCTUnwrap(draft.creationDrafts(existing: [stored("cron-ea-review")], systemTimezone: "America/Phoenix")?.first)
        XCTAssertEqual(saved.jobId, "cron-ea-review-2"); XCTAssertEqual(saved.schedule.tz, "America/Phoenix"); XCTAssertNil(saved.model)
    }
}
