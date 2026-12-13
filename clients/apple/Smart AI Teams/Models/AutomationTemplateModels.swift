import Foundation

enum SATAutomationTemplateKind: String, Codable { case pulse, job, workflow }

struct SATAutomationTemplate: Decodable, Identifiable, Equatable {
    let id: String
    let kind: SATAutomationTemplateKind
    let title: String
    let detail: String?
    let coverAspect: String
    let toolIds: [String]
    let intervalId: String?
    let scheduleExpr: String?
    let weekendExpr: String?
    let message: String?
    let timeoutSeconds: Int?
    let workflow: SATWorkflowDraft?

    var assetName: String { "SATTemplate-\(kind.rawValue)-\(id)" }
    var coverRatio: Double {
        switch coverAspect { case "4:3": 4 / 3; case "3:4": 3 / 4; case "16:9": 16 / 9; default: 1 }
    }
    var toolLabels: [String] {
        toolIds.map { id in
            switch id {
            case "gcal": "Calendar"; case "gmail": "Gmail"; case "google-drive": "Drive"
            case "google-analytics": "Analytics"; case "openai": "OpenAI"; case "google-meet": "Google Meet"
            default: id.capitalized
            }
        }
    }
    var accessibilitySummary: String {
        let tools = (["Smart AI Teams"] + toolLabels).joined(separator: ", ")
        return [detail, "Tools: " + tools, "Review settings before creating"].compactMap { $0 }.joined(separator: ". ")
    }
    var section: SATAutomationSection {
        switch kind { case .pulse: .pulses; case .job: .scheduledJobs; case .workflow: .workflows }
    }
}

struct SATAutomationTemplateCatalog: Decodable {
    let version: Int
    let templates: [SATAutomationTemplate]
    static let bundled: Result<Self, Error> = Result {
        guard let url = Bundle.main.url(forResource: "SATAutomationTemplates", withExtension: "json") else { throw APIError.decode }
        let catalog = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard catalog.version == 1, !catalog.templates.isEmpty else { throw APIError.decode }
        return catalog
    }
    func templates(for section: SATAutomationSection) -> [SATAutomationTemplate] { templates.filter { $0.section == section } }
}

struct SATWorkflowDraft: Codable, Equatable {
    var title: String
    var objective: String
    var description: String
    var trigger: Trigger
    var nodes: [Node]
    var edges: [Edge]
    struct Trigger: Codable, Equatable {
        var type: String
        var schedule: String?
        var eventKey: String?
    }
    struct Node: Codable, Equatable, Identifiable {
        var id: String
        var kind: String
        var label: String
        var refId: String?
        var trigger: Trigger?
        var instructions: String
        var runMode: String
        var onFailure: String
        var timeoutSec: Int
        var position: Position
    }
    struct Position: Codable, Equatable { var x: Double; var y: Double }
    struct Edge: Codable, Equatable, Identifiable {
        var id: String
        var fromId: String
        var toId: String
        var label: String
        var conditionKind: String
        var conditionValue: String?
        var priority: Int
    }
    static var blank: Self {
        let manual = Trigger(type: "manual")
        return .init(title: "", objective: "", description: "", trigger: manual, nodes: [
            .init(id: "start", kind: "start", label: "Start", trigger: manual, instructions: "", runMode: "auto", onFailure: "halt", timeoutSec: 60, position: .init(x: 80, y: 120)),
            .init(id: "work", kind: "agent", label: "Agent work", refId: "main", instructions: "", runMode: "auto", onFailure: "halt", timeoutSec: 900, position: .init(x: 360, y: 120)),
            .init(id: "end", kind: "end", label: "End", instructions: "", runMode: "auto", onFailure: "halt", timeoutSec: 60, position: .init(x: 640, y: 120))
        ], edges: [
            .init(id: "e1", fromId: "start", toId: "work", label: "", conditionKind: "always", priority: 0),
            .init(id: "e2", fromId: "work", toId: "end", label: "", conditionKind: "always", priority: 1)
        ])
    }
    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 140
        && objective.count <= 4_000 && description.count <= 8_000
        && (trigger.type != "cron" || !(trigger.schedule ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        && nodes.allSatisfy { $0.instructions.count <= 8_000 && ($0.kind != "agent" || !$0.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    }
    mutating func assignAgent(_ id: String) {
        for index in nodes.indices where nodes[index].kind == "agent" { nodes[index].refId = id }
    }
    mutating func synchronizeTrigger() {
        for index in nodes.indices where nodes[index].kind == "start" { nodes[index].trigger = trigger }
    }
}

/// Persistence only: templates cannot activate a schedule or invoke the AI planner.
struct SATWorkflowCreateRequest: Encodable {
    let title: String
    let objective: String
    let description: String
    let trigger: SATWorkflowDraft.Trigger
    let nodes: [SATWorkflowDraft.Node]
    let edges: [SATWorkflowDraft.Edge]
    let status = "draft"
    let createWithAi = false
    let createdBy = "human"
    init(draft: SATWorkflowDraft) {
        title = draft.title; objective = draft.objective; description = draft.description
        trigger = draft.trigger; nodes = draft.nodes; edges = draft.edges
    }
}

struct SATCronCreationDraft: Equatable {
    let jobId: String
    let name: String
    let schedule: CronSchedule
    let message: String
    let agentId: String
    let deliver: Bool
    let timeoutSeconds: Int?
    var enabled: Bool = true
    var model: String? = nil
    func withTimezone(_ timezone: String) -> Self {
        guard schedule.kind == "cron", schedule.tz?.isEmpty != false else { return self }
        return .init(jobId: jobId, name: name, schedule: .init(expr: schedule.expr, tz: timezone, kind: "cron"),
                     message: message, agentId: agentId, deliver: deliver, timeoutSeconds: timeoutSeconds, enabled: enabled, model: model)
    }
    func matches(_ job: CronJobItem) -> Bool {
        job.jobId == jobId && job.name == name && job.enabled == enabled
        && job.schedule == schedule && job.payload?.kind == "agentTurn"
        && job.payload?.agentId == agentId && job.payload?.message == message
        && job.payload?.deliver == deliver && job.payload?.timeoutSeconds == timeoutSeconds && job.payload?.model == model
    }
    func weekend(_ expr: String) -> Self {
        .init(jobId: jobId + "-weekend", name: name + " (Weekend)", schedule: .init(expr: expr, tz: schedule.tz, kind: "cron"),
              message: message, agentId: agentId, deliver: deliver, timeoutSeconds: timeoutSeconds, enabled: enabled, model: model)
    }
}
