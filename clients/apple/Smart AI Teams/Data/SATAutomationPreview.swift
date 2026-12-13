import Foundation

enum SATAutomationPreview {
    static let workflows = [
        SATWorkflow(id: "preview-weekly", title: "Weekly planning", objective: "Turn the team’s priorities into a weekly plan.",
                    description: "Review, draft and approve the plan.", status: "active",
                    trigger: SATWorkflowTrigger(type: "cron", schedule: "0 9 * * 1"),
                    nodes: [
                        SATWorkflowNode(id: "review", kind: "agent", label: "Review priorities", agentId: "main", instructions: "Review the current task board.", runMode: "auto"),
                        SATWorkflowNode(id: "approve", kind: "human", label: "Approve plan", agentId: nil, instructions: "Review the proposed plan before continuing.", runMode: "approval")
                    ], lastRunAt: SATDateFormat.encodeISO(Date()), lastRunSummary: "The weekly plan is ready for review."),
        SATWorkflow(id: "preview-research", title: "Research brief", objective: "Gather findings for a short brief.", description: nil,
                    status: "draft", trigger: SATWorkflowTrigger(type: "manual", schedule: nil), nodes: [], lastRunAt: nil, lastRunSummary: nil)
    ]
    static let workflowRuns = [
        SATWorkflowRun(id: "preview-run", workflowId: "preview-weekly", status: "completed", queuedAt: SATDateFormat.encodeISO(Date()),
                       startedAt: SATDateFormat.encodeISO(Date()), finishedAt: SATDateFormat.encodeISO(Date()),
                       resultSummary: "Priorities reviewed and a weekly plan prepared.", error: nil)
    ]
}
