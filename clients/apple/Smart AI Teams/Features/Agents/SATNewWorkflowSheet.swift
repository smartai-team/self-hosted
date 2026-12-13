import SwiftUI

struct SATNewWorkflowSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let agents: [AgentSummary]
    let scope: SATAutomationWorkspaceScope
    let template: SATAutomationTemplate?
    @Bindable var model: SATWorkflowCreationState
    var canCreate: () -> Bool?
    var onBack: () -> Void
    var onCreated: (SATWorkflow) -> Void
    var onAccessDenied: () -> Void
    var onRetryAccess: () -> Void
    private var activeAgents: [AgentSummary] { agents.filter { $0.disabled != true } }
    private var current: Bool { scope == SATAutomationWorkspaceScope(session: session) && canCreate() == true && !Task.isCancelled }

    var body: some View {
        NavigationStack {
            Form {
                if canCreate() == nil {
                    Section {
                        Text("Workflow access needs to be checked.").font(.satCaption)
                        Button("Retry access check", action: onRetryAccess).disabled(model.working)
                    }
                }
                if model.saved != nil { Section { Text("Draft saved. Waiting for the access check to finish.") } }
                if let error = model.error { Section { Text(error).foregroundStyle(theme.palette.danger) } }
                Group {
                    Section {
                        TextField("Workflow name", text: $model.draft.title)
                        TextField("What should this workflow achieve?", text: $model.draft.objective, axis: .vertical).lineLimit(2...5)
                        TextField("Description", text: $model.draft.description, axis: .vertical).lineLimit(2...5)
                    } header: { Text(template?.title ?? "Create your own") }
                    Section("Agent") {
                        if activeAgents.isEmpty { Text("No active agents available. Close this sheet and refresh Agents.") }
                        else {
                            Picker("Run agent steps as", selection: $model.agentId) {
                                ForEach(activeAgents) { agent in Text(agent.displayName).tag(agent.id) }
                            }
                        }
                    }
                    Section("Trigger") {
                        Picker("Start", selection: $model.draft.trigger.type) {
                            Text("Manual").tag("manual")
                            Text("Schedule").tag("cron")
                        }
                        if model.draft.trigger.type == "cron" {
                            TextField("Cron schedule", text: Binding(get: { model.draft.trigger.schedule ?? "" }, set: { model.draft.trigger.schedule = $0 }))
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        Text("Saved as a draft. It won’t run until you activate or run it.")
                            .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                    }
                    Section("Steps") {
                        ForEach($model.draft.nodes) { $node in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(node.label).font(.satHeadline)
                                    Spacer()
                                    if node.kind == "human" || node.runMode == "approval" {
                                        Label("Approval", systemImage: "person.crop.circle.badge.checkmark").font(.satCaption)
                                    }
                                }
                                if node.kind == "agent" || node.kind == "human" || !node.instructions.isEmpty {
                                    TextField("Instructions", text: $node.instructions, axis: .vertical).lineLimit(3...8)
                                }
                            }
                        }
                    }
                    if model.draft.edges.contains(where: { $0.conditionKind != "always" }) {
                        Section("Routing") {
                            ForEach(model.draft.edges.filter { $0.conditionKind != "always" }) { edge in
                                Text("\(edge.fromId) → \(edge.toId): \(edge.label.isEmpty ? edge.conditionValue ?? "Condition" : edge.label)")
                                    .font(.satCaption)
                            }
                        }
                    }
                }
                .disabled(model.working || model.outcomeUnknown || model.saved != nil)
            }
            .scrollContentBackground(.hidden).background(theme.palette.bg)
            .navigationTitle("Workflow draft")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.outcomeUnknown ? "Close" : "Back") { if model.outcomeUnknown { dismiss() } else { onBack() } }.disabled(model.working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.working ? "Creating…" : "Create") { Task { await create() } }
                        .disabled(model.working || model.outcomeUnknown || !model.canSubmit(access: canCreate(), currentScope: scope == SATAutomationWorkspaceScope(session: session)) || !activeAgents.contains { $0.id == model.agentId })
                }
            }
            .interactiveDismissDisabled(model.working)
            .onChange(of: canCreate()) { _, allowed in
                if allowed == true, let saved = model.saved, scope == SATAutomationWorkspaceScope(session: session) {
                    onCreated(saved); dismiss()
                }
            }
            .onAppear {
                if !activeAgents.contains(where: { $0.id == model.agentId }), let first = activeAgents.first { model.agentId = first.id }
            }
        }
    }

    @MainActor
    private func create() async {
        guard model.canSubmit(access: canCreate(), currentScope: scope == SATAutomationWorkspaceScope(session: session)), current, activeAgents.contains(where: { $0.id == model.agentId }) else { return }
        model.working = true; model.error = nil
        defer { model.working = false }
        model.draft.assignAgent(model.agentId); model.draft.synchronizeTrigger()
        if session.usePreviewData {
            let value = SATWorkflow(id: "preview-\(UUID().uuidString)", title: model.draft.title, objective: model.draft.objective, description: model.draft.description, status: "draft",
                                    trigger: .init(type: model.draft.trigger.type, schedule: model.draft.trigger.schedule), nodes: model.draft.nodes.map {
                SATWorkflowNode(id: $0.id, kind: $0.kind, label: $0.label, agentId: $0.refId, instructions: $0.instructions, runMode: $0.runMode)
            }, lastRunAt: nil, lastRunSummary: nil)
            onCreated(value); dismiss(); return
        }
        guard let api = session.makeTenantAPI() else { model.error = "Workspace not connected"; return }
        var sentCreate = false
        do {
            let access = try await api.fetchPlatformMe(usageDetail: false)
            guard current else { return }
            guard access.ok, access.featureAccess?.workflows == true else { onAccessDenied(); return }
            sentCreate = true
            let value = try await api.createWorkflowDraft(model.draft)
            guard scope == SATAutomationWorkspaceScope(session: session) else { return }
            model.saved = value
            if canCreate() == true { onCreated(value); dismiss() }
        } catch let failure {
            guard scope == SATAutomationWorkspaceScope(session: session) else { return }
            if (failure as? APIError)?.statusCode == 403 { onAccessDenied(); return }
            // The server chooses a new ID. Never blindly repeat an uncertain POST.
            if sentCreate && (failure is CancellationError || (failure as? APIError)?.statusCode == nil || ((failure as? APIError)?.statusCode ?? 0) >= 500) {
                model.outcomeUnknown = true
                model.error = "Couldn’t confirm whether the draft was saved. Close and refresh Workflows before trying again."
            } else { model.error = UserFacingError.message(for: failure) }
        }
    }
}
