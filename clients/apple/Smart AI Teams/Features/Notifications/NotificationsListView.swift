import SwiftUI

struct NotificationsListView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    var embeddedInSheet = false
    @State private var items: [SATNotification] = []
    @State private var tasks: [TaskItem] = []
    @State private var agents: [AgentSummary] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selected: SATNotification?
    @State private var markingRead = false

    private var unreadCount: Int { items.filter(\.isUnread).count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if embeddedInSheet {
                    HStack {
                        SATTabScreenHeader(title: "Alerts")
                        Button {
                            SATHaptics.light()
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(theme.palette.textMuted)
                                .frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("Close alerts")
                        .padding(.trailing, 12)
                    }
                } else {
                    SATTabScreenHeader(title: "Alerts")
                }

                Group {
                if loading {
                    SATShimmerStack(rows: 5)
                        .padding(.top, 4)
                } else if let error {
                    SATEmptyState(
                        icon: "bell.slash",
                        title: "Alerts unavailable",
                        message: error,
                        actionTitle: "Retry",
                        action: { Task { await load() } }
                    )
                } else if items.isEmpty {
                    SATEmptyState(
                        icon: "bell.badge",
                        title: "All caught up",
                        message: emptyStateMessage
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if unreadCount > 0 {
                                markAllReadBar
                            }
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                Button {
                                    SATHaptics.light()
                                    selected = item
                                } label: {
                                    notificationRow(item)
                                }
                                .buttonStyle(.plain)
                                .satStaggeredAppear(index: min(index, 8))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, embeddedInSheet ? 24 : 0)
                        .satFloatingTabBarContentInset(extra: embeddedInSheet ? 0 : 12)
                    }
                }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
            .padding(.top, embeddedInSheet ? 16 : 0)
            .refreshable { await load() }
            .task {
                await SATPushNotifications.requestAuthorizationIfNeeded()
                await SATPushNotifications.syncRegisteredDevice(with: session)
                await load()
            }
            .onReceive(NotificationCenter.default.publisher(for: .satApnsTokenUpdated)) { _ in
                Task { await SATPushNotifications.syncRegisteredDevice(with: session) }
            }
            .sheet(item: $selected) { item in
                NotificationDetailSheet(
                    notification: item,
                    task: task(for: item),
                    fromAgent: agent(for: item),
                    onMarkRead: { Task { await markRead(item) } },
                    onOpenTask: { taskId in openTask(taskId) },
                    onOpenAgent: { agentId in openAgent(agentId) }
                )
                .satModalEnvironments(session: session, theme: theme)
            }
        }
    }

    private var emptyStateMessage: String {
        if SATPushNotifications.isPushBackendAvailable {
            return "When agents mention @human on a task, those alerts appear here and as push notifications."
        }
        return "When agents mention @human on a task, alerts appear here. Push notifications need APNs on the workspace (in-app alerts work now)."
    }

    @ViewBuilder
    private var markAllReadBar: some View {
        let p = theme.palette
        HStack {
            Text("\(unreadCount) unread")
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(p.textMuted)
            Spacer()
            Button {
                Task { await markAllRead() }
            } label: {
                Text(markingRead ? "Working…" : "Mark all read")
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(p.primaryStrong)
            }
            .disabled(markingRead || unreadCount == 0)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func notificationRow(_ item: SATNotification) -> some View {
        let p = theme.palette
        let taskTitle = task(for: item)?.title
        HStack(alignment: .top, spacing: 12) {
            if item.isUnread {
                Circle()
                    .fill(p.primary)
                    .frame(width: 9, height: 9)
                    .padding(.top, 6)
            } else {
                Color.clear.frame(width: 9, height: 9)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(agentLabel(for: item))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.primaryStrong)
                    Spacer()
                    if let at = item.createdAt {
                        Text(SATNotificationFormat.relativeTimestamp(at))
                            .font(.caption2)
                            .foregroundStyle(p.textMuted)
                    }
                }
                if let taskTitle, !taskTitle.isEmpty {
                    Text(taskTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                }
                Text(previewText(item.text))
                    .font(.subheadline)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted.opacity(0.7))
                .padding(.top, 4)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.surface.opacity(item.isUnread ? 0.98 : 0.88))
                .shadow(color: p.shadowSoft, radius: item.isUnread ? 8 : 4, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(item.isUnread ? p.primary.opacity(0.25) : p.border.opacity(0.3), lineWidth: 1)
        )
    }

    private func previewText(_ raw: String?) -> String {
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "No message text" : text
    }

    private func agentLabel(for item: SATNotification) -> String {
        let from = item.from?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if from.isEmpty { return "system" }
        if from == "human" { return "You" }
        if let agent = agent(for: item) {
            return agent.displayName
        }
        return "@\(from)"
    }

    private func task(for item: SATNotification) -> TaskItem? {
        guard let id = item.taskId, !id.isEmpty else { return nil }
        return tasks.first { $0.id == id }
    }

    private func agent(for item: SATNotification) -> AgentSummary? {
        guard let from = item.from?.trimmingCharacters(in: .whitespacesAndNewlines),
              !from.isEmpty,
              from != "human"
        else { return nil }
        return agents.first { $0.id == from }
    }

    private func openTask(_ taskId: String) {
        SATAppNavigation.setPending(route: .tasks)
        SATAppNavigation.setPendingTaskOpen(taskId: taskId)
        NotificationCenter.default.post(name: .satNavigationPending, object: nil)
        NotificationCenter.default.post(
            name: .satOpenTaskDetail,
            object: nil,
            userInfo: ["taskId": taskId]
        )
    }

    private func openAgent(_ agentId: String) {
        SATAppNavigation.setPending(route: .chat, agentId: agentId)
        NotificationCenter.default.post(name: .satNavigationPending, object: nil)
        NotificationCenter.default.post(
            name: .satOpenAgentChat,
            object: nil,
            userInfo: ["agentId": agentId]
        )
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData {
            items = PreviewData.notifications
            tasks = PreviewData.tasks
            agents = PreviewData.agents
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            async let notificationsR = api.fetchNotifications()
            async let tasksR = api.fetchTasks()
            async let agentsR = api.fetchAgents()
            items = try await notificationsR
            tasks = try await tasksR
            agents = try await agentsR
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func markRead(_ item: SATNotification) async {
        guard item.isUnread else { return }
        if session.usePreviewData {
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                let old = items[idx]
                items[idx] = SATNotification(
                    id: old.id,
                    to: old.to,
                    from: old.from,
                    text: old.text,
                    taskId: old.taskId,
                    commentId: old.commentId,
                    createdAt: old.createdAt,
                    readAt: ISO8601DateFormatter().string(from: Date())
                )
            }
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        markingRead = true
        defer { markingRead = false }
        do {
            try await api.markNotificationsRead(ids: [item.id])
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                items.remove(at: idx)
            }
            SATHaptics.success()
        } catch {
            session.showBanner(UserFacingError.message(for: error), isError: true)
        }
    }

    @MainActor
    private func markAllRead() async {
        let ids = items.filter(\.isUnread).map(\.id)
        guard !ids.isEmpty else { return }
        if session.usePreviewData {
            items = []
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        markingRead = true
        defer { markingRead = false }
        do {
            try await api.markNotificationsRead(ids: ids)
            items.removeAll { $0.isUnread }
            SATHaptics.success()
        } catch {
            session.showBanner(UserFacingError.message(for: error), isError: true)
        }
    }
}
