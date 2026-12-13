import SwiftUI

private enum CreateAgentStep: Int, CaseIterable {
    case name = 1
    case profile = 2
    case ready = 3

    var label: String {
        switch self {
        case .name: "Name"
        case .profile: "Profile"
        case .ready: "Ready"
        }
    }
}

struct AgentFormSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(SATSubscriptionStore.self) private var subscriptionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onCreated: (AgentSummary) -> Void

    @State private var step: CreateAgentStep = .name
    @State private var name = ""
    @State private var agentID = ""
    @State private var agentIDEdited = false
    @State private var emoji = "🧪"
    @State private var themeText = ""
    @State private var role = ""
    @State private var model = SATAgentCreation.systemDefaultModel
    @State private var modelOptions: [String] = []
    @State private var modelsLoading = false
    @State private var advancedOpen = false

    @State private var working = false
    @State private var createStatusIndex = 0
    @State private var error: String?
    @State private var createdAgent: AgentSummary?
    @State private var pulseDone = false
    @State private var pulseScheduled = false
    @State private var pulseWorking = false
    @State private var paidPlanAutomation = true
    @State private var pulsePlanLoading = false

    private var resolvedAgentID: String {
        let trimmed = agentID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return SATAgentCreation.agentIDFromName(name)
    }

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        stepIndicator
                        if working {
                            creatingPanel
                        } else {
                            if let error {
                                Text(error)
                                    .font(.satCaption)
                                    .foregroundStyle(p.danger)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(p.danger.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            stepContent
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle(step == .ready ? "Agent ready" : "Create agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .name || step == .ready {
                        Button(step == .ready ? "Done" : "Cancel") {
                            if step == .ready, let agent = createdAgent {
                                finish(with: agent)
                            } else {
                                dismiss()
                            }
                        }
                    } else {
                        Button("Back") { goBack() }
                            .disabled(working)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if step == .ready {
                        if showSchedulePulseCTA {
                            Button(pulseWorking ? "Enabling…" : "Also run every 3 hours") {
                                Task { await enableScheduledPulse() }
                            }
                            .disabled(pulseWorking || pulsePlanLoading)
                        }
                    } else if !working {
                        Button(step == .profile ? "Create agent" : "Continue") {
                            if step == .name { goForward() }
                            else { Task { await saveAgent() } }
                        }
                        .disabled(!canAdvance)
                    }
                }
            }
            .task { await loadModels() }
            .onChange(of: step) { _, next in
                if next == .ready { Task { await loadPulsePlan() } }
            }
            .task(id: working) {
                guard working else { return }
                createStatusIndex = 0
                while !Task.isCancelled, working {
                    try? await Task.sleep(for: .seconds(2.4))
                    createStatusIndex = (createStatusIndex + 1) % SATAgentCreation.createStatusMessages.count
                }
            }
        }
    }

    @ViewBuilder
    private var stepIndicator: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(CreateAgentStep.allCases, id: \.rawValue) { item in
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(item.rawValue < step.rawValue ? p.success.opacity(0.2) : item == step ? p.primary.opacity(0.18) : p.surfaceMuted)
                                .frame(width: 24, height: 24)
                            if item.rawValue < step.rawValue {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(p.success)
                            } else {
                                Text("\(item.rawValue)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(item == step ? p.primary : p.textMuted)
                            }
                        }
                        Text(item.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(item == step ? p.text : p.textMuted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.border.opacity(0.45)).frame(height: 4)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [p.primary, p.primaryStrong],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * progressFraction, height: 4)
                        .animation(SATMotion.spring(reduceMotion: reduceMotion), value: step)
                }
            }
            .frame(height: 4)
            if !working {
                Text("Step \(step.rawValue) of 3")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(p.textMuted)
                    .textCase(.uppercase)
                    .tracking(0.8)
                Text(stepTitle)
                    .font(.satTitle3.weight(.semibold))
                    .foregroundStyle(p.text)
            }
        }
    }

    private var progressFraction: CGFloat {
        CGFloat(step.rawValue - 1) / 2.0
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .name: nameStep
        case .profile: profileStep
        case .ready: readyStep
        }
    }

    private var nameStep: some View {
        VStack(spacing: 16) {
            TextField("Growth Strategist", text: nameBinding)
                .font(.satHeadline)
                .multilineTextAlignment(.center)
                .padding(12)
                .background(theme.palette.surface.opacity(0.94))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.palette.border.opacity(0.35), lineWidth: 1)
                )

            HStack(spacing: 2) {
                Text("@")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(theme.palette.textMuted)
                TextField(handlePlaceholder, text: agentIDBinding)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var handlePlaceholder: String {
        let suggested = SATAgentCreation.agentIDFromName(name)
        return suggested.isEmpty ? "agent-id" : suggested
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { name },
            set: { updateName($0) }
        )
    }

    private var agentIDBinding: Binding<String> {
        Binding(
            get: { agentID },
            set: { updateAgentID($0) }
        )
    }

    private func updateName(_ nextName: String) {
        name = nextName
        if !agentIDEdited {
            agentID = SATAgentCreation.agentIDFromName(nextName)
        }
    }

    private func updateAgentID(_ nextID: String) {
        agentIDEdited = true
        agentID = SATAgentCreation.normalizeAgentID(nextID)
    }

    private var profileStep: some View {
        VStack(spacing: 16) {
            profileHero

            fieldBlock(title: "Brief description") {
                TextField("A proactive operator who turns vague ideas into crisp campaigns", text: $themeText)
            }

            fieldBlock(title: "Role & instructions") {
                TextField(
                    "Describe this agent's responsibilities…",
                    text: $role,
                    axis: .vertical
                )
                .lineLimit(4...10)
            }

            DisclosureGroup(isExpanded: $advancedOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Model")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.palette.textMuted)
                    Picker("Model", selection: $model) {
                        Text(SATChatModels.autoTitle).tag(SATAgentCreation.systemDefaultModel)
                        ForEach(SATChatModels.pickerModelIDs(catalog: modelOptions), id: \.self) { option in
                            Text(SATChatModels.displayTitle(for: option)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    if modelsLoading {
                        Text("Loading live model catalog…")
                            .font(.caption)
                            .foregroundStyle(theme.palette.textMuted)
                    }
                }
                .padding(.top, 8)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Advanced settings")
                        .font(.satCaption.weight(.semibold))
                        .foregroundStyle(theme.palette.text)
                    Text("Auto, or a pinned model")
                        .font(.caption)
                        .foregroundStyle(theme.palette.textMuted)
                }
            }
            .padding(14)
            .background(theme.palette.surface.opacity(0.94))
            .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(theme.palette.border.opacity(0.35), lineWidth: 1)
            )
        }
    }

    private var profileHero: some View {
        let p = theme.palette
        return VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [p.primary.opacity(0.2), p.primaryStrong.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 88, height: 88)
                TextField("", text: $emoji)
                    .font(.system(size: 44))
                    .multilineTextAlignment(.center)
                    .frame(width: 88, height: 88)
                    .accessibilityLabel("Agent emoji")
            }
            Text(name.isEmpty ? "New agent" : name)
                .font(.satHeadline)
                .foregroundStyle(p.text)
            Text("@\(resolvedAgentID.isEmpty ? "agent" : resolvedAgentID)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(p.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surface.opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                        .stroke(p.border.opacity(0.35), lineWidth: 1)
                )
        )
    }

    private var readyStep: some View {
        let p = theme.palette
        let id = createdAgent?.id ?? resolvedAgentID
        let avatarAgent = createdAgent ?? AgentSummary(id: id, name: name, emoji: emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : emoji)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SATAgentAvatar(agent: avatarAgent, size: .large, content: .emojiOrInitial)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Agent @\(id) is ready.")
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                    if pulseScheduled {
                        Text("This agent will also wake on a schedule (every 3 hours).")
                            .font(.satCaption)
                            .foregroundStyle(p.textMuted)
                    } else if pulseDone {
                        Text("Board heartbeat is set up—run it anytime from Automations.")
                            .font(.satCaption)
                            .foregroundStyle(p.textMuted)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(p.success.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                            .stroke(p.success.opacity(0.25), lineWidth: 1)
                    )
            )

            if pulsePlanLoading {
                Text("Checking plan…")
                    .font(.caption)
                    .foregroundStyle(p.textMuted)
            } else if !paidPlanAutomation {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scheduled automations need Core")
                        .font(.satCaption.weight(.semibold))
                        .foregroundStyle(p.text)
                    Text("Manual board runs still work on Starter. Upgrade to add a recurring schedule.")
                        .font(.caption)
                        .foregroundStyle(p.textMuted)
                    Button("Unlock scheduled automations") {
                        subscriptionStore.present(.automationUnlock)
                    }
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(p.primary)
                }
                .padding(14)
                .background(p.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var creatingPanel: some View {
        let p = theme.palette
        return VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(p.primary)
            Text(SATAgentCreation.createStatusMessages[createStatusIndex])
                .font(.satCaption.weight(.medium))
                .foregroundStyle(p.textMuted)
                .multilineTextAlignment(.center)
                .id(createStatusIndex)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                .animation(SATMotion.spring(reduceMotion: reduceMotion), value: createStatusIndex)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surface.opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                        .stroke(p.border.opacity(0.35), lineWidth: 1)
                )
        )
    }

    private var stepTitle: String {
        switch step {
        case .name: "What should we call this agent?"
        case .profile: "Shape their profile"
        case .ready: "You're all set"
        }
    }

    private var canAdvance: Bool {
        switch step {
        case .name:
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !resolvedAgentID.isEmpty
                && resolvedAgentID.first?.isLetter == true
        case .profile:
            true
        case .ready:
            false
        }
    }

    private var showSchedulePulseCTA: Bool {
        paidPlanAutomation && pulseDone && !pulseScheduled
    }

    @ViewBuilder
    private func fieldBlock(title: String, @ViewBuilder content: () -> some View) -> some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(p.text)
            content()
                .padding(12)
                .background(p.surface.opacity(0.94))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(p.border.opacity(0.35), lineWidth: 1)
                )
        }
    }

    private func goForward() {
        guard canAdvance else {
            error = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Give this agent a name first."
                : "Handle must start with a letter and use lowercase letters, numbers, or dashes."
            return
        }
        error = nil
        agentID = resolvedAgentID
        SATHaptics.light()
        step = .profile
    }

    private func goBack() {
        error = nil
        SATHaptics.light()
        step = .name
    }

    @MainActor
    private func loadModels() async {
        guard !session.usePreviewData, let api = session.makeTenantAPI() else { return }
        modelsLoading = true
        defer { modelsLoading = false }
        modelOptions = api.fetchSupportedModelCatalog().models ?? []
    }

    @MainActor
    private func loadPulsePlan() async {
        pulsePlanLoading = true
        defer { pulsePlanLoading = false }
        if session.usePreviewData {
            paidPlanAutomation = true
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        paidPlanAutomation = (try? await api.fetchCronJobs())?.paidPlanAutomation ?? true
    }

    @MainActor
    private func saveAgent() async {
        working = true
        error = nil
        createStatusIndex = 0
        defer { working = false }

        let id = resolvedAgentID
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTheme = themeText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedModel = model == SATAgentCreation.systemDefaultModel ? nil : model

        if session.usePreviewData {
            try? await Task.sleep(for: .seconds(1.2))
            pulseDone = true
            createdAgent = AgentSummary(
                id: id,
                name: cleanName,
                emoji: cleanEmoji.isEmpty ? nil : cleanEmoji,
                role: cleanRole.isEmpty ? SATAgentCreation.defaultRole : cleanRole,
                disabled: false,
                connected: false
            )
            SATHaptics.success()
            step = .ready
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let savedID = try await api.createAgent(
                id: id,
                name: cleanName,
                role: cleanRole.isEmpty ? SATAgentCreation.defaultRole : cleanRole,
                emoji: cleanEmoji.isEmpty ? "✨" : cleanEmoji,
                theme: cleanTheme.isEmpty ? SATAgentCreation.defaultTheme : cleanTheme,
                model: selectedModel,
                generateWithAi: true
            )
            pulseScheduled = false
            do {
                _ = try await api.createManualPulseForAgent(agentId: savedID)
                pulseDone = true
            } catch {
                pulseDone = false
            }
            createdAgent = AgentSummary(
                id: savedID,
                name: cleanName,
                emoji: cleanEmoji.isEmpty ? nil : cleanEmoji,
                role: cleanRole.isEmpty ? SATAgentCreation.defaultRole : cleanRole,
                disabled: false,
                connected: false
            )
            SATHaptics.success()
            step = .ready
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func enableScheduledPulse() async {
        guard let id = createdAgent?.id, paidPlanAutomation, !pulseScheduled, !pulseWorking else { return }
        let origin = SATAutomationWorkspaceScope(session: session)
        let current = { origin == SATAutomationWorkspaceScope(session: session) && !Task.isCancelled }
        pulseWorking = true
        defer { pulseWorking = false }

        if session.usePreviewData {
            pulseScheduled = true
            SATHaptics.success()
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        do {
            try await api.upgradeAgentPulseToSchedule(agentId: id, current: current)
            guard current() else { return }
            pulseScheduled = true
            SATHaptics.success()
        } catch let err {
            guard current() else { return }
            if let apiErr = err as? APIError, apiErr.isPaidPlanRequired {
                subscriptionStore.present(.automationUnlock)
                return
            }
            error = UserFacingError.message(for: err)
        }
    }

    private func finish(with agent: AgentSummary) {
        onCreated(agent)
        dismiss()
    }
}
