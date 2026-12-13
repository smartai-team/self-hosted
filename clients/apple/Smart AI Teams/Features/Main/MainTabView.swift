import SwiftUI

struct MainTabView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var agentStartup = SATAgentStartup()
    @Environment(\.satTheme) private var theme
    #if targetEnvironment(macCatalyst)
    @SceneStorage("sat.mac.sidebar.expanded") private var sidebarExpanded = true
    @State private var showSelfHostedWorkspace = false
    @State private var history = MacWorkspaceHistory()
    private var tab: Tab { history.current.tab }
    #else
    @State private var tab: Tab = .dashboard
    #endif
    @State private var accessDiagnosticDidRun = false
    @State private var dashboard = DashboardViewModel()
    @State private var hideFloatingTabBar = false
    @State private var showAlerts = false
    @State private var showArtifacts = false
    @State private var chatCelebrationTick = 0

    /// Order is left-to-right in the tab bar; chat is the center tab.
    enum Tab: String, CaseIterable {
        #if targetEnvironment(macCatalyst)
        case dashboard, chat, tasks, agents, factories, build, artifacts, automations, imagine
        #else
        case dashboard, tasks, chat, agents, automations
        #endif

        var title: String {
            switch self {
            #if targetEnvironment(macCatalyst)
            case .dashboard: "Dashboard"
            case .factories: "Factories"
            case .build: "Build"
            case .artifacts: "Artifacts"
            case .imagine: "Imagine"
            #else
            case .dashboard: "Home"
            #endif
            case .tasks: "Tasks"
            case .agents: "Agents"
            case .chat: "Chat"
            case .automations: "Automations"
            }
        }

        var icon: String {
            switch self {
            #if targetEnvironment(macCatalyst)
            case .factories: "point.3.connected.trianglepath.dotted"
            case .build: "hammer"
            case .artifacts: "square.stack.3d.up"
            case .imagine: "wand.and.stars"
            #endif
            case .dashboard: "sparkles"
            case .tasks: "checklist"
            case .agents: "person.3.fill"
            case .chat: "bubble.left.and.bubble.right.fill"
            case .automations: "bolt.circle.fill"
            }
        }
    }

    private var tabBarInset: CGFloat {
        hideFloatingTabBar ? 0 : SATMainTabChrome.floatingTabBarClearance
    }

    private var tabSelection: Binding<Tab> {
        Binding(
            get: { tab },
            set: { selectTab($0) }
        )
    }

    @ViewBuilder private var workspaceContent: some View {
        #if targetEnvironment(macCatalyst)
        HStack(spacing: 0) {
            workspaceSidebar
            Divider()
            desktopContent
                .environment(history)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #else
        tabContent
        #endif
    }

    var body: some View {
        workspaceContent
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.satAgentStartup, agentStartup)
        .safeAreaInset(edge: .top, spacing: 0) {
            if session.isShowingCachedWorkspace {
                SATWorkspaceSyncNotice(synchronizing: session.isWorkspaceSynchronizing) {
                    Task { await session.refreshActiveSessionIfNeeded() }
                }.padding(.horizontal, 16)
            } else {
                SATAgentStartupNotice(state: agentStartup).padding(.horizontal, 16)
            }
        }
        .task(id: "\(session.activeWorkspace?.id ?? "")-\(scenePhase)-\(agentStartup.retry)-\(session.isShowingCachedWorkspace)") {
            guard scenePhase == .active else { return }
            guard !session.isShowingCachedWorkspace else { return }
            if session.usePreviewData { agentStartup.phase = .ready; return }
            guard let api = session.makeTenantAPI() else { agentStartup.phase = .unavailable; return }
            await agentStartup.observe(api: api)
        }
        .onPreferenceChange(SATMainTabChrome.HideTabBarPreference.self) { hideFloatingTabBar = $0 }
        .background {
            SATBackground()
        }
        #if targetEnvironment(macCatalyst)
        .environment(\.satFloatingTabBarInset, 0)
        #else
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !hideFloatingTabBar {
                SATFloatingTabBar(
                    selection: tabSelection,
                    title: { $0.title },
                    icon: { $0.icon },
                    centerTab: .chat,
                    centerCelebrationTick: chatCelebrationTick
                )
                .padding(.top, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .environment(\.satFloatingTabBarInset, tabBarInset)
        .environment(\.satHideFloatingTabBar, hideFloatingTabBar)
        #endif
        .animation(SATMotion.spring, value: tab)
        .animation(SATMotion.springSnappy, value: hideFloatingTabBar)
        #if DEBUG
        .task {
            guard ProcessInfo.processInfo.arguments.contains("--sat-diagnose-platform-access"), !accessDiagnosticDidRun,
                  !session.usePreviewData, let api = session.makeTenantAPI() else { return }
            accessDiagnosticDidRun = true
            // One explicit diagnostic read in the real signed-in process; APIClient retains sanitized outcomes.
            do { _ = try await api.fetchPlatformMe(usageDetail: false) }
            catch { SATLog.error("One-shot account diagnostic failed code=\(SATAgentProfileDiagnostics.errorCode(error))") }
        }
        #endif
        .onAppear { applyPendingNavigation() }
        .onChange(of: session.isBiometricLocked) { wasLocked, isLocked in
            if wasLocked && !isLocked {
                applyPendingNavigation()
            }
        }
        .task(id: session.activeWorkspace?.id) {
            await dashboard.activate(session: session)
        }
        .onDisappear {
            dashboard.teardown()
        }
        .onReceive(NotificationCenter.default.publisher(for: .satDashboardSilentRefresh)) { _ in
            Task { await dashboard.silentRefresh(session: session) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .satNavigationPending)) { _ in
            applyPendingNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .satOpenAlerts)) { _ in
            showAlerts = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .satOpenArtifactsSheet)) { _ in
            openArtifacts()
        }
        .onReceive(NotificationCenter.default.publisher(for: .satSwitchMainTab)) { note in
            guard let raw = note.userInfo?[SATAppNavigation.tabKey] as? String else { return }
            if raw == SATAppRoute.artifacts.rawValue {
                openArtifacts()
                return
            }
            guard let next = Tab(rawValue: raw) else { return }
            selectTab(next)
        }
        .onReceive(NotificationCenter.default.publisher(for: .satChatRunCompleted)) { _ in
            chatCelebrationTick += 1
        }
        .sheet(isPresented: $showAlerts) {
            NotificationsListView(embeddedInSheet: true)
                .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(isPresented: $showArtifacts) {
            ArtifactsListView()
                .satModalEnvironments(session: session, theme: theme)
        }
    }

    private var tabContent: some View {
        Group {
            switch tab {
            case .dashboard: DashboardView(model: dashboard)
            case .tasks: TasksHubView()
            case .agents: AgentsHubView()
            #if targetEnvironment(macCatalyst)
            case .chat: ChatHubView(desktopSection: .chat)
            case .factories: NavigationStack { SATFactoryView().satWorkspaceNavigationBar() }
            case .build: ChatHubView(desktopSection: .build)
            case .artifacts: NavigationStack { ArtifactsListView() }
            case .imagine: ChatHubView(desktopSection: .imagine)
            #else
            case .chat: ChatHubView()
            #endif
            case .automations: AutomationsHubView()
            }
        }
    }

    #if targetEnvironment(macCatalyst)
    @ViewBuilder private var desktopContent: some View {
        switch history.current {
        case .root: tabContent
        case .chat(let target):
            NavigationStack { ChatThreadView(target: target, retainedComposer: history.draft(for: target), closeInWorkspace: history.back) }
                .id(target)
        case .task(let task, let agents, let projects):
            TaskDetailView(task: task, agents: agents, projects: projects, onUpdate: history.updateTask,
                           onDelete: { history.removeTask(task.id) }, closeInWorkspace: history.back)
                .id(task.id)
        case .artifact(let item):
            NavigationStack { ArtifactViewerView(artifact: item, onClose: history.back) }.id(item.id)
        case .published(let url, let title):
            NavigationStack {
                SATWebPreviewView(title: title, url: url, onClose: history.back)
            }.id(url)
        }
    }

    @AppStorage("sat.mac.factories.position") private var factoryPosition = "agents"

    private var sidebarTabs: [Tab] {
        var tabs = Tab.allCases.filter { $0 != .factories }
        if factoryPosition != "hidden" {
            let index = tabs.firstIndex { $0.rawValue == factoryPosition }
            tabs.insert(.factories, at: index.map { $0 + 1 } ?? 0)
        }
        return tabs
    }

    private var workspaceSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            sidebarControls.padding(.bottom, 8)
            if sidebarExpanded {
                Label(session.activeWorkspace?.displayName ?? "Workspace", systemImage: "square.grid.2x2")
                    .font(.headline)
                    .lineLimit(2)
                    .padding(.bottom, 14)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(sidebarTabs.enumerated()), id: \.element) { index, destination in
                        Button {
                            selectTab(destination)
                        } label: {
                            Group {
                                if sidebarExpanded {
                                    Label(destination.title, systemImage: destination.icon)
                                } else {
                                    Image(systemName: destination.icon)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: sidebarExpanded ? .leading : .center)
                            .padding(10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(tab == destination ? theme.palette.primary.opacity(0.18) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel(destination.title)
                        .accessibilityAddTraits(tab == destination ? .isSelected : [])
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                        .help("\(destination.title) (⌘\(index + 1))")
                    }
                }
            }
            Menu {
                Button("Open self-hosted workspace") { showSelfHostedWorkspace = true }
            } label: {
                Label("Workspaces", systemImage: "server.rack")
                    .labelStyle(.automatic)
            }
            .accessibilityLabel("Workspaces")
            .sheet(isPresented: $showSelfHostedWorkspace) { SATSelfHostedWorkspace() }
            Spacer(minLength: 0)
        }
        .disabled(session.isBiometricLocked)
        .padding(.vertical, 12)
        .padding(.horizontal, sidebarExpanded ? 14 : 4)
        .frame(width: sidebarExpanded ? 195 : 52)
        .background(.regularMaterial)
    }

    private var sidebarControls: some View {
        let layout = sidebarExpanded ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 6))
        return layout {
            Button {
                sidebarExpanded.toggle()
            } label: {
                Image(systemName: "sidebar.left")
            }
            .accessibilityLabel(sidebarExpanded ? "Collapse sidebar" : "Expand sidebar")
            .help(sidebarExpanded ? "Collapse sidebar" : "Expand sidebar")
            .keyboardShortcut("s", modifiers: [.control, .command])

            Button {
                history.back()
            } label: { Image(systemName: "chevron.backward") }
            .disabled(history.previous.isEmpty)
            .accessibilityLabel("Back")
            .help("Back")
            .keyboardShortcut("[", modifiers: .command)

            Button {
                history.forward()
            } label: { Image(systemName: "chevron.forward") }
            .disabled(history.next.isEmpty)
            .accessibilityLabel("Forward")
            .help("Forward")
            .keyboardShortcut("]", modifiers: .command)
        }
        .buttonStyle(.bordered)
        .disabled(session.isBiometricLocked)
    }
    #endif

    private func openArtifacts() {
        #if targetEnvironment(macCatalyst)
        selectTab(.artifacts)
        #else
        showArtifacts = true
        #endif
    }

    private func applyPendingNavigation() {
        guard !session.isBiometricLocked else { return }
        guard let pending = SATAppNavigation.consumePending() else { return }
        switch pending.route {
        case .dashboard:
            selectTab(.dashboard, animated: false)
        case .chat:
            selectTab(.chat, animated: false)
            if let sessionId = SATAppNavigation.peekPendingChatSession() {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .satOpenChatSession,
                        object: nil,
                        userInfo: ["sessionId": sessionId]
                    )
                }
            } else if let agentId = pending.agentId, !agentId.isEmpty {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .satOpenAgentChat,
                        object: nil,
                        userInfo: ["agentId": agentId]
                    )
                }
            }
        case .tasks:
            selectTab(.tasks, animated: false)
            if SATAppNavigation.consumePendingProject() != nil {
                NotificationCenter.default.post(name: .satOpenProjectsTab, object: nil)
            }
            if let taskId = SATAppNavigation.consumePendingTaskOpen() {
                NotificationCenter.default.post(name: .satOpenTaskDetail, object: nil, userInfo: ["taskId": taskId])
            }
            if let title = SATAppNavigation.consumePendingTaskTitleMatch() {
                NotificationCenter.default.post(name: .satOpenTaskByTitle, object: nil, userInfo: ["title": title])
            }
        case .agents:
            selectTab(.agents, animated: false)
            DispatchQueue.main.async {
                guard let agentId = SATAppNavigation.consumePendingAgentDetail() else { return }
                NotificationCenter.default.post(name: .satOpenAgentDetail, object: nil, userInfo: ["agentId": agentId])
            }
        case .artifacts:
            openArtifacts()
        case .alerts:
            showAlerts = true
        case .automations:
            selectTab(.automations, animated: false)
        }
    }

    private func selectTab(_ next: Tab, animated: Bool = true) {
        #if targetEnvironment(macCatalyst)
        let update = { history.open(.root(next)) }
        #else
        guard tab != next else { return }
        let update = { tab = next }
        #endif
        if animated {
            withAnimation(SATMotion.springSnappy, update)
        } else {
            update()
        }
    }
}

extension Notification.Name {
    static let satOpenArtifactsSheet = Notification.Name("sat.openArtifactsSheet")
}
