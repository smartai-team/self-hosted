import SwiftUI

// MARK: - Sparkline

struct DashboardSparkline: View {
    let points: [Double]
    let tone: DashboardMetricTone

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let coords = sparklineCoordinates(width: width, height: height)
            ZStack {
                if coords.count >= 2 {
                    sparklineArea(coords: coords, width: width, height: height)
                        .fill(
                            LinearGradient(
                                colors: [strokeColor.opacity(0.28), strokeColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    sparklinePath(coords: coords)
                        .stroke(strokeColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    if let tail = coords.last {
                        Circle()
                            .fill(strokeColor)
                            .frame(width: 5, height: 5)
                            .position(tail)
                    }
                }
            }
        }
        .frame(width: 88, height: 34)
        .accessibilityHidden(true)
    }

    private var strokeColor: Color {
        switch tone {
        case .indigo: Color(hex: "#4f46e5")
        case .emerald: Color(hex: "#059669")
        case .amber: Color(hex: "#d97706")
        case .rose: Color(hex: "#e11d48")
        }
    }

    private func sparklineCoordinates(width: CGFloat, height: CGFloat) -> [CGPoint] {
        guard points.count >= 2 else { return [] }
        let left: CGFloat = 2
        let right: CGFloat = 2
        let top: CGFloat = 3
        let bottom: CGFloat = 2
        let maxVal = max(1, points.max() ?? 1)
        let minVal = points.min() ?? 0
        let range = max(1, maxVal - minVal)
        let chartWidth = width - left - right
        let chartHeight = height - top - bottom
        return points.enumerated().map { index, value in
            let x = left + (CGFloat(index) * chartWidth) / CGFloat(max(1, points.count - 1))
            let y = top + chartHeight - ((CGFloat(value) - CGFloat(minVal)) / CGFloat(range)) * chartHeight
            return CGPoint(x: x, y: y)
        }
    }

    private func sparklinePath(coords: [CGPoint]) -> Path {
        var path = Path()
        for (index, point) in coords.enumerated() {
            if index == 0 { path.move(to: point) }
            else { path.addLine(to: point) }
        }
        return path
    }

    private func sparklineArea(coords: [CGPoint], width: CGFloat, height: CGFloat) -> Path {
        var path = sparklinePath(coords: coords)
        if let last = coords.last, let first = coords.first {
            path.addLine(to: CGPoint(x: last.x, y: height - 2))
            path.addLine(to: CGPoint(x: first.x, y: height - 2))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Metric card

struct DashboardMetricCard: View {
    @Environment(\.satTheme) private var theme
    let label: String
    let value: String
    let subtitle: String
    let tone: DashboardMetricTone
    let trend: DashboardMetricTrend
    let points: [Double]
    var loading = false
    let action: () -> Void

    var body: some View {
        let p = theme.palette
        Button(action: {
            SATHaptics.light()
            action()
        }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(label.uppercased())
                            .font(.caption2.weight(.bold))
                            .tracking(1.05)
                            .foregroundStyle(p.textMuted.opacity(0.85))
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        if loading {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(p.surfaceMuted.opacity(0.8))
                                .frame(width: 72, height: 32)
                                .satShimmer()
                        } else {
                            Text(value)
                                .font(.system(size: 30, weight: .black, design: .rounded))
                                .foregroundStyle(valueColor(p))
                                .minimumScaleFactor(0.65)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if !loading, points.count >= 2 {
                        DashboardSparkline(points: points, tone: tone)
                    }
                }
                HStack(spacing: 8) {
                    trendPill(p)
                    Text(subtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(p.surface.opacity(0.98))
                    .shadow(color: p.shadowSoft, radius: 12, y: 6)
            }
            .overlay {
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [valueColor(p).opacity(0.35), p.border.opacity(0.45)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(SATPressStyle())
    }

    @ViewBuilder
    private func trendPill(_ p: SATThemePalette) -> some View {
        Text(trend.label)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(trendForeground(p))
            .background(trendBackground(p))
            .clipShape(Capsule())
    }

    private func valueColor(_ p: SATThemePalette) -> Color {
        switch tone {
        case .indigo: p.primaryStrong
        case .emerald: p.success
        case .amber: Color(hex: "#d97706")
        case .rose: p.danger
        }
    }

    private func trendForeground(_ p: SATThemePalette) -> Color {
        switch trend.tone {
        case .up: p.success
        case .down: p.danger
        case .neutral: p.textMuted
        }
    }

    private func trendBackground(_ p: SATThemePalette) -> Color {
        switch trend.tone {
        case .up: p.success.opacity(0.14)
        case .down: p.danger.opacity(0.12)
        case .neutral: p.surfaceMuted.opacity(0.85)
        }
    }
}

// MARK: - Typed metric widgets

struct DashboardAgentsCountWidget: View {
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions

    var body: some View {
        let points = DashboardAnalyticsLogic.ensureMiniSeries(
            DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.apiRequests),
            seed: model.activeCount
        )
        DashboardMetricCard(
            label: "Active Agents",
            value: DashboardAnalyticsLogic.formatInteger(model.activeCount),
            subtitle: model.activeCount == 1 ? "agent online" : "agents online",
            tone: .indigo,
            trend: DashboardAnalyticsLogic.computeTrend(points),
            points: points,
            loading: model.loadingAgents,
            action: actions.onOpenAgents
        )
    }
}

struct DashboardTasksWidget: View {
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions

    var body: some View {
        let points = DashboardAnalyticsLogic.ensureMiniSeries(
            DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.tasksCreated),
            seed: model.openCount
        )
        DashboardMetricCard(
            label: "Open Tasks",
            value: DashboardAnalyticsLogic.formatInteger(model.openCount),
            subtitle: "in queue",
            tone: .emerald,
            trend: DashboardAnalyticsLogic.computeTrend(points),
            points: points,
            loading: model.loadingTasks,
            action: actions.onOpenTasks
        )
    }
}

struct DashboardApprovalsWidget: View {
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions

    var body: some View {
        let points = DashboardAnalyticsLogic.ensureMiniSeries(
            DashboardAnalyticsLogic.miniSeriesFromBacklog(model.analytics?.series),
            seed: model.approvalCount
        )
        DashboardMetricCard(
            label: "Approvals",
            value: DashboardAnalyticsLogic.formatInteger(model.approvalCount),
            subtitle: "pending",
            tone: .amber,
            trend: DashboardAnalyticsLogic.computeTrend(points, preferLower: true),
            points: points,
            loading: model.loadingTasks,
            action: actions.onOpenTasks
        )
    }
}

struct DashboardNotificationsWidget: View {
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions

    var body: some View {
        let points = DashboardAnalyticsLogic.ensureMiniSeries(
            DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.comments),
            seed: model.newNotificationCount
        )
        DashboardMetricCard(
            label: "Notifications",
            value: DashboardAnalyticsLogic.formatInteger(model.newNotificationCount),
            subtitle: "unread",
            tone: .rose,
            trend: DashboardAnalyticsLogic.computeTrend(points),
            points: points,
            loading: model.loadingNotifMeta,
            action: actions.onOpenAlerts
        )
    }
}

struct DashboardAnalyticsMetricWidget: View {
    @Bindable var model: DashboardViewModel
    let item: HomeLayoutItem
    let actions: DashboardNavigationActions

    private var metricKey: String {
        item.payload?.metricKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? item.payload!.metricKey!
            : "apiRequests"
    }

    var body: some View {
        let label = item.payload?.label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? item.payload!.label!
            : DashboardAnalyticsLogic.analyticsLabel(for: metricKey)
        let total = DashboardAnalyticsLogic.analyticsTotal(model.analytics, key: metricKey) ?? 0
        let tone = DashboardAnalyticsLogic.toneForAnalyticsMetric(metricKey)
        let points = DashboardAnalyticsLogic.ensureMiniSeries(
            seriesPoints(for: metricKey),
            seed: total
        )
        DashboardMetricCard(
            label: label,
            value: DashboardLogic.formatCompactValue(total),
            subtitle: model.dateRange.shortLabel,
            tone: tone,
            trend: DashboardAnalyticsLogic.computeTrend(points),
            points: points,
            loading: model.loadingAnalytics,
            action: actions.onOpenTasks
        )
    }

    private func seriesPoints(for key: String) -> [Double] {
        switch key {
        case "apiRequests":
            return DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.apiRequests)
        case "tasksCreated":
            return DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.tasksCreated)
        case "tasksCompleted":
            return DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.tasksCompleted)
        case "comments":
            return DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.comments)
        case "tokens":
            return DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.tokens)
        default:
            return DashboardAnalyticsLogic.miniSeries(from: model.analytics?.series, metricKey: \.apiRequests)
        }
    }
}

struct DashboardKPIRowView: View {
    @Bindable var model: DashboardViewModel
    let items: [HomeLayoutItem]
    let actions: DashboardNavigationActions

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(items) { item in
                compactMetric(for: item)
            }
        }
    }

    @ViewBuilder
    private func compactMetric(for item: HomeLayoutItem) -> some View {
        switch item.widgetType {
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
        default:
            EmptyView()
        }
    }
}
