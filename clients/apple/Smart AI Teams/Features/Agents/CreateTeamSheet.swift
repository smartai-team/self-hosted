import SwiftUI

private enum CreateTeamStep: Int {
    case name = 1
    case members = 2
}

struct CreateTeamSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let agents: [AgentSummary]
    let editingTeam: TeamItem?
    var onSaved: (TeamItem) -> Void

    @State private var step: CreateTeamStep = .name
    @State private var name = ""
    @State private var teamID = ""
    @State private var teamIDEdited = false
    @State private var selectedMembers: Set<String> = []
    @State private var leadID = ""
    @State private var working = false
    @State private var error: String?

    init(agents: [AgentSummary], team: TeamItem? = nil, onSaved: @escaping (TeamItem) -> Void) {
        self.agents = agents
        self.editingTeam = team
        self.onSaved = onSaved
        _name = State(initialValue: team?.displayName ?? "")
        _teamID = State(initialValue: team?.id ?? "")
        _teamIDEdited = State(initialValue: team != nil)
        _selectedMembers = State(initialValue: Set(team?.members ?? []))
        _leadID = State(initialValue: team?.lead ?? "")
    }

    private var isEditing: Bool {
        editingTeam != nil
    }

    private var selectableAgents: [AgentSummary] {
        agents.filter { $0.disabled != true || selectedMembers.contains($0.id) }
    }

    private var resolvedTeamID: String {
        let trimmed = teamID.trimmingCharacters(in: .whitespacesAndNewlines)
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
                        wizardHeader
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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle(isEditing ? "Edit team" : "Create team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .name {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Back") { goBack() }
                            .disabled(working)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if step == .members {
                        Button(working ? workingTitle : actionTitle) {
                            Task { await save() }
                        }
                        .disabled(working || !canAdvance)
                    } else {
                        Button("Next") { goForward() }
                            .disabled(!canAdvance)
                    }
                }
            }
            .onChange(of: name) { _, next in
                if !teamIDEdited && !isEditing {
                    teamID = SATAgentCreation.agentIDFromName(next)
                }
            }
        }
    }

    @ViewBuilder
    private var wizardHeader: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { index in
                    Capsule()
                        .fill(index < step.rawValue ? p.primary : p.border.opacity(0.55))
                        .frame(height: 5)
                }
            }
            Text("Step \(step.rawValue) of 2")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(p.textMuted)
                .textCase(.uppercase)
                .tracking(0.8)
            Text(stepTitle)
                .font(.satTitle3.weight(.semibold))
                .foregroundStyle(p.text)
            Text(stepSubtitle)
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .name: nameStep
        case .members: membersStep
        }
    }

    private var nameStep: some View {
        VStack(spacing: 16) {
            fieldBlock(
                title: "What should we call this team?",
                hint: "Use a name your team will recognize in meetings and rules."
            ) {
                TextField("Core team", text: $name)
                    .font(.satHeadline)
            }

            fieldBlock(
                title: "Team id",
                hint: isEditing ? "Team IDs are stable and cannot be changed after creation." : "Lowercase letters, numbers, and dashes. Used in API paths and files."
            ) {
                TextField("core-team", text: $teamID)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(isEditing)
                    .onChange(of: teamID) { _, _ in teamIDEdited = true }
            }
        }
    }

    private var membersStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pick at least one agent. Optional: choose who leads the team.")
                .font(.caption)
                .foregroundStyle(theme.palette.textMuted)

            if selectableAgents.isEmpty {
                Text("No active agents yet. Create an agent first, then add them to this team.")
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
            } else {
                VStack(spacing: 10) {
                    ForEach(selectableAgents) { agent in
                        memberRow(agent)
                    }
                }

                if !selectedMembers.isEmpty {
                    fieldBlock(
                        title: "Team lead (optional)",
                        hint: "The lead shows on the team card and can anchor meeting defaults."
                    ) {
                        Picker("Lead", selection: $leadID) {
                            Text("No lead").tag("")
                            if leadIDPresentWithoutVisibleAgent {
                                Text(leadID).tag(leadID)
                            }
                            ForEach(selectableAgents.filter { selectedMembers.contains($0.id) }) { agent in
                                Text(agent.displayName).tag(agent.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
        }
    }

    private var leadIDPresentWithoutVisibleAgent: Bool {
        !leadID.isEmpty && !selectableAgents.contains { $0.id == leadID }
    }

    private func memberRow(_ agent: AgentSummary) -> some View {
        let p = theme.palette
        let selected = selectedMembers.contains(agent.id)
        return Button {
            SATHaptics.light()
            if selected {
                selectedMembers.remove(agent.id)
                if leadID == agent.id { leadID = "" }
            } else {
                selectedMembers.insert(agent.id)
            }
        } label: {
            HStack(spacing: 12) {
                SATAgentAvatar(agent: agent, size: .medium, content: .emojiOrInitial)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.displayName)
                        .font(.satCaption.weight(.semibold))
                        .foregroundStyle(p.text)
                    Text("@\(agent.id)")
                        .font(.caption2)
                        .foregroundStyle(p.textMuted)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? p.primary : p.textMuted)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(selected ? p.primary.opacity(0.06) : p.surface.opacity(0.94))
                    .overlay(
                        RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                            .stroke(selected ? p.primary.opacity(0.35) : p.border.opacity(0.35), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(SATPressStyle())
    }

    private var stepTitle: String {
        switch step {
        case .name: "Name the team"
        case .members: "Who is on the team?"
        }
    }

    private var stepSubtitle: String {
        switch step {
        case .name:
            isEditing
                ? "Update the team name. The ID stays fixed so meetings and rules keep their links."
                : "Start with a display name. We will suggest a team id you can edit."
        case .members:
            "Select agents for \(name.isEmpty ? "this team" : name), then choose an optional lead."
        }
    }

    private var actionTitle: String {
        isEditing ? "Save" : "Create team"
    }

    private var workingTitle: String {
        isEditing ? "Saving…" : "Creating…"
    }

    private var canAdvance: Bool {
        switch step {
        case .name:
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !resolvedTeamID.isEmpty
                && resolvedTeamID.first?.isLetter == true
        case .members:
            !selectedMembers.isEmpty
        }
    }

    @ViewBuilder
    private func fieldBlock(title: String, hint: String, @ViewBuilder content: () -> some View) -> some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(p.text)
            Text(hint)
                .font(.caption)
                .foregroundStyle(p.textMuted)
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
            error = "Give this team a name and a valid id first."
            return
        }
        error = nil
        teamID = resolvedTeamID
        SATHaptics.light()
        step = .members
    }

    private func goBack() {
        error = nil
        SATHaptics.light()
        step = .name
    }

    @MainActor
    private func save() async {
        working = true
        error = nil
        defer { working = false }

        let id = resolvedTeamID
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let members = Array(selectedMembers).sorted()
        let lead = leadID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLead = lead.isEmpty || !members.contains(lead) ? nil : lead

        if session.usePreviewData {
            let demo = TeamItem(
                id: id,
                name: cleanName,
                members: members,
                lead: resolvedLead,
                createdAt: editingTeam?.createdAt ?? ISO8601DateFormatter().string(from: Date()),
                updatedAt: ISO8601DateFormatter().string(from: Date())
            )
            SATHaptics.success()
            onSaved(demo)
            dismiss()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let team: TeamItem
            if isEditing {
                team = try await api.updateTeam(id: id, name: cleanName, members: members, lead: resolvedLead)
            } else {
                team = try await api.createTeam(
                    id: id,
                    name: cleanName,
                    members: members,
                    lead: resolvedLead
                )
            }
            SATHaptics.success()
            onSaved(team)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}
