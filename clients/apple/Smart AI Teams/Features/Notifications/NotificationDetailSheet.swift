import SwiftUI

struct NotificationDetailSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let notification: SATNotification
    let task: TaskItem?
    let fromAgent: AgentSummary?
    var onMarkRead: () -> Void
    var onOpenTask: (String) -> Void
    var onOpenAgent: (String) -> Void

    private var fromLabel: String {
        let from = notification.from?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if from.isEmpty { return "system" }
        if from == "human" { return "You" }
        return fromAgent?.displayName ?? "@\(from)"
    }

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        agentCard(palette: p)
                        responseCard(palette: p)
                        if let task {
                            taskCard(task, palette: p)
                        } else if let taskId = notification.taskId, !taskId.isEmpty {
                            missingTaskCard(taskId: taskId, palette: p)
                        }
                        actions(palette: p)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    @ViewBuilder
    private func agentCard(palette p: SATThemePalette) -> some View {
        SATCard {
            HStack(spacing: 14) {
                if let agent = fromAgent {
                    SATAgentAvatar(agent: agent, size: .large, content: .emojiOrInitial)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(p.primaryStrong)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("From agent")
                        .font(.satCaption.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                    Text(fromLabel)
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                    if let role = fromAgent?.role, !role.isEmpty {
                        Text(role)
                            .font(.satCaption)
                            .foregroundStyle(p.textMuted)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func responseCard(palette p: SATThemePalette) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Agent message")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(notification.text ?? "")
                    .font(.body)
                    .foregroundStyle(p.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let at = notification.createdAt, !at.isEmpty {
                    Text(SATNotificationFormat.relativeTimestamp(at))
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                }
            }
        }
    }

    @ViewBuilder
    private func taskCard(_ task: TaskItem, palette p: SATThemePalette) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Related task")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(task.title)
                    .font(.satBody.weight(.semibold))
                    .foregroundStyle(p.text)
                if let desc = task.description, !desc.isEmpty {
                    Text(desc)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(3)
                }
                Text(task.id)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
            }
        }
    }

    @ViewBuilder
    private func missingTaskCard(taskId: String, palette p: SATThemePalette) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Related task")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(taskId)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
            }
        }
    }

    @ViewBuilder
    private func actions(palette p: SATThemePalette) -> some View {
        VStack(spacing: 10) {
            if let taskId = notification.taskId, !taskId.isEmpty {
                SATButton(title: "Open task", systemImage: "checklist") {
                    dismiss()
                    onOpenTask(taskId)
                }
            }
            if let from = notification.from,
               from != "human",
               !from.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SATButton(title: "Message @\(from)", systemImage: "bubble.left.fill", kind: .secondary) {
                    dismiss()
                    onOpenAgent(from)
                }
            }
            if notification.isUnread {
                SATButton(title: "Mark as read", systemImage: "checkmark.circle", kind: .ghost) {
                    onMarkRead()
                    dismiss()
                }
            }
        }
    }
}

enum SATNotificationFormat {
    static func relativeTimestamp(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else {
            return iso
        }
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        return rel.localizedString(for: date, relativeTo: Date())
    }
}
