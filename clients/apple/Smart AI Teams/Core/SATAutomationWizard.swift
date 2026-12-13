import Foundation
import Observation

/// The form owns one draft for its entire lifetime; Back only changes the step.
struct SATAutomationWizardDraft {
    enum Step: String { case work = "Work", agent = "Agent", when = "When", name = "Name" }
    let section: SATAutomationSection
    let lockedAgentID: String?
    var step: Step
    var agentID: String
    var instructions = ""
    var name = ""
    var intervalID: String
    var customExpression = "0 9 * * 1-5"
    var timezoneOverride = ""
    var enabled = true
    var model = "__agent_default__"
    var extraInstructions = ""
    var advancedExpanded = false
    var template: SATAutomationTemplate?

    init(section: SATAutomationSection, agentID: String = "main", lockedAgentID: String? = nil, template: SATAutomationTemplate? = nil) {
        self.section = section; self.lockedAgentID = lockedAgentID; self.agentID = lockedAgentID ?? agentID
        self.template = template
        self.intervalID = section == .pulses ? SATAutomationCatalog.manualIntervalID : "3h"
        self.step = section == .pulses ? (lockedAgentID == nil ? .agent : .when) : .work
        if let template {
            if section == .pulses { intervalID = template.intervalId ?? SATAutomationCatalog.customScheduleID }
            else {
                name = template.title; instructions = template.message ?? ""
                intervalID = SATAutomationCatalog.cronPresets.first { $0.expr == template.scheduleExpr }?.id ?? SATAutomationCatalog.customScheduleID
            }
            customExpression = template.scheduleExpr ?? customExpression
        }
    }
    var steps: [Step] { section == .pulses ? (lockedAgentID == nil ? [.agent, .when] : [.when]) : [.work, .agent, .when, .name] }
    var number: Int { (steps.firstIndex(of: step) ?? 0) + 1 }
    var isFinal: Bool { step == steps.last }
    var question: String {
        switch step {
        case .work: "What should the agent do?"
        case .agent: "Which agent should run this?"
        case .when: "How often should this run?"
        case .name: "What should we call this job?"
        }
    }
    var expression: String {
        if intervalID == SATAutomationCatalog.customScheduleID { return customExpression.trimmingCharacters(in: .whitespacesAndNewlines) }
        if section == .pulses {
            return SATAutomationCatalog.pulseIntervals.first { $0.id == intervalID }?.expr
                ?? (template?.intervalId == intervalID ? template?.scheduleExpr : nil) ?? ""
        }
        return SATAutomationCatalog.cronPresets.first { $0.id == intervalID }?.expr ?? ""
    }
    var weekendExpression: String? {
        guard section == .pulses else { return nil }
        return SATAutomationCatalog.pulseIntervals.first { $0.id == intervalID }?.weekendExpr
            ?? (template?.intervalId == intervalID ? template?.weekendExpr : nil)
    }
    func resolvedTimezone(system: String) -> String { timezoneOverride.isEmpty ? system : timezoneOverride }
    func validAgent(in agents: [AgentSummary]) -> Bool {
        SATAutomationCatalog.isValidAgentID(agentID) && agents.contains { $0.id == agentID && $0.disabled != true }
    }
    func validSchedule(systemTimezone: String) -> Bool {
        if section == .pulses && intervalID == SATAutomationCatalog.manualIntervalID { return true }
        return TimeZone(identifier: resolvedTimezone(system: systemTimezone)) != nil && !resolvedTimezone(system: systemTimezone).isEmpty
            && SATCronPreview.isValid(expression) && (weekendExpression.map(SATCronPreview.isValid) ?? true)
    }
    func canAdvance(agents: [AgentSummary], systemTimezone: String) -> Bool {
        switch step {
        case .work: !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .agent: validAgent(in: agents)
        case .when: validSchedule(systemTimezone: systemTimezone) && (section != .pulses || validAgent(in: agents))
        case .name: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 200
        }
    }
    mutating func forward() { if let index = steps.firstIndex(of: step), index + 1 < steps.count { step = steps[index + 1] } }
    mutating func back() { if let index = steps.firstIndex(of: step), index > 0 { step = steps[index - 1] } }

    func creationDrafts(existing: [CronJobItem], systemTimezone: String) -> [SATCronCreationDraft]? {
        guard validSchedule(systemTimezone: systemTimezone), SATAutomationCatalog.isValidAgentID(agentID) else { return nil }
        let schedule = section == .pulses && intervalID == SATAutomationCatalog.manualIntervalID
            ? CronSchedule(expr: nil, tz: nil, kind: "manual")
            : CronSchedule(expr: expression, tz: resolvedTimezone(system: systemTimezone), kind: "cron")
        let primary: SATCronCreationDraft
        let override = model == "__system_default__" ? nil : model
        if section == .pulses {
            let identity = SATAutomationCatalog.nextPulseIdentity(agentID: agentID, existing: existing, reserveWeekend: weekendExpression != nil)
            var message = SATAutomationCatalog.defaultPulseMessage(agentId: agentID)
            if !extraInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { message += "\nExtra:\n" + extraInstructions.trimmingCharacters(in: .whitespacesAndNewlines) }
            primary = .init(jobId: identity.jobID, name: identity.name, schedule: schedule, message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                agentId: agentID, deliver: false, timeoutSeconds: 900, enabled: enabled, model: override)
        } else {
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines), work = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 200, !work.isEmpty else { return nil }
            primary = .init(jobId: SATAutomationCatalog.availableCronID(agentID: agentID, name: title, existing: existing), name: title,
                schedule: schedule, message: work, agentId: agentID, deliver: false, timeoutSeconds: template?.timeoutSeconds, enabled: enabled, model: override)
        }
        return [primary] + (weekendExpression.map { [primary.weekend($0)] } ?? [])
    }
}

/// Catalog loading never replaces the form draft or its selected model.
@MainActor @Observable
final class SATAutomationModels {
    private(set) var models: [String] = []
    private(set) var loading = false
    private(set) var error: String?
    deinit {}
    func load(api: TenantAPI, catalog: SATPublicModelCatalog? = nil, current: @MainActor () -> Bool) async {
        guard !loading, current(), !Task.isCancelled else { return }
        loading = true; error = nil
        defer { loading = false }
        let catalog = api.fetchSupportedModelCatalog(catalog: catalog)
        guard current(), !Task.isCancelled else { return }
        models = Array(Set((catalog.models ?? []).filter { !$0.hasPrefix("__") })).sorted()
    }
}
