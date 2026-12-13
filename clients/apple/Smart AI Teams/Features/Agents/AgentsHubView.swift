import SwiftUI

struct AgentsHubView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var mode: AgentsAreaMode = .agents
    @State private var agents: [AgentSummary] = []
    @State private var loading = true
    @State private var error: String?
    @State private var pingNote: String?
    @State private var showCreateAgent = false
    @State private var showCreateAutomation = false
    @State private var creatingAutomationSection: SATAutomationSection?
    @State private var showCreateTeam = false
    @State private var editingAgent: AgentSummary?
    @State private var path = NavigationPath()
    @State private var lastMentionOpen: (id: String, at: Date)?

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                agentsToolbar

                Group {
                    if loading, mode == .agents {
                        SATShimmerStack(rows: 5).padding(.top, 4)
                    } else if let error, mode == .agents {
                        SATEmptyState(
                            icon: "person.3",
                            title: "Agents unavailable",
                            message: error,
                            actionTitle: "Retry",
                            action: { Task { await reloadAgents() } }
                        )
                    } else {
                        content
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .bottomTrailing) {
                contextualFAB
            }
            .satWorkspaceNavigationBar()
            .navigationDestination(for: AgentSummary.self) { agent in
                AgentDetailView(agent: agent) { updated in
                    if let updated {
                        if let idx = agents.firstIndex(where: { $0.id == updated.id }) {
                            agents[idx] = updated
                        }
                    } else {
                        agents.removeAll { $0.id == agent.id }
                    }
                }
            }
            .sheet(isPresented: $showCreateAgent) {
                AgentFormSheet { created in
                    withAnimation(SATMotion.spring(reduceMotion: reduceMotion)) { agents.insert(created, at: 0) }
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .sheet(item: $editingAgent) { agent in
                SATAgentProfileEditor(agent: agent) { saved in
                    if let index = agents.firstIndex(where: { $0.id == saved.id }) {
                        agents[index] = saved
                    }
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .sheet(item: $creatingAutomationSection) { section in
                SATAutomationCreateSheet(section: section, agents: agents, scope: SATAutomationWorkspaceScope(session: session),
                    workflowsAllowed: { false }, retryWorkflowAccess: {}, onCreated: { _ in
                        NotificationCenter.default.post(name: .satAgentsAreaRefresh, object: nil,
                            userInfo: ["area": AgentsAreaMode.automations.rawValue])
                    }, onWorkflowCreated: { _ in }, onAccessDenied: { creatingAutomationSection = nil })
                    .satModalEnvironments(session: session, theme: theme)
            }
            .satPopupAlert(isPresented: $showCreateAutomation, title: "New automation", actions: [
                .init(title: "New pulse", role: .default, handler: { creatingAutomationSection = .pulses }),
                .init(title: "New scheduled job", role: .default, handler: { creatingAutomationSection = .scheduledJobs }),
                .init(title: "Cancel", role: .cancel, handler: {})
            ])
            .sheet(isPresented: $showCreateTeam) {
                CreateTeamSheet(agents: agents) { _ in
                    NotificationCenter.default.post(
                        name: .satAgentsAreaRefresh,
                        object: nil,
                        userInfo: ["area": AgentsAreaMode.teams.rawValue]
                    )
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .refreshable { await refreshCurrentMode() }
            .task(id: session.isShowingCachedWorkspace) { await bootstrap() }
            .overlay(alignment: .bottom) {
                if let pingNote {
                    Text(pingNote)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.palette.text)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .shadow(color: theme.palette.shadowSoft, radius: 12, y: 6)
                        .padding(.bottom, 12)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(SATMotion.spring(reduceMotion: reduceMotion), value: pingNote)
            .animation(SATMotion.spring(reduceMotion: reduceMotion), value: mode)
            .onAppear { consumePendingNavigation() }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenAgentDetail)) { note in
                openAgentDetail(from: note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenAgentsArea)) { note in
                if let raw = note.userInfo?["area"] as? String,
                   let next = AgentsAreaMode(rawValue: raw) {
                    withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) { mode = next }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenCreatePulse)) { _ in
                mode = .automations
                creatingAutomationSection = .pulses
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenOrgChartLink)) { _ in
                mode = .orgChart
            }
        }
        .satHidesFloatingTabBar(!path.isEmpty)
        .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: path.count)
    }

    @ViewBuilder
    private var agentsToolbar: some View {
        VStack(alignment: .leading, spacing: 12) {
            SATPillTabStrip(options: AgentsAreaMode.pillOptions, selection: $mode)
                .padding(.top, 8)
        }
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var content: some View {
        Group {
            switch mode {
            case .agents:
                AgentsListView(
                    agents: $agents,
                    loading: loading,
                    error: error,
                    onRetry: { Task { await reloadAgents() } },
                    onCreate: { showCreateAgent = true },
                    onPing: { agent in Task { await ping(agent) } },
                    onEdit: { editingAgent = $0 }
                )
            case .automations:
                AgentsAutomationsView(agents: agents, scope: SATAutomationWorkspaceScope(session: session)) { agentId in
                    openAgentDetail(agentId: agentId)
                } onRequestCreateAutomation: {
                    showCreateAutomation = true
                }
                .id(SATAutomationWorkspaceScope(session: session))
            case .orgChart:
                AgentsOrgChartView(agents: agents) { agent in
                    path.append(agent)
                }
            case .teams:
                AgentsTeamsView(agents: agents) {
                    showCreateTeam = true
                }
            case .reports:
                AgentsReportsView(agents: agents) { agentId in
                    openAgentDetail(agentId: agentId)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(mode)
        .transition(
            reduceMotion
                ? .opacity
                : .asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.98)).combined(with: .offset(x: 10)),
                    removal: .opacity.combined(with: .scale(scale: 0.98)).combined(with: .offset(x: -10))
                )
        )
    }

    @ViewBuilder
    private var contextualFAB: some View {
        switch mode {
        case .agents where !loading && error == nil:
            SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: "New agent") {
                showCreateAgent = true
            }
        case .automations:
            SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: "Add automation") {
                showCreateAutomation = true
            }
        case .teams:
            SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: "Create team") {
                showCreateTeam = true
            }
        case .orgChart:
            SATFloatingActionButton(systemImage: "link.circle.fill", accessibilityLabel: "Add org link") {
                NotificationCenter.default.post(name: .satOpenOrgChartLink, object: nil)
            }
        default:
            EmptyView()
        }
    }

    private func consumePendingNavigation() {
        if let area = SATAppNavigation.consumePendingAgentsArea() {
            mode = area
        }
        guard let agentId = SATAppNavigation.consumePendingAgentDetail() else { return }
        openAgentDetail(agentId: agentId)
    }

    private func openAgentDetail(from note: Notification) {
        guard let agentId = note.userInfo?["agentId"] as? String else { return }
        openAgentDetail(agentId: agentId)
    }

    private func openAgentDetail(agentId: String) {
        let agentId = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agentId.isEmpty else { return }
        _ = SATAppNavigation.consumePendingAgentDetail()
        if let last = lastMentionOpen,
           last.id.caseInsensitiveCompare(agentId) == .orderedSame,
           Date().timeIntervalSince(last.at) < 0.8 {
            return
        }
        lastMentionOpen = (agentId, Date())
        Task { @MainActor in
            var resolvedId = agentId
            if agentId.lowercased() == "pip", !session.usePreviewData {
                guard let api = session.makeTenantAPI() else { return }
                do {
                    resolvedId = try await api.resolvePipMention()
                } catch let lookupError {
                    error = UserFacingError.message(for: lookupError)
                    return
                }
            }
            if let agent = agents.first(where: { $0.id.caseInsensitiveCompare(resolvedId) == .orderedSame }) {
                path.append(agent)
                return
            }
            await reloadAgents()
            if let agent = agents.first(where: { $0.id.caseInsensitiveCompare(resolvedId) == .orderedSame }) {
                path.append(agent)
            }
        }
    }

    @MainActor
    private func bootstrap() async {
        await reloadAgents()
    }

    @MainActor
    private func refreshCurrentMode() async {
        await reloadAgents(forceProfiles: true)
        NotificationCenter.default.post(
            name: .satAgentsAreaRefresh,
            object: nil,
            userInfo: ["area": mode.rawValue]
        )
    }

    @MainActor
    private func reloadAgents(forceProfiles: Bool = false) async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData {
            agents = PreviewData.agents
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            agents = try await api.fetchAgents(forceProfileRefresh: forceProfiles)
        } catch is CancellationError {
            // A newer refresh or confirmed profile save superseded this list.
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func ping(_ agent: AgentSummary) async {
        SATHaptics.medium()
        if session.usePreviewData {
            pingNote = "Pulse sent to \(agent.displayName)"
            try? await Task.sleep(for: .seconds(2.2))
            pingNote = nil
            SATHaptics.success()
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        pingNote = "Nudging \(agent.displayName)…"
        do {
            try await api.pingAgent(id: agent.id)
            pingNote = "Pulse sent to \(agent.displayName)"
            SATHaptics.success()
        } catch let err {
            pingNote = UserFacingError.message(for: err)
            session.showBanner(pingNote ?? "Ping failed", isError: true)
        }
        try? await Task.sleep(for: .seconds(2))
        pingNote = nil
    }
}

extension Notification.Name {
    static let satOpenAgentsArea = Notification.Name("sat.openAgentsArea")
    static let satAgentsAreaRefresh = Notification.Name("sat.agentsAreaRefresh")
    static let satOpenOrgChartLink = Notification.Name("sat.openOrgChartLink")
    static let satOpenCreatePulse = Notification.Name("sat.openCreatePulse")
}
