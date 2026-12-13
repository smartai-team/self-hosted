import SwiftUI

struct SATFactorySettingsSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let factory: SATFactory?
    let agents: [String]
    let scope: SATFactorySessionScope
    let onSaved: (SATFactory) -> Void
    @State private var settings: SATFactorySettings
    @State private var selectedStep: SATFactoryStep?
    @State private var saving = false
    @State private var creationUnconfirmed = false
    @State private var error: String?

    init(factory: SATFactory?, agents: [String], scope: SATFactorySessionScope, onSaved: @escaping (SATFactory) -> Void) {
        self.factory = factory
        self.agents = agents
        self.scope = scope
        self.onSaved = onSaved
        _settings = State(initialValue: factory?.settings ?? SATFactorySettings())
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error { SATFactoryMessage(text: error) }
                Section("Objective") {
                    TextField("Name", text: $settings.name)
                        .accessibilityIdentifier("factory.name")
                    TextField("What should this factory achieve?", text: $settings.objective, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("factory.objective")
                }
                Section("Run settings") {
                    Picker("Approval level", selection: $settings.approvalLevel) {
                        ForEach(SATFactoryApproval.allCases) { level in Text(level.title).tag(level) }
                    }
                    .accessibilityIdentifier("factory.approvalLevel")
                }
                Section("Workflow steps") {
                    Picker("Overseer", selection: $settings.overseerAgentId) {
                        ForEach(overseerChoices, id: \.self) { id in Text("@\(id)").tag(id) }
                    }
                    .accessibilityIdentifier("factory.overseer")
                    ForEach(settings.orderedSteps) { step in
                        Button {
                            selectedStep = step
                        } label: {
                            HStack {
                                Text(step.name).foregroundStyle(theme.palette.text)
                                Spacer()
                                if step.isRequired {
                                    Image(systemName: "lock").accessibilityLabel("Required")
                                }
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            .font(.satSubheadline)
                        }
                        .accessibilityIdentifier("factory.configure.\(step.name)")
                    }
                    Button("Add step", systemImage: "plus") {
                        let step = SATFactoryStep(id: UUID().uuidString.lowercased(), name: "New step", instructions: "", agentId: nil)
                        selectedStep = step
                    }
                    .disabled(settings.steps.filter { !$0.isRequired }.count >= 8)
                }
                Section {
                    Toggle("Use one agent", isOn: Binding(
                        get: { settings.agentMode == "single" },
                        set: { settings.agentMode = $0 ? "single" : "dedicated" }
                    ))
                    if settings.agentMode == "single" {
                        agentPicker("Workflow agent", agents: agents, selection: $settings.agentId)
                        Text("One agent does and checks the work.")
                            .font(.satCaption)
                            .foregroundStyle(theme.palette.textMuted)
                    }
                }
            }
            .foregroundStyle(theme.palette.text)
            .scrollContentBackground(.hidden)
            .background(theme.palette.bg)
            .navigationTitle(factory == nil ? "New factory" : "Configure factory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().accessibilityLabel("Saving factory")
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!valid || creationUnconfirmed)
                            .accessibilityIdentifier("factory.save")
                    }
                }
            }
            .disabled(saving)
            .tint(theme.palette.primaryStrong)
            .sheet(item: $selectedStep) { step in
                SATFactoryStepEditor(
                    step: step,
                    agents: agents,
                    inheritedContext: settings.context,
                    assignedAgent: step.id == SATFactoryStep.ingest
                        ? settings.overseerAgentId : settings.agentId ?? SATFactorySettings.defaultAgentID,
                    showAgent: step.id != SATFactoryStep.ingest &&
                        (settings.agentMode != "single" || step.id == SATFactoryStep.review || step.id == SATFactoryStep.done)
                ) {
                    saveStep($0)
                } onRemove: {
                    settings.steps.removeAll { $0.id == step.id }
                }
                .satModalEnvironments(session: session, theme: theme)
            }
        }
        .interactiveDismissDisabled(saving)
        .onChange(of: session.tenantSessionIdentity) { _, _ in
            if !scope.isCurrent(in: session) { dismiss() }
        }
    }

    private var overseerChoices: [String] {
        Array(Set(agents + [SATFactorySettings.defaultAgentID, settings.overseerAgentId])).sorted()
    }

    private var valid: Bool {
        (1...64).contains(settings.name.trimmingCharacters(in: .whitespacesAndNewlines).count) &&
        (1...1000).contains(settings.objective.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    private func saveStep(_ step: SATFactoryStep) {
        if let index = settings.steps.firstIndex(where: { $0.id == step.id }) {
            settings.steps[index] = step
        } else if step.isRequired {
            settings.steps.append(step)
        } else {
            let index = settings.steps.firstIndex(where: { $0.id == SATFactoryStep.evaluate }) ?? settings.steps.endIndex
            settings.steps.insert(step, at: index)
        }
    }

    private func save() async {
        guard valid, !saving, !creationUnconfirmed, scope.isCurrent(in: session) else { return }
        saving = true
        defer { saving = false }
        let payload = settings
        do {
            let saved: SATFactory
            if scope.workspace.preview {
                saved = .init(id: factory?.id ?? UUID().uuidString, name: payload.name, objective: payload.objective,
                              steps: payload.orderedSteps, approvalLevel: payload.approvalLevel, context: payload.context,
                              overseerAgentId: payload.overseerAgentId, agentMode: payload.agentMode, agentId: payload.agentId,
                              cadence: .paused, scheduleState: "paused", revision: (factory?.revision ?? 0) + 1)
            } else {
                guard let api = session.makeTenantAPI() else { throw APIError.http(status: 401, message: "", code: nil) }
                saved = try await api.saveFactory(payload, existing: factory)
            }
            guard scope.isCurrent(in: session) else {
                markUnconfirmedCreation()
                return
            }
            onSaved(saved)
            dismiss()
        } catch {
            if factory == nil, SATFactorySave.creationUnconfirmed(after: error) {
                markUnconfirmedCreation()
                return
            }
            guard scope.isCurrent(in: session) else { return }
            self.error = (error as? APIError)?.statusCode == 409
                ? "The factory changed. Close this form, refresh the factory, and try again." : UserFacingError.message(for: error)
        }
    }

    private func markUnconfirmedCreation() {
        guard factory == nil, scope.matchesIdentity(in: session) else { return }
        creationUnconfirmed = true
        error = "Check whether the Factory was created. Close this form and refresh the Factory list before trying again."
    }
}

private struct SATFactoryStepEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.satTheme) private var theme
    @State var step: SATFactoryStep
    let agents: [String]
    let inheritedContext: SATFactoryStepContext
    let assignedAgent: String
    let showAgent: Bool
    let onSave: (SATFactoryStep) -> Void
    let onRemove: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Step") {
                    if step.isRequired {
                        Label(step.name, systemImage: "lock")
                    } else {
                        TextField("Name", text: $step.name)
                    }
                    if showAgent {
                        agentPicker("Agent", agents: agents, selection: $step.agentId, automatic: step.id == SATFactoryStep.done)
                    } else {
                        LabeledContent("Agent", value: "@\(assignedAgent)")
                    }
                    Picker("Session context", selection: Binding(
                        get: { step.context ?? inheritedContext },
                        set: { step.context = $0 }
                    )) {
                        ForEach(SATFactoryStepContext.allCases) { context in Text(context.title).tag(context) }
                    }
                    .accessibilityIdentifier("factory.step.context")
                }
                Section("Instructions") {
                    TextField("What should the agent do?", text: $step.instructions, axis: .vertical)
                        .lineLimit(4...10)
                        .accessibilityIdentifier("factory.step.instructions")
                }
                if !step.isRequired {
                    Button("Remove step", role: .destructive) { onRemove(); dismiss() }
                }
            }
            .navigationTitle(step.name)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(theme.palette.bg)
            .tint(theme.palette.primaryStrong)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onSave(step); dismiss() }
                        .disabled(!(1...80).contains(step.name.trimmingCharacters(in: .whitespacesAndNewlines).count) ||
                                  !(1...3000).contains(step.instructions.trimmingCharacters(in: .whitespacesAndNewlines).count))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private func agentPicker(_ title: String, agents: [String], selection: Binding<String?>, automatic: Bool = false) -> some View {
    let defaultAgent = SATFactorySettings.defaultAgentID
    let options = Array(Set(agents + [defaultAgent] + [selection.wrappedValue].compactMap { $0 }))
        .sorted().filter { automatic || $0 != defaultAgent }
    return Picker(title, selection: Binding(
        get: { !automatic && selection.wrappedValue == defaultAgent ? nil : selection.wrappedValue },
        set: { selection.wrappedValue = $0 }
    )) {
        Text(automatic ? "Automatic" : "@\(defaultAgent) (default)").tag(nil as String?)
        ForEach(options, id: \.self) { id in Text("@\(id)").tag(Optional(id)) }
    }
}
