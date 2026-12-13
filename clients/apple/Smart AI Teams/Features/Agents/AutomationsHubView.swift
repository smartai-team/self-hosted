import SwiftUI

struct AutomationsHubView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        let scope = SATAutomationWorkspaceScope(session: session)
        AutomationsWorkspaceView(scope: scope).id(scope)
    }
}

private struct AutomationsWorkspaceView: View {
    let scope: SATAutomationWorkspaceScope
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var agents: [AgentSummary] = []
    @State private var path = NavigationPath()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedSection: SATAutomationSection = .pulses
    @State private var workflowsEnabled: Bool?
    @Environment(\.satAgentStartup) private var agentStartup
    @State private var factoryAccessError: String?
    @State private var factoryRetry = 0
    private var activeFactoryScope: SATFactorySessionScope? {
        let scope = SATFactorySessionScope(session: session)
        return scope.isCurrent(in: session) && !session.isShowingCachedWorkspace ? scope : nil
    }
    private var factoriesEnabled: Bool { activeFactoryScope != nil && session.factoryAccess.allowed }
    @State private var accessError: String?
    @State private var accessRequest = UUID()
    @State private var creatingSection: SATAutomationSection?
    @State private var selectedWorkflow: SATWorkflowSelection?
    @State private var workflowListVersion = UUID()
    @State private var justCreatedWorkflow: SATWorkflow?

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                SATPillTabStrip(
                    options: SATAutomationSection.available(workflowsEnabled: workflowsEnabled, factoriesEnabled: factoriesEnabled).map {
                        SATSegmentOption($0, title: $0.title)
                    },
                    selection: $selectedSection
                )
                .padding(.vertical, 8)
                .accessibilityLabel("Automation sections")

                if let factoryAccessError {
                    HStack {
                        Text(factoryAccessError).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        Spacer()
                        Button("Retry") { factoryRetry += 1 }.accessibilityLabel("Retry factory access")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                if let accessError {
                    HStack {
                        Text(accessError).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        Spacer()
                        Button("Retry") { Task { await loadContext() } }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                if selectedSection == .factories {
                    if factoriesEnabled { SATFactoryView() }
                } else if selectedSection == .workflows, workflowsEnabled == true {
                    SATWorkflowsView(scope: scope, justCreated: justCreatedWorkflow, canRead: { workflowsEnabled == true }) { selection in
                        selectedWorkflow = selection
                    } onAccessDenied: {
                        revokeWorkflowAccess()
                    }
                    .id(workflowListVersion)
                } else if selectedSection == .workflows {
                    ProgressView("Checking workflow access…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    AgentsAutomationsView(agents: agents, scope: scope, section: selectedSection) { agentId in
                        openAgentDetail(agentId: agentId)
                    } onRequestCreateAutomation: {
                        creatingSection = selectedSection
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if selectedSection != .factories && (selectedSection != .workflows || workflowsEnabled == true) {
                    SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: selectedSection.createTitle) {
                        creatingSection = selectedSection
                    }
                }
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
            .sheet(item: $creatingSection) { section in
                SATAutomationCreateSheet(section: section, agents: agents, scope: scope, workflowsAllowed: { workflowsEnabled }, retryWorkflowAccess: { Task { await loadContext() } }) { job in
                    selectedSection = job.isPulse ? .pulses : .scheduledJobs
                    NotificationCenter.default.post(
                        name: .satAgentsAreaRefresh,
                        object: nil,
                        userInfo: ["area": AgentsAreaMode.automations.rawValue]
                    )
                } onWorkflowCreated: { workflow in
                    justCreatedWorkflow = workflow
                    selectedSection = .workflows
                    workflowListVersion = UUID()
                } onAccessDenied: {
                    revokeWorkflowAccess()
                    creatingSection = nil
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .sheet(item: $selectedWorkflow) { selection in
                Group {
                    if workflowsEnabled == true {
                        SATWorkflowDetailSheet(selection: selection)
                    } else {
                        NavigationStack {
                            ProgressView("Checking workflow access…")
                                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { selectedWorkflow = nil } } }
                        }
                    }
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .task(id: FactoryAccessRequest(scope: scenePhase == .active ? activeFactoryScope : nil,
                                           retry: factoryRetry, gatewayReady: agentStartup?.phase == .ready)) {
                guard scenePhase == .active, let requested = activeFactoryScope else { return }
                let sequence = session.beginFactoryRead()
                do {
                    let allowed: Bool
                    if requested.workspace.preview { allowed = true }
                    else if let api = session.makeTenantAPI() { allowed = try await api.factoryAvailable() }
                    else { throw APIError.invalidURL }
                    guard !Task.isCancelled, requested == activeFactoryScope else { return }
                    session.confirmFactoryAccess(allowed, read: sequence)
                    factoryAccessError = nil
                } catch {
                    guard !Task.isCancelled, requested == activeFactoryScope else { return }
                    if SATFactoryAccess.isDenied(error) {
                        session.confirmFactoryAccess(false, read: sequence)
                        factoryAccessError = nil
                    } else {
                        factoryAccessError = SATFactoryAccess.readFailureMessage(error)
                    }
                }
            }
            .onChange(of: session.factoryAccess.deniedThrough) { _, _ in
                if !session.factoryAccess.allowed, selectedSection == .factories { selectedSection = .pulses }
            }
            .task(id: session.isShowingCachedWorkspace) { await loadContext() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await loadContext() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenCreatePulse)) { _ in
                selectedSection = .pulses
                creatingSection = .pulses
            }
        }
        .satHidesFloatingTabBar(!path.isEmpty)
        .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: path.count)
    }

    private struct FactoryAccessRequest: Equatable {
        let scope: SATFactorySessionScope?
        let retry: Int
        let gatewayReady: Bool
    }

    private func openAgentDetail(agentId: String) {
        if let agent = agents.first(where: { $0.id == agentId }) {
            path.append(agent)
            return
        }
        Task {
            await loadAgents()
            if let agent = agents.first(where: { $0.id == agentId }) {
                path.append(agent)
            }
        }
    }

    @MainActor
    private func loadAgents() async {
        guard scope == SATAutomationWorkspaceScope(session: session) else { return }
        if session.usePreviewData { agents = PreviewData.agents; return }
        guard let api = session.makeTenantAPI(), let loaded = try? await api.fetchAgents(),
              !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
        agents = loaded
    }

    private func revokeWorkflowAccess() {
        workflowsEnabled = false
        if selectedSection == .workflows { selectedSection = .pulses }
        selectedWorkflow = nil
        if creatingSection == .workflows { creatingSection = nil }
    }

    @MainActor
    private func loadContext() async {
        let request = UUID()
        accessRequest = request
        workflowsEnabled = nil
        accessError = nil
        guard scope == SATAutomationWorkspaceScope(session: session) else { return }
        if session.usePreviewData {
            agents = PreviewData.agents
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--sat-preview-workflows-unknown") {
                revokeWorkflowAccess()
                accessError = "Couldn’t check workflow access."
                return
            }
            workflowsEnabled = !ProcessInfo.processInfo.arguments.contains("--sat-preview-workflows-disabled")
            #else
            workflowsEnabled = true
            #endif
            if workflowsEnabled != true { revokeWorkflowAccess() }
            return
        }
        guard let api = session.makeTenantAPI() else {
            revokeWorkflowAccess()
            accessError = "Workspace not connected"
            return
        }
        async let loadedAgents = api.fetchAgents()
        do {
            let response = try await api.fetchPlatformMe(usageDetail: false)
            guard response.ok else { throw APIError.decode }
            guard !Task.isCancelled, accessRequest == request,
                  scope == SATAutomationWorkspaceScope(session: session) else { return }
            workflowsEnabled = response.featureAccess?.workflows == true
            if workflowsEnabled != true { revokeWorkflowAccess() }
        } catch {
            guard !Task.isCancelled, accessRequest == request,
                  scope == SATAutomationWorkspaceScope(session: session) else { return }
            if (error as? APIError)?.statusCode == 403 { revokeWorkflowAccess() }
            // Unknown access disables submission while retaining the presented draft.
            accessError = "Couldn’t check workflow access."
        }
        if let loaded = try? await loadedAgents,
           !Task.isCancelled, accessRequest == request,
           scope == SATAutomationWorkspaceScope(session: session) {
            agents = loaded
        }
    }
}
