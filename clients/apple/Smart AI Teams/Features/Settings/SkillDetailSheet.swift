import SwiftUI

extension SkillCardVariant {
    func pillTone(for palette: SATThemePalette) -> SATLabelPill.Tone {
        switch self {
        case .registered: .success
        case .private: .accent
        case .unregistered: .neutral
        }
    }

    func accentColor(for palette: SATThemePalette) -> Color {
        switch self {
        case .registered: palette.success
        case .private: palette.primaryStrong
        case .unregistered: palette.textMuted
        }
    }
}

struct SkillDetailSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let context: SkillDetailContext
    var onUpdated: () -> Void = {}

    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    @State private var status: String?
    @State private var playbook = ""
    @State private var marketplaceState = SkillsMarketplaceState.empty
    @State private var teams: [TeamItem] = []
    @State private var agents: [AgentSummary] = []
    @State private var staleEntries: [SkillStaleEntry] = []
    @State private var scope: SkillAssignmentScope = .none
    @State private var targetId = ""

    private var canAssign: Bool {
        context.variant == .registered || marketplaceState.installed.contains { $0.id == context.skillId }
    }

    private var teamOptions: [TeamItem] { teams.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending } }
    private var agentOptions: [AgentSummary] { agents.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending } }

    var body: some View {
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard
                        if loading {
                            SATShimmerStack(rows: 3)
                        } else if let error {
                            SATEmptyState(
                                icon: "sparkles",
                                title: "Skill unavailable",
                                message: error,
                                actionTitle: "Retry",
                                action: { Task { await load() } }
                            )
                        } else {
                            if let status {
                                statusBanner(status)
                            }
                            playbookSection
                            if canAssign { scopeSection }
                            if context.variant == .unregistered {
                                SATButton(
                                    title: "Register for assignment",
                                    systemImage: "checkmark.seal",
                                    isLoading: saving,
                                    action: { Task { await registerSkill() } }
                                )
                            }
                            if !staleEntries.isEmpty {
                                staleSection
                            }
                            if context.variant == .registered {
                                SATButton(
                                    title: "Remove from workspace",
                                    systemImage: "trash",
                                    kind: .ghost,
                                    isLoading: saving,
                                    action: { Task { await uninstallSkill() } }
                                )
                            }
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(context.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if canAssign, !loading, error == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { Task { await saveScope() } }
                            .disabled(saving)
                    }
                }
            }
        }
        .task { await load() }
    }

    private var headerCard: some View {
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(context.name)
                        .font(.satHeadline)
                        .foregroundStyle(theme.palette.text)
                    Spacer(minLength: 8)
                    SATLabelPill(text: context.variant.label, tone: context.variant.pillTone(for: theme.palette))
                }
                Text("/\(context.skillId)")
                    .font(.satCaption.monospaced())
                    .foregroundStyle(theme.palette.textMuted)
                if let repo = context.sourceRepo, !repo.isEmpty {
                    Label(repoDisplayName(repo), systemImage: "link")
                        .font(.satCaption2)
                        .foregroundStyle(theme.palette.textMuted)
                        .lineLimit(1)
                }
                if let agentId = context.agentId {
                    SATLabelPill(text: "@\(agentId)", tone: .neutral)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(context.variant.accentColor(for: theme.palette).opacity(0.22), lineWidth: 1)
        )
    }

    private var playbookSection: some View {
        SATCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Playbook preview")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                ScrollView {
                    Text(playbook.isEmpty ? "No SKILL.md content yet." : playbook)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.palette.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
    }

    private var scopeSection: some View {
        SATCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Assignment scope")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                Text("Controls which agent workspaces receive this skill.")
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)

                Picker("Scope", selection: $scope) {
                    ForEach(SkillAssignmentScope.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                if scope == .team {
                    Picker("Team", selection: $targetId) {
                        Text("Select team").tag("")
                        ForEach(teamOptions) { team in
                            Text(team.displayName).tag(team.id)
                        }
                    }
                }
                if scope == .agent {
                    Picker("Agent", selection: $targetId) {
                        Text("Select agent").tag("")
                        ForEach(agentOptions) { agent in
                            Text("@\(agent.id)").tag(agent.id)
                        }
                    }
                }
            }
        }
    }

    private var staleSection: some View {
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sync repair")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                ForEach(staleEntries, id: \.agentId) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("@\(entry.agentId)")
                                .font(.satCaption.weight(.semibold))
                            Text(entry.reason ?? "out of sync")
                                .font(.satCaption2)
                                .foregroundStyle(theme.palette.textMuted)
                        }
                        Spacer()
                        Button("Promote") {
                            Task { await promote(entry) }
                        }
                        .font(.satCaption.weight(.semibold))
                        .disabled(saving)
                    }
                }
                SATButton(
                    title: "Repair all assignments",
                    systemImage: "arrow.triangle.2.circlepath",
                    kind: .secondary,
                    isLoading: saving,
                    action: { Task { await repairAll() } }
                )
            }
        }
    }

    private func statusBanner(_ message: String) -> some View {
        SATCard(padding: 12) {
            Text(message)
                .font(.satCaption)
                .foregroundStyle(theme.palette.text)
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }

        if session.usePreviewData {
            playbook = "# \(context.name)\n\nPreview playbook body."
            teams = PreviewData.teams
            agents = PreviewData.agents
            scope = .missionControl
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            async let stateTask = api.fetchSkillsMarketplaceState()
            async let teamsTask = api.fetchTeams()
            async let agentsTask = api.fetchAgents()
            async let staleTask = api.fetchSkillsStaleness()

            marketplaceState = try await stateTask
            teams = try await teamsTask
            agents = try await agentsTask
            let stale = try await staleTask
            staleEntries = (stale.stale ?? []).filter { $0.skillId == context.skillId }

            let resolved = SkillsMarketplaceService.resolveScope(
                for: context.skillId,
                state: marketplaceState,
                teams: teams
            )
            scope = resolved.scope
            targetId = resolved.targetId ?? context.agentId ?? ""

            if context.variant == .private, let agentId = context.agentId {
                let path = "workspace/agents/\(agentId)/skills/\(context.skillId)/SKILL.md"
                let file = try await api.readWorkspaceFile(path: path)
                playbook = file.content ?? ""
            } else {
                playbook = try await api.readSkillPlaybook(skillId: context.skillId)
            }
        } catch let err {
            if context.variant == .unregistered {
                playbook = "Register this workspace skill to assign it across agents."
            } else {
                error = UserFacingError.message(for: err)
            }
        }
    }

    @MainActor
    private func saveScope() async {
        guard let api = session.makeTenantAPI() else { return }
        saving = true
        status = nil
        defer { saving = false }
        do {
            var state = marketplaceState
            let sync = try await SkillsMarketplaceService.setScope(
                api: api,
                skillId: context.skillId,
                scope: scope,
                targetId: targetId,
                state: &state
            )
            marketplaceState = state
            SATHaptics.success()
            status = "Scope saved. \(sync.summaryLine)"
            onUpdated()
        } catch let err {
            status = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func registerSkill() async {
        guard let api = session.makeTenantAPI() else { return }
        saving = true
        status = nil
        defer { saving = false }
        do {
            var state = marketplaceState
            if let sync = try await SkillsMarketplaceService.registerSkill(api: api, skillId: context.skillId, state: &state) {
                marketplaceState = state
                status = "Registered. \(sync.summaryLine)"
            } else {
                marketplaceState = state
                status = "Registered for assignment."
            }
            SATHaptics.success()
            onUpdated()
        } catch let err {
            status = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func repairAll() async {
        guard let api = session.makeTenantAPI() else { return }
        saving = true
        defer { saving = false }
        do {
            let sync = try await SkillsMarketplaceService.repairSync(api: api)
            SATHaptics.success()
            status = "Repair complete. \(sync.summaryLine)"
            staleEntries = []
            onUpdated()
        } catch let err {
            status = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func promote(_ entry: SkillStaleEntry) async {
        guard let api = session.makeTenantAPI() else { return }
        saving = true
        defer { saving = false }
        do {
            var state = marketplaceState
            if let sync = try await SkillsMarketplaceService.promoteStale(api: api, entry: entry, state: &state) {
                marketplaceState = state
                status = "Promoted @\(entry.agentId)'s copy. \(sync.summaryLine)"
            }
            staleEntries.removeAll { $0.agentId == entry.agentId && $0.skillId == entry.skillId }
            SATHaptics.success()
            onUpdated()
        } catch let err {
            status = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func uninstallSkill() async {
        guard let api = session.makeTenantAPI() else { return }
        saving = true
        defer { saving = false }
        do {
            var state = marketplaceState
            _ = try await SkillsMarketplaceService.uninstall(api: api, skillId: context.skillId, state: &state)
            SATHaptics.success()
            onUpdated()
            dismiss()
        } catch let err {
            status = UserFacingError.message(for: err)
        }
    }

    private func repoDisplayName(_ url: String) -> String {
        url
            .replacingOccurrences(of: "https://github.com/", with: "")
            .replacingOccurrences(of: "http://github.com/", with: "")
    }
}

struct SkillsInstallCelebrationOverlay: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let skillName: String
    @Binding var isPresented: Bool

    @State private var scale: CGFloat = 0.6
    @State private var opacity: Double = 0

    var body: some View {
        if isPresented {
            ZStack {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { dismissCelebration() }

                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(theme.palette.success.opacity(0.18))
                            .frame(width: 88, height: 88)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(theme.palette.success)
                            .scaleEffect(scale)
                    }
                    Text("Installed")
                        .font(.satTitle3)
                        .foregroundStyle(theme.palette.text)
                    Text(skillName)
                        .font(.satSubheadline)
                        .foregroundStyle(theme.palette.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(theme.palette.surface)
                        .shadow(color: theme.palette.shadowSoft, radius: 20, y: 10)
                )
                .padding(.horizontal, 40)
                .opacity(opacity)
            }
            .onAppear {
                SATHaptics.success()
                withAnimation(SATMotion.spring(reduceMotion: reduceMotion)) {
                    scale = 1
                    opacity = 1
                }
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    await MainActor.run { dismissCelebration() }
                }
            }
        }
    }

    private func dismissCelebration() {
        withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
            opacity = 0
            isPresented = false
        }
    }
}

struct SkillImportConfirmSheet: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let draft: SATSkillImportDraft
    var isLoading: Bool
    var onImport: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                SATBackground()
                VStack(alignment: .leading, spacing: 16) {
                    SATCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Import skill playbook")
                                .font(.satHeadline)
                            Text("Install \(draft.suggestedName) as /\(draft.suggestedSkillId) in this workspace.")
                                .font(.satSubheadline)
                                .foregroundStyle(theme.palette.textMuted)
                        }
                    }
                    SATCard(padding: 12) {
                        ScrollView {
                            Text(String(draft.content.prefix(1200)))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(theme.palette.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                    }
                    SATButton(
                        title: "Install playbook",
                        systemImage: "square.and.arrow.down",
                        isLoading: isLoading,
                        action: onImport
                    )
                    SATButton(title: "Cancel", kind: .secondary) { dismiss() }
                }
                .padding(16)
            }
            .navigationTitle("Import SKILL.md")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
