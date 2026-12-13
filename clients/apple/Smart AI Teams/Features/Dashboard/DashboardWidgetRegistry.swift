import SwiftUI

struct DashboardWidgetView: View {
    let item: HomeLayoutItem
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions
    var landingPageURL: URL?
    var workspaceName: String?

    var body: some View {
        Group {
            switch item.widgetType {
            case .powerOverview:
                DashboardLaunchBriefView(
                    model: model,
                    workspaceName: workspaceName,
                    landingPageURL: landingPageURL,
                    onChatMain: actions.onChatMain,
                    onOpenLanding: actions.onOpenLanding,
                    onBrowseArtifacts: actions.onBrowseArtifacts,
                    onOpenTasks: actions.onOpenTasks,
                    onOpenAgents: actions.onOpenAgents,
                    onOpenTask: actions.onOpenTask,
                    onChatAgent: actions.onChatAgent,
                    onOpenAgent: actions.onOpenAgent,
                    onPingAgent: actions.onPingAgent,
                    onOpenArtifact: actions.onOpenArtifact
                )
            case .link:
                DashboardLinkWidget(item: item) {
                    routeLink(item.payload?.url)
                }
            case .agentsCount:
                DashboardAgentsCountWidget(model: model, actions: actions)
            case .tasks:
                DashboardTasksWidget(model: model, actions: actions)
            case .approvals:
                DashboardApprovalsWidget(model: model, actions: actions)
            case .notifications:
                DashboardNotificationsWidget(model: model, actions: actions)
            case .analytics:
                DashboardAnalyticsMetricWidget(model: model, item: item, actions: actions)
            case .analyticsChart:
                DashboardAnalyticsChartWidget(model: model, item: item)
            case .activeAgents:
                DashboardActiveAgentsWidget(model: model, item: item, actions: actions)
            case .recentTasks:
                DashboardRecentTasksWidget(model: model, actions: actions)
            case .officeView:
                DashboardOfficeWidget(model: model, actions: actions)
            case .commandCenterBrief:
                DashboardAiBriefWidget(item: item, fallbackBrief: model.commandCenter?.brief)
            case .customPrompt:
                DashboardAiBriefWidget(item: item, fallbackBrief: item.payload?.customPrompt ?? model.commandCenter?.brief)
            case .businessOverview:
                if let kind = CommandCenterWidgetKind(widgetType: item.widgetType) {
                    DashboardCommandCenterWidget(model: model, kind: kind, action: actions.onOpenTasks)
                }
            case .publicPresence:
                if let kind = CommandCenterWidgetKind(widgetType: item.widgetType) {
                    DashboardCommandCenterWidget(model: model, kind: kind, action: actions.onBrowseArtifacts)
                }
            case .salesEngine, .growthEngine, .outreachEngine:
                if let kind = CommandCenterWidgetKind(widgetType: item.widgetType) {
                    DashboardCommandCenterWidget(model: model, kind: kind, action: actions.onOpenAgents)
                }
            case .teamActivity:
                if let kind = CommandCenterWidgetKind(widgetType: item.widgetType) {
                    DashboardCommandCenterWidget(model: model, kind: kind, action: actions.onOpenTasks)
                }
            }
        }
    }

    private func routeLink(_ raw: String?) {
        let path = String(raw ?? "/").trimmingCharacters(in: .whitespacesAndNewlines)
        switch path {
        case "/", "/chat": actions.onChatMain()
        case "/tasks": actions.onOpenTasks()
        case "/agents": actions.onOpenAgents()
        case "/artifacts": actions.onBrowseArtifacts()
        case "/alerts", "/notifications": actions.onOpenAlerts()
        default: actions.onOpenRoute(path)
        }
    }
}

struct DashboardWidgetGridView: View {
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions
    var landingPageURL: URL?
    var workspaceName: String?

    private var sections: [DashboardLayoutLogic.GridSection] {
        DashboardLayoutLogic.gridSections(from: model.layoutItems)
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                sectionView(section)
                    .satStaggeredAppear(index: min(index, 10))
                    .padding(.bottom, bottomSpacing(for: section))
            }
        }
    }

    @ViewBuilder
    private func sectionView(_ section: DashboardLayoutLogic.GridSection) -> some View {
        switch section {
        case .kpiRow(let items):
            DashboardKPIRowView(model: model, items: items, actions: actions)
        case .widget(let item):
            DashboardWidgetView(
                item: item,
                model: model,
                actions: actions,
                landingPageURL: landingPageURL,
                workspaceName: workspaceName
            )
        }
    }

    private func bottomSpacing(for section: DashboardLayoutLogic.GridSection) -> CGFloat {
        switch section {
        case .kpiRow(let items):
            CGFloat(max(1, items.map(\.h).max() ?? 1)) * 10
        case .widget(let item):
            DashboardLayoutLogic.bottomSpacing(for: item)
        }
    }
}
