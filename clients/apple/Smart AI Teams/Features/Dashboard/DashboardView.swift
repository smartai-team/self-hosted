import SwiftUI

struct DashboardView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Bindable var model: DashboardViewModel
    @State private var selectedArtifact: ArtifactItem?
    @State private var landingPreview: LandingPreview?

    private struct LandingPreview: Identifiable {
        let id = UUID()
        let title: String
        let url: URL
    }

    var body: some View {
        NavigationStack {
            dashboardContent
                .satWorkspaceNavigationBar()
        }
    }

    private var dashboardContent: some View {
        VStack(spacing: 0) {
            DashboardHeaderView(model: model) { dashboardId in
                Task { await model.selectDashboard(dashboardId, session: session) }
            }

            Group {
                if isInitialLoading {
                    SATShimmerStack(rows: 6).padding(.top, 4)
                } else if let error = model.error, model.tasks.isEmpty, model.agents.isEmpty {
                    SATEmptyState(
                        icon: "square.grid.2x2",
                        title: "Dashboard unavailable",
                        message: error,
                        actionTitle: "Retry",
                        action: { Task { await model.refresh(session: session) } }
                    )
                } else {
                    ScrollView {
                        DashboardWidgetGridView(
                            model: model,
                            actions: navigationActions,
                            landingPageURL: resolvedLandingPageURL,
                            workspaceName: session.activeWorkspace?.displayName
                        )
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .satFloatingTabBarContentInset(extra: 12)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .refreshable { await model.refresh(session: session) }
        .onChange(of: session.isShowingCachedWorkspace) { wasCached, cached in
            if wasCached && !cached { Task { await model.refresh(session: session) } }
        }
        .onChange(of: model.dateRange) { _, _ in
            Task { await model.reloadAnalytics(session: session) }
        }
        .overlay(alignment: .bottom) {
            if let pingNote = model.pingNote {
                Text(pingNote)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: theme.palette.shadowSoft, radius: 12, y: 6)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(SATMotion.spring, value: model.pingNote)
        .fullScreenCover(item: $selectedArtifact) { artifact in
            NavigationStack {
                ArtifactViewerView(artifact: artifact, onClose: { selectedArtifact = nil })
            }
        }
        .fullScreenCover(item: $landingPreview) { preview in
            NavigationStack {
                SATWebPreviewView(title: preview.title, url: preview.url, onClose: { landingPreview = nil })
            }
        }
    }

    private var isInitialLoading: Bool {
        model.loadingLayout && model.layoutItems.isEmpty
            || (model.loadingTasks && model.loadingAgents && model.tasks.isEmpty && model.agents.isEmpty)
    }

    private var navigationActions: DashboardNavigationActions {
        DashboardNavigationActions(
            onChatMain: { openChat(agentId: "main") },
            onOpenLanding: { url in landingPreview = LandingPreview(title: "Landing page", url: url) },
            onBrowseArtifacts: { NotificationCenter.default.post(name: .satOpenArtifactsSheet, object: nil) },
            onOpenTasks: { switchTab(.tasks) },
            onOpenAgents: { switchTab(.agents) },
            onOpenTask: { openTask($0) },
            onChatAgent: { openChat(agentId: $0) },
            onOpenAgent: { openAgent($0) },
            onPingAgent: { agentId in Task { await model.pingAgent(agentId, session: session) } },
            onOpenArtifact: { selectedArtifact = DashboardLogic.briefArtifactAsItem($0) },
            onOpenAlerts: { NotificationCenter.default.post(name: .satOpenAlerts, object: nil) },
            onOpenRoute: { _ in }
        )
    }

    private var resolvedLandingPageURL: URL? {
        guard let raw = model.workstream?.artifactUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("http") { return URL(string: raw) }
        guard let base = session.tenantBaseURL else { return nil }
        return URL(string: raw, relativeTo: base)?.absoluteURL
    }

    private func switchTab(_ tab: MainTabView.Tab) {
        NotificationCenter.default.post(
            name: .satSwitchMainTab,
            object: nil,
            userInfo: [SATAppNavigation.tabKey: tab.rawValue]
        )
    }

    private func openChat(agentId: String) {
        switchTab(.chat)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NotificationCenter.default.post(
                name: .satOpenAgentChat,
                object: nil,
                userInfo: ["agentId": agentId]
            )
        }
    }

    private func openTask(_ taskId: String) {
        SATAppNavigation.setPendingTaskOpen(taskId: taskId)
        switchTab(.tasks)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NotificationCenter.default.post(name: .satOpenTaskDetail, object: nil, userInfo: ["taskId": taskId])
        }
    }

    private func openAgent(_ agentId: String) {
        SATAppNavigation.setPendingAgentDetail(agentId: agentId)
        switchTab(.agents)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NotificationCenter.default.post(name: .satOpenAgentDetail, object: nil, userInfo: ["agentId": agentId])
        }
    }
}
