import Foundation

struct SATWorkflow: Decodable, Equatable, Identifiable {
    let id: String
    let title: String
    let objective: String?
    let description: String?
    let status: String
    let trigger: SATWorkflowTrigger?
    let nodes: [SATWorkflowNode]?
    let lastRunAt: String?
    let lastRunSummary: String?

    var scheduleLabel: String {
        switch trigger?.type {
        case "cron": trigger?.schedule ?? "Scheduled"
        case "tool": "Triggered by an agent"
        default: "Manual"
        }
    }
}

struct SATWorkflowTrigger: Decodable, Equatable {
    let type: String
    let schedule: String?
}

struct SATWorkflowNode: Decodable, Equatable, Identifiable {
    let id: String
    let kind: String
    let label: String
    let agentId: String?
    let instructions: String?
    let runMode: String?
}

struct SATWorkflowRun: Decodable, Equatable, Identifiable {
    let id: String
    let workflowId: String
    let status: String
    let queuedAt: String?
    let startedAt: String?
    let finishedAt: String?
    let resultSummary: String?
    let error: String?

    var historySample: SATAutomationHistorySample? {
        guard let at = finishedAt ?? startedAt ?? queuedAt else { return nil }
        let outcome = ["queued", "waiting_approval"].contains(status) ? "running" : status
        return SATAutomationHistorySample(jobId: workflowId, at: at, outcome: outcome)
    }
}

struct SATWorkflowsResponse: Decodable {
    let ok: Bool
    let workflows: [SATWorkflow]
}

struct SATWorkflowRunsResponse: Decodable {
    let ok: Bool
    let runs: [SATWorkflowRun]
}
