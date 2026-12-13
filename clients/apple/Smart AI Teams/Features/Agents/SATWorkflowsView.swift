import SwiftUI

struct SATWorkflowSelection: Identifiable {
    let workflow: SATWorkflow
    let runs: [SATWorkflowRun]
    let historyUnavailable: Bool
    var id: String { workflow.id }
}

/// Browse existing workflows without executing or modifying them.
struct SATWorkflowsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let scope: SATAutomationWorkspaceScope
    var justCreated: SATWorkflow? = nil
    var canRead: () -> Bool
    var onOpen: (SATWorkflowSelection) -> Void
    var onAccessDenied: () -> Void

    @State private var workflows: [SATWorkflow] = []
    @State private var runs: [SATWorkflowRun] = []
    @State private var loading = true
    @State private var error: String?
    @State private var historyError = false
    @State private var requestID = UUID()

    private var current: Bool {
        !Task.isCancelled && canRead() && scope == SATAutomationWorkspaceScope(session: session)
    }

    var body: some View {
        Group {
            if loading, workflows.isEmpty {
                SATShimmerStack(rows: 3)
            } else if let error, workflows.isEmpty {
                SATEmptyState(icon: "arrow.triangle.branch", title: "Workflows unavailable", message: error,
                              actionTitle: "Retry", action: { Task { await load() } })
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if error != nil || historyError {
                            HStack {
                                Text(error ?? "Couldn’t load workflow run history.")
                                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                Spacer()
                                Button("Retry") { Task { await load() } }
                            }
                        }
                        if workflows.isEmpty {
                            SATEmptyState(icon: "arrow.triangle.branch", title: "No workflows yet",
                                          message: "Create your own or pick a template to get started.")
                        } else {
                            historyPanel
                            ForEach(workflows.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) { workflow in
                                Button {
                                    guard current else { return }
                                    onOpen(SATWorkflowSelection(workflow: workflow, runs: runs.filter { $0.workflowId == workflow.id }, historyUnavailable: historyError))
                                } label: {
                                    SATCard {
                                        HStack(spacing: 12) {
                                            Image(systemName: "arrow.triangle.branch")
                                                .font(.title3).foregroundStyle(theme.palette.text)
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(workflow.title).font(.satHeadline).foregroundStyle(theme.palette.text)
                                                Text(workflow.scheduleLabel).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                                if let objective = workflow.objective, !objective.isEmpty {
                                                    Text(objective).font(.satCaption).foregroundStyle(theme.palette.textMuted).lineLimit(2)
                                                }
                                            }
                                            Spacer(minLength: 4)
                                            Text(workflow.status.capitalized)
                                                .font(.satCaption.weight(.semibold))
                                                .foregroundStyle(workflow.status == "active" ? theme.palette.success : theme.palette.textMuted)
                                            Image(systemName: "chevron.right").foregroundStyle(theme.palette.textMuted)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("View workflow steps and recent runs")
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .satFloatingTabBarContentInset(extra: 12)
                }
                .refreshable { await load() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
    }

    private var historyPanel: some View {
        let buckets = SATAutomationHistory.buckets(samples: runs.compactMap(\.historySample))
        let totals = SATAutomationHistory.totals(buckets)
        return SATCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Run history").font(.satHeadline).foregroundStyle(theme.palette.text)
                Text("\(totals.succeeded) succeeded · \(totals.failed) failed · \(totals.running) running")
                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                SATAutomationRunChart(buckets: buckets)
            }
        }
    }

    @MainActor
    private func load() async {
        guard current else { return }
        let token = UUID()
        requestID = token
        loading = true
        error = nil
        defer { if requestID == token { loading = false } }
        if session.usePreviewData {
            workflows = (justCreated.map { [$0] } ?? []) + SATAutomationPreview.workflows.filter { $0.id != justCreated?.id }
            runs = SATAutomationPreview.workflowRuns
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        let denied: @MainActor @Sendable () -> Void = {
            if current, requestID == token { onAccessDenied() }
        }
        async let loadedWorkflows = SATWorkflowAccessRead.result(operation: { try await api.fetchWorkflows() }, onDenied: denied)
        async let loadedRuns = SATWorkflowAccessRead.result(operation: { try await api.fetchWorkflowRuns() }, onDenied: denied)
        let (rowsResult, historyResult) = await (loadedWorkflows, loadedRuns)
        guard current, requestID == token else { return }
        switch rowsResult {
        case .success(let rows): workflows = rows
        case .failure(let failure): error = UserFacingError.message(for: failure)
        }
        switch historyResult {
        case .success(let history): runs = history; historyError = false
        case .failure: runs = []; historyError = true
        }
    }
}

struct SATWorkflowDetailSheet: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let selection: SATWorkflowSelection

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    SATCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(selection.workflow.title).font(.satTitle3)
                            Text("\(selection.workflow.status.capitalized) · \(selection.workflow.scheduleLabel)")
                                .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                            if let objective = selection.workflow.objective, !objective.isEmpty { Text(objective).font(.satBody) }
                            if let description = selection.workflow.description, !description.isEmpty { Text(description).font(.satCaption) }
                            if let summary = selection.workflow.lastRunSummary, !summary.isEmpty {
                                Text("Last run").font(.satHeadline)
                                Text(summary).font(.satBody).textSelection(.enabled)
                            }
                        }
                    }
                    if let nodes = selection.workflow.nodes, !nodes.isEmpty {
                        Text("Steps").font(.satHeadline).accessibilityAddTraits(.isHeader)
                        ForEach(nodes) { node in
                            SATCard {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(node.label.isEmpty ? node.kind.capitalized : node.label).font(.satHeadline)
                                    Text(node.kind.capitalized + (node.runMode == "approval" ? " · Approval required" : ""))
                                        .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                    if let agent = node.agentId, !agent.isEmpty { Text("@\(agent)").font(.satCaption) }
                                    if let instructions = node.instructions, !instructions.isEmpty {
                                        Text(instructions).font(.satBody).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                    Text("Recent runs").font(.satHeadline).accessibilityAddTraits(.isHeader)
                    if selection.historyUnavailable {
                        Text("Run history is unavailable. Close this sheet and pull to refresh Workflows to retry.")
                            .font(.satBody).foregroundStyle(theme.palette.textMuted)
                    } else if selection.runs.isEmpty {
                        Text("No runs in recent history.").font(.satBody).foregroundStyle(theme.palette.textMuted)
                    }
                    ForEach(selection.runs) { run in
                        SATCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(run.status.replacingOccurrences(of: "_", with: " ").capitalized).font(.satHeadline)
                                if let date = SATDateFormat.parseISO(run.finishedAt ?? run.startedAt ?? run.queuedAt) {
                                    Text(SATDateFormat.mediumDateTime(date)).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                }
                                if let summary = run.resultSummary, !summary.isEmpty { Text(summary).font(.satBody) }
                                if let error = run.error, !error.isEmpty { Text(error).font(.satCaption).foregroundStyle(theme.palette.danger) }
                            }
                        }
                    }
                }
                .foregroundStyle(theme.palette.text)
                .padding(16)
            }
            .background(theme.palette.bg)
            .navigationTitle("Workflow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
