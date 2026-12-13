import Foundation

struct OnboardingWorkstreamStep: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let detail: String?
    let status: String?
    let taskId: String?
    let artifactId: String?
    let agentId: String?
    let startedAt: String?
    let completedAt: String?
}

struct OnboardingWorkstreamState: Codable, Equatable {
    let status: String?
    let startedAt: String?
    let completedAt: String?
    let steps: [OnboardingWorkstreamStep]?
    let artifactId: String?
    let artifactUrl: String?
    let summary: String?
    let error: String?

    var isRunning: Bool { status == "running" }
    var isDone: Bool { status == "done" }
}

struct OnboardingWorkstreamResponse: Decodable {
    let ok: Bool
    let workstream: OnboardingWorkstreamState
}

struct CommandCenterRecentArtifact: Codable, Equatable, Identifiable {
    let id: String
    let title: String?
    let kind: String?
    let url: String?
    let path: String?
    let agentId: String?
    let mimeType: String?
    let visibility: String?
    let status: String?
}

struct CommandCenterPublicPresence: Codable, Equatable {
    let publicArtifacts: Int?
    let liveApps: Int?
    let recentArtifacts: [CommandCenterRecentArtifact]?
}

struct CommandCenterTasks: Codable, Equatable {
    let open: Int?
    let done: Int?
    let needsApproval: Int?
}

struct CommandCenterRevenue: Codable, Equatable {
    let amount: Double?
    let currency: String?
    let stripeConnected: Bool?
}

struct CommandCenterSales: Codable, Equatable {
    let stripeConnected: Bool?
    let accountName: String?
    let accountId: String?
    let status: String?
    let products: Int?
    let prices: Int?
    let checkoutLinks: Int?
    let activeSubscriptions: Int?
    let revenueUsd: Double?
    let setupSteps: [String]?
    let error: String?
}

struct CommandCenterGrowth: Codable, Equatable {
    let adAccounts: Int?
    let campaigns: Int?
    let spendUsd: Double?
    let pendingApprovals: Int?
}

struct CommandCenterOutreach: Codable, Equatable {
    let provider: String?
    let domain: String?
    let status: String?
    let sent: Int?
    let queued: Int?
}

struct CommandCenterTeam: Codable, Equatable {
    let taskCount: Int?
    let artifactCount: Int?
    let dbTables: Int?
}

struct CommandCenterSummary: Codable, Equatable {
    let revenue: CommandCenterRevenue?
    let tasks: CommandCenterTasks?
    let publicPresence: CommandCenterPublicPresence?
    let sales: CommandCenterSales?
    let growth: CommandCenterGrowth?
    let outreach: CommandCenterOutreach?
    let team: CommandCenterTeam?
    let brief: String?

    init(
        revenue: CommandCenterRevenue? = nil,
        tasks: CommandCenterTasks? = nil,
        publicPresence: CommandCenterPublicPresence? = nil,
        sales: CommandCenterSales? = nil,
        growth: CommandCenterGrowth? = nil,
        outreach: CommandCenterOutreach? = nil,
        team: CommandCenterTeam? = nil,
        brief: String? = nil
    ) {
        self.revenue = revenue
        self.tasks = tasks
        self.publicPresence = publicPresence
        self.sales = sales
        self.growth = growth
        self.outreach = outreach
        self.team = team
        self.brief = brief
    }
}

struct CommandCenterSummaryResponse: Decodable {
    let ok: Bool
    let summary: CommandCenterSummary?
}

struct AnalyticsTotals: Codable, Equatable {
    let apiRequests: Int?
    let tasksCreated: Int?
    let tasksCompleted: Int?
    let comments: Int?
    let tokens: Int?

    init(apiRequests: Int? = nil, tasksCreated: Int? = nil, tasksCompleted: Int? = nil, comments: Int? = nil, tokens: Int? = nil) {
        self.apiRequests = apiRequests
        self.tasksCreated = tasksCreated
        self.tasksCompleted = tasksCompleted
        self.comments = comments
        self.tokens = tokens
    }
}

struct AnalyticsSeriesDay: Codable, Equatable {
    let day: String?
    let apiRequests: Int?
    let tasksCreated: Int?
    let tasksCompleted: Int?
    let comments: Int?
    let tokens: Int?
}

struct AnalyticsTopAgent: Codable, Equatable {
    let agentId: String
    let requests: Int?
    let lastSeenAt: String?
}

struct AnalyticsSummaryResponse: Decodable {
    let ok: Bool
    let totals: AnalyticsTotals?
    let series: [AnalyticsSeriesDay]?
    let topAgentsByRequests: [AnalyticsTopAgent]?

    init(ok: Bool, totals: AnalyticsTotals?, series: [AnalyticsSeriesDay]?, topAgentsByRequests: [AnalyticsTopAgent]?) {
        self.ok = ok
        self.totals = totals
        self.series = series
        self.topAgentsByRequests = topAgentsByRequests
    }
}

struct DashboardBriefArtifact: Identifiable, Equatable {
    let id: String
    let title: String
    let kind: String?
    let url: String?
    let path: String?
    let agentId: String
    let mimeType: String?
    let visibility: String?

    var isPublic: Bool { visibility == "public" }
}

struct DashboardTheaterAgent: Identifiable, Equatable {
    let id: String
    let role: String
    let active: Bool
}

// MARK: - Home layout (web parity)

enum HomeWidgetType: String, Codable, CaseIterable {
    case agentsCount = "agents_count"
    case activeAgents = "active_agents"
    case officeView = "office_view"
    case recentTasks = "recent_tasks"
    case commandCenterBrief = "command_center_brief"
    case customPrompt = "custom_prompt"
    case businessOverview = "business_overview"
    case publicPresence = "public_presence"
    case salesEngine = "sales_engine"
    case growthEngine = "growth_engine"
    case outreachEngine = "outreach_engine"
    case teamActivity = "team_activity"
    case tasks
    case approvals
    case notifications
    case link
    case analytics
    case analyticsChart = "analytics_chart"
    case powerOverview = "power_overview"

    var displayTitle: String {
        switch self {
        case .agentsCount: "Team online"
        case .activeAgents: "Active agents"
        case .officeView: "Office view"
        case .recentTasks: "Recent tasks"
        case .commandCenterBrief: "Command brief"
        case .customPrompt: "Custom prompt"
        case .businessOverview: "Business overview"
        case .publicPresence: "Public presence"
        case .salesEngine: "Sales engine"
        case .growthEngine: "Growth engine"
        case .outreachEngine: "Outreach engine"
        case .teamActivity: "Team activity"
        case .tasks: "Active tasks"
        case .approvals: "Approvals"
        case .notifications: "Notifications"
        case .link: "Quick link"
        case .analytics: "Analytics"
        case .analyticsChart: "Activity chart"
        case .powerOverview: "Launch brief"
        }
    }

    static func decode(from raw: String) -> HomeWidgetType {
        HomeWidgetType(rawValue: raw) ?? .link
    }
}

struct HomeLayoutPayload: Codable, Equatable {
    let url: String?
    let label: String?
    let embed: Bool?
    let metricKey: String?
    let range: String?
    let limit: Int?
    let aiWidgetKind: String?
    let agentId: String?
    let model: String?
    let customPrompt: String?
}

struct HomeLayoutItem: Codable, Equatable, Identifiable {
    let i: String
    let x: Int
    let y: Int
    let w: Int
    let h: Int
    let type: String
    let payload: HomeLayoutPayload?

    var id: String { i }

    var widgetType: HomeWidgetType { HomeWidgetType.decode(from: type) }
}

struct HomeDashboardSummary: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let ownerEmail: String?
    let memberEmails: [String]?
    let canManage: Bool?

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Dashboard" : trimmed
    }
}

struct HomeDashboardsResponse: Decodable {
    let ok: Bool
    let dashboards: [HomeDashboardSummary]?
    let defaultDashboardId: String?
    let requesterEmail: String?
}

struct HomeLayoutResponse: Decodable {
    let ok: Bool
    let dashboard: HomeDashboardSummary?
    let layout: [HomeLayoutItem]?
    let layoutVersion: Int?
    let updatedAt: String?
}

struct NotificationsMetaResponse: Decodable {
    let ok: Bool
    let unread: Int?
    let newSince: Int?
}

enum DashboardDateRange: String, CaseIterable, Identifiable {
    case d7 = "7d"
    case d30 = "30d"
    case d90 = "90d"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .d7: "7 days"
        case .d30: "30 days"
        case .d90: "90 days"
        }
    }

    var shortLabel: String {
        switch self {
        case .d7: "7d"
        case .d30: "30d"
        case .d90: "90d"
        }
    }
}

struct DashboardAiWidgetConfig: Codable, Equatable {
    let kind: String?
    let agentId: String?
    let model: String?
    let intervalId: String?
    let scheduleExpr: String?
    let scheduleTz: String?
    let customPrompt: String?
    let label: String?
}

struct DashboardAiWidgetRuntime: Codable, Equatable {
    let widgetInstanceId: String?
    let config: DashboardAiWidgetConfig?
    let content: String?
    let running: Bool?
    let lastRunAt: String?
    let lastFinishedAt: String?
    let lastOutcome: String?
    let lastError: String?
    let updatedAt: String?
}

struct DashboardAiWidgetResponse: Decodable {
    let ok: Bool
    let widget: DashboardAiWidgetRuntime?
}

struct RunningPulseEntry: Decodable, Equatable {
    let jobId: String?
    let agentId: String?
}

struct RunningPulsesResponse: Decodable {
    let ok: Bool
    let running: [RunningPulseEntry]?
}

struct OfficeArchetypesResponse: Decodable {
    let ok: Bool
    let overrides: [String: String]?
}
