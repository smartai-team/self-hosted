import Foundation

enum CommandCenterWidgetKind: String {
    case businessOverview = "business_overview"
    case publicPresence = "public_presence"
    case salesEngine = "sales_engine"
    case growthEngine = "growth_engine"
    case outreachEngine = "outreach_engine"
    case teamActivity = "team_activity"

    init?(widgetType: HomeWidgetType) {
        switch widgetType {
        case .businessOverview: self = .businessOverview
        case .publicPresence: self = .publicPresence
        case .salesEngine: self = .salesEngine
        case .growthEngine: self = .growthEngine
        case .outreachEngine: self = .outreachEngine
        case .teamActivity: self = .teamActivity
        default: return nil
        }
    }
}

struct CommandCenterMetricRow: Identifiable, Equatable {
    let id: String
    let label: String
    let value: String
}

struct CommandCenterWidgetContent: Equatable {
    let title: String
    let eyebrow: String
    let rows: [CommandCenterMetricRow]
    let needsSetup: Bool
    let setupTitle: String?
    let setupDetail: String?
    let setupSteps: [String]
    let setupCTA: String?
}

enum DashboardCommandCenterLogic {
    static func content(for kind: CommandCenterWidgetKind, summary: CommandCenterSummary?) -> CommandCenterWidgetContent {
        let meta = cardMeta(kind)
        let needsSetup = needsSetup(kind, summary: summary)
        let setup = setupContent(kind, needsSetup: needsSetup)
        let rows = needsSetup ? [] : metricRows(kind, summary: summary)
        return CommandCenterWidgetContent(
            title: meta.title,
            eyebrow: meta.eyebrow,
            rows: rows,
            needsSetup: needsSetup,
            setupTitle: setup.title,
            setupDetail: setup.detail,
            setupSteps: setup.steps,
            setupCTA: setup.cta
        )
    }

    static func currency(_ value: Double?) -> String {
        String(format: "$%.2f", value ?? 0)
    }

    private static func cardMeta(_ kind: CommandCenterWidgetKind) -> (title: String, eyebrow: String) {
        switch kind {
        case .businessOverview: ("Business Overview", "Revenue and approvals")
        case .publicPresence: ("Public Presence", "Sites and artifacts")
        case .salesEngine: ("Sales Engine", "Stripe and products")
        case .growthEngine: ("Growth Engine", "Ads and campaigns")
        case .outreachEngine: ("Outreach Engine", "Email and inboxes")
        case .teamActivity: ("Team Activity", "Tasks, artifacts, data")
        }
    }

    private static func needsSetup(_ kind: CommandCenterWidgetKind, summary: CommandCenterSummary?) -> Bool {
        switch kind {
        case .salesEngine:
            let connected = summary?.sales?.status == "connected" || summary?.sales?.stripeConnected == true
            return !connected
        case .growthEngine:
            return (summary?.growth?.adAccounts ?? 0) <= 0
        case .outreachEngine:
            return String(summary?.outreach?.status ?? "not_configured").trimmingCharacters(in: .whitespacesAndNewlines) == "not_configured"
        default:
            return false
        }
    }

    private static func setupContent(_ kind: CommandCenterWidgetKind, needsSetup: Bool) -> (title: String?, detail: String?, steps: [String], cta: String?) {
        guard needsSetup else { return (nil, nil, [], nil) }
        switch kind {
        case .salesEngine:
            return (
                "Connect Stripe to sell with approval controls",
                "See products, prices, checkout links, and revenue without touching keys.",
                summarySetupSteps(kind) ?? ["Connect Stripe", "Choose account", "Import products", "Approve checkout link"],
                "Connect Stripe"
            )
        case .growthEngine:
            return (
                "Connect ads read-only before agents propose spend",
                "Start with campaign visibility. Launches and budget changes stay owner-approved.",
                ["Connect ad account", "Choose account", "Review campaigns", "Approve launch"],
                "Connect ad accounts"
            )
        case .outreachEngine:
            return (
                "Connect email to send from your domain",
                "Add your provider, domain, and sending identity so agents can draft outreach safely.",
                [],
                "Set up email"
            )
        default:
            return (nil, nil, [], nil)
        }
    }

    private static func summarySetupSteps(_ kind: CommandCenterWidgetKind) -> [String]? {
        nil
    }

    private static func metricRows(_ kind: CommandCenterWidgetKind, summary: CommandCenterSummary?) -> [CommandCenterMetricRow] {
        switch kind {
        case .businessOverview:
            return [
                CommandCenterMetricRow(id: "revenue", label: "Revenue", value: currency(summary?.revenue?.amount)),
                CommandCenterMetricRow(id: "approvals", label: "Approvals", value: DashboardLogic.formatCompactValue(summary?.tasks?.needsApproval)),
                CommandCenterMetricRow(
                    id: "stripe",
                    label: "Stripe",
                    value: summary?.sales?.stripeConnected == true ? "Connected" : "Setup needed"
                ),
            ]
        case .publicPresence:
            return [
                CommandCenterMetricRow(
                    id: "public",
                    label: "Public artifacts",
                    value: DashboardLogic.formatCompactValue(summary?.publicPresence?.publicArtifacts)
                ),
                CommandCenterMetricRow(
                    id: "apps",
                    label: "Hosted apps",
                    value: DashboardLogic.formatCompactValue(summary?.publicPresence?.liveApps)
                ),
                CommandCenterMetricRow(
                    id: "latest",
                    label: "Latest",
                    value: summary?.publicPresence?.recentArtifacts?.first?.title ?? "No public launch yet"
                ),
            ]
        case .salesEngine:
            return [
                CommandCenterMetricRow(id: "products", label: "Products", value: DashboardLogic.formatCompactValue(summary?.sales?.products)),
                CommandCenterMetricRow(id: "checkout", label: "Checkout links", value: DashboardLogic.formatCompactValue(summary?.sales?.checkoutLinks)),
                CommandCenterMetricRow(id: "revenue", label: "Revenue", value: currency(summary?.sales?.revenueUsd)),
            ]
        case .growthEngine:
            return [
                CommandCenterMetricRow(id: "accounts", label: "Ad accounts", value: DashboardLogic.formatCompactValue(summary?.growth?.adAccounts)),
                CommandCenterMetricRow(id: "campaigns", label: "Campaigns", value: DashboardLogic.formatCompactValue(summary?.growth?.campaigns)),
                CommandCenterMetricRow(id: "spend", label: "Spend", value: currency(summary?.growth?.spendUsd)),
            ]
        case .outreachEngine:
            return [
                CommandCenterMetricRow(id: "domain", label: "Domain", value: summary?.outreach?.domain ?? "Not connected"),
                CommandCenterMetricRow(id: "status", label: "Status", value: summary?.outreach?.status ?? "not_configured"),
                CommandCenterMetricRow(
                    id: "sent",
                    label: "Sent / queued",
                    value: "\(summary?.outreach?.sent ?? 0) / \(summary?.outreach?.queued ?? 0)"
                ),
            ]
        case .teamActivity:
            return [
                CommandCenterMetricRow(id: "open", label: "Open tasks", value: DashboardLogic.formatCompactValue(summary?.tasks?.open)),
                CommandCenterMetricRow(id: "artifacts", label: "Artifacts", value: DashboardLogic.formatCompactValue(summary?.team?.artifactCount)),
                CommandCenterMetricRow(id: "db", label: "DB tables", value: DashboardLogic.formatCompactValue(summary?.team?.dbTables)),
            ]
        }
    }
}
