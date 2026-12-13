import SwiftUI

// MARK: - Active agents

struct DashboardActiveAgentsWidget: View {
    @Environment(\.satTheme) private var theme
    @Bindable var model: DashboardViewModel
    let item: HomeLayoutItem
    let actions: DashboardNavigationActions

    private var limit: Int {
        min(10, max(1, item.payload?.limit ?? 5))
    }

    private var agents: [DashboardEnrichedAgent] {
        DashboardLogic.enrichedTopAgents(agents: model.agents, analytics: model.analytics, limit: limit)
    }

    var body: some View {
        DashboardWidgetShell(
            title: item.widgetType.displayTitle,
            subtitle: "Pulse an agent or open chat"
        ) {
            if model.loadingAgents {
                listSkeleton
            } else if agents.isEmpty {
                emptyState
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(agents.enumerated()), id: \.element.id) { index, enriched in
                            agentCard(enriched, index: index)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private func agentCard(_ enriched: DashboardEnrichedAgent, index: Int) -> some View {
        let p = theme.palette
        let agent = enriched.agent
        let isPinging = model.pingingAgentIds.contains(agent.id)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SATAgentAvatar(agent: agent, size: .medium)
                VStack(alignment: .leading, spacing: 2) {
                    Text("@\(agent.id)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Text(agent.role ?? "AI agent")
                        .font(.caption)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Circle()
                    .fill(agent.isOnline ? p.success : p.textMuted.opacity(0.35))
                    .frame(width: 8, height: 8)
            }

            VStack(alignment: .leading, spacing: 4) {
                if let lastSeen = enriched.lastSeenAt, let relative = SATRelativeTime.string(fromISO: lastSeen) {
                    Text("Last seen \(relative)")
                        .font(.caption2)
                        .foregroundStyle(p.textMuted)
                }
                if let requests = enriched.requests, requests > 0 {
                    Text("\(DashboardAnalyticsLogic.formatInteger(requests)) API requests · \(model.dateRange.shortLabel)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                } else if let sessions = agent.sessionsCount, sessions > 0 {
                    Text("\(sessions) chat session\(sessions == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(p.textMuted)
                } else {
                    Text(agent.isOnline ? "Active now" : "Offline")
                        .font(.caption2)
                        .foregroundStyle(p.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                agentIconButton(systemName: "person.crop.circle", label: "Open agent") {
                    actions.onOpenAgent(agent.id)
                }
                agentIconButton(systemName: "bubble.left.fill", label: "Chat with agent") {
                    actions.onChatAgent(agent.id)
                }
                Button {
                    actions.onPingAgent(agent.id)
                } label: {
                    Group {
                        if isPinging {
                            ProgressView()
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                    .foregroundStyle(p.primaryStrong)
                    .frame(width: 34, height: 34)
                    .background(p.surface.opacity(0.92))
                    .clipShape(Circle())
                }
                .buttonStyle(SATPressStyle())
                .disabled(isPinging)
            }
        }
        .padding(14)
        .frame(width: 220)
        .background {
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surfaceMuted.opacity(0.55))
        }
        .overlay {
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(isPinging ? p.primary.opacity(0.45) : p.border.opacity(0.5), lineWidth: isPinging ? 1.5 : 1)
        }
        .satPulse(enabled: isPinging)
    }

    @ViewBuilder
    private func agentIconButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        let p = theme.palette
        Button(action: action) {
            Image(systemName: systemName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(p.primaryStrong)
                .frame(width: 34, height: 34)
                .background(p.surface.opacity(0.92))
                .clipShape(Circle())
        }
        .buttonStyle(SATPressStyle())
        .accessibilityLabel(label)
    }

    private var listSkeleton: some View {
        HStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.7))
                    .frame(width: 220, height: 148)
                    .satShimmer()
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("No agents online yet.")
                .font(.subheadline)
                .foregroundStyle(p.textMuted)
            Button("Open agents") { actions.onOpenAgents() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(p.primaryStrong)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

// MARK: - Recent tasks

struct DashboardRecentTasksWidget: View {
    @Environment(\.satTheme) private var theme
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions

    private var recentTasks: [TaskItem] {
        DashboardLogic.recentTasksForWidget(model.tasks, limit: 5)
    }

    var body: some View {
        DashboardWidgetShell(title: "Recent task activity", subtitle: "Latest updates across your board") {
            if model.loadingTasks {
                listSkeleton
            } else if recentTasks.isEmpty {
                emptyState
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recentTasks.enumerated()), id: \.element.id) { index, task in
                        taskRow(task)
                        if index < recentTasks.count - 1 {
                            Divider()
                                .overlay(theme.palette.border.opacity(0.35))
                                .padding(.leading, 46)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ task: TaskItem) -> some View {
        let p = theme.palette
        let column = SATDisplayColumn.column(forStatus: task.status)
        let justCompleted = model.justCompletedTaskIds.contains(task.id)
        Button {
            SATHaptics.light()
            actions.onOpenTask(task.id)
        } label: {
            HStack(spacing: 12) {
                taskIcon(for: task.status, column: column)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(task.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if justCompleted {
                            Text("Done!")
                                .font(.caption2.weight(.black))
                                .foregroundStyle(p.success)
                        }
                    }
                    Text("\(DashboardLogic.assigneeSummary(for: task)) · \(lastTouchedLabel(for: task))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                SATStatusPill(column: column)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func taskIcon(for status: String?, column: SATDisplayColumn) -> some View {
        let p = theme.palette
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(iconBackground(column, p))
            .frame(width: 34, height: 34)
            .overlay {
                Image(systemName: iconName(for: status))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(iconForeground(column, p))
            }
    }

    private func iconName(for status: String?) -> String {
        switch String(status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) {
        case "done": "checkmark"
        case "in_progress": "clock"
        case "blocked", "cancelled": "exclamationmark"
        default: "line.3.horizontal"
        }
    }

    private func iconBackground(_ column: SATDisplayColumn, _ p: SATThemePalette) -> Color {
        switch column {
        case .done: p.success.opacity(0.15)
        case .blocked: p.danger.opacity(0.12)
        case .in_progress: p.primarySoft
        case .review, .needs_approval: p.primarySoft.opacity(0.85)
        case .to_do: p.surfaceMuted.opacity(0.75)
        }
    }

    private func iconForeground(_ column: SATDisplayColumn, _ p: SATThemePalette) -> Color {
        switch column {
        case .done: p.success
        case .blocked: p.danger
        case .in_progress, .review, .needs_approval: p.primaryStrong
        case .to_do: p.textMuted
        }
    }

    private func lastTouchedLabel(for task: TaskItem) -> String {
        if let relative = SATRelativeTime.string(fromISO: task.updatedAt ?? task.createdAt) {
            return relative
        }
        return "recently"
    }

    private var listSkeleton: some View {
        VStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.75))
                    .frame(height: 52)
                    .satShimmer()
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("No recent tasks yet.")
                .font(.subheadline)
                .foregroundStyle(p.textMuted)
            Button("Open task board") { actions.onOpenTasks() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(p.primaryStrong)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

private extension View {
    @ViewBuilder
    func satPulse(enabled: Bool) -> some View {
        if enabled {
            modifier(SATPulseRingModifier())
        } else {
            self
        }
    }
}

private struct SATPulseRingModifier: ViewModifier {
    @State private var pulse = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(Color(hex: "#818cf8").opacity(pulse ? 0.5 : 0.15), lineWidth: 2)
                    .scaleEffect(pulse ? 1.03 : 1)
                    .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: pulse)
            }
            .onAppear { pulse = true }
    }
}
