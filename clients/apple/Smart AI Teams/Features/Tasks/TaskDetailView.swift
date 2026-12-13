import SwiftUI

struct TaskDetailView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State var task: TaskItem
    let agents: [AgentSummary]
    var projects: [ProjectItem] = []
    var onUpdate: (TaskItem) -> Void
    var onDelete: () -> Void
    var closeInWorkspace: (() -> Void)? = nil

    private var projectById: [String: ProjectItem] {
        Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
    }

    private var sortedComments: [TaskComment] {
        guard let comments = detail?.comments else { return [] }
        return comments.sorted { lhs, rhs in
            let left = SATDateFormat.parseISO(lhs.createdAt)?.timeIntervalSince1970 ?? 0
            let right = SATDateFormat.parseISO(rhs.createdAt)?.timeIntervalSince1970 ?? 0
            if left != right { return left > right }
            return lhs.id > rhs.id
        }
    }

    @State private var detail: TaskDetailResponse?
    @State private var comment = ""
    @State private var working = false
    @State private var error: String?
    @State private var showEdit = false
    @State private var showDeleteConfirm = false

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        SATCard {
                            VStack(alignment: .leading, spacing: 12) {
                                SATStatusPill(column: SATDisplayColumn.column(forStatus: task.status))
                                Text(task.title)
                                    .font(.satTitle3)
                                    .foregroundStyle(p.text)
                                if let desc = task.description, !desc.isEmpty {
                                    Text(desc)
                                        .font(.satBody)
                                        .foregroundStyle(p.textMuted)
                                }
                                if let pr = SATTaskPriority(raw: task.priority) {
                                    Text(pr.label)
                                        .font(.satCaption)
                                        .foregroundStyle(p.primaryStrong)
                                }
                                if let pid = task.projectId, let project = projectById[pid] {
                                    HStack(spacing: 6) {
                                        SATProjectColorDot(color: project.color)
                                        Text(project.name)
                                            .font(.satCaption)
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                                if let due = SATDateFormat.parseISO(task.dueAt) {
                                    Label(SATDateFormat.mediumDateTime(due), systemImage: "calendar")
                                        .font(.satCaption)
                                        .foregroundStyle(p.primaryStrong)
                                }
                                statusPicker
                                if !(task.assigneeIds ?? []).isEmpty {
                                    SATButton(title: "Ping assigned agents", systemImage: "bolt.fill", kind: .accent, isLoading: working) {
                                        Task { await pingAssignees() }
                                    }
                                }
                            }
                        }

                        if !sortedComments.isEmpty {
                            Text("Comments")
                                .font(.satHeadline)
                                .foregroundStyle(p.text)
                            ForEach(sortedComments) { c in
                                SATCard(padding: 12) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text(c.author ?? "human")
                                                .font(.satCaption.weight(.semibold))
                                                .foregroundStyle(p.primaryStrong)
                                            Spacer(minLength: 0)
                                            if let created = SATDateFormat.parseISO(c.createdAt) {
                                                Text(SATDateFormat.mediumDateTime(created))
                                                    .font(.satCaption2)
                                                    .foregroundStyle(p.textMuted)
                                            }
                                        }
                                        Text(c.content)
                                            .font(.satSubheadline)
                                            .foregroundStyle(p.text)
                                    }
                                }
                            }
                        }

                        SATCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Add comment")
                                    .font(.satSubheadline)
                                    .foregroundStyle(p.text)
                                TextField("Write a note…", text: $comment, axis: .vertical)
                                    .lineLimit(3...6)
                                SATButton(title: "Post", systemImage: "paperplane.fill", isLoading: working) {
                                    Task { await postComment() }
                                }
                            }
                        }

                        if let error {
                            Text(error).font(.satFootnote).foregroundStyle(p.danger)
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { if let closeInWorkspace { closeInWorkspace() } else { dismiss() } }
                }
                ToolbarItem(placement: .primaryAction) {
                    SATPopupIconMenu(accessibilityLabel: "Task actions", items: [
                        SATPopupActionItem(id: "edit", title: "Edit task", systemImage: "pencil") {
                            showEdit = true
                        },
                        SATPopupActionItem(id: "delete", title: "Delete task", systemImage: "trash", isDestructive: true) {
                            showDeleteConfirm = true
                        },
                    ]) {
                        Image(systemName: "ellipsis.circle")
                            .font(.body.weight(.semibold))
                    }
                }
            }
            .task { await loadDetail() }
            .sheet(isPresented: $showEdit) {
                TaskFormSheet(mode: .edit(task), agents: agents, projects: projects) { updated in
                    task = updated
                    onUpdate(updated)
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .satPopupAlert(
                isPresented: $showDeleteConfirm,
                title: "Delete this task?",
                message: "“\(task.title)” will be removed from the board.",
                actions: [
                    SATPopupAlertAction(title: "Delete", role: .destructive) {
                        Task { await deleteTask() }
                    },
                    SATPopupAlertAction(title: "Cancel", role: .cancel) {},
                ]
            )
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    @ViewBuilder
    private var statusPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SATDisplayColumn.allCases) { column in
                    let selected = SATDisplayColumn.column(forStatus: task.status) == column
                    Button {
                        SATHaptics.selection()
                        Task { await updateStatus(column) }
                    } label: {
                        SATStatusPill(column: column)
                            .opacity(selected ? 1 : 0.55)
                            .overlay(
                                Capsule()
                                    .stroke(selected ? theme.palette.primary : Color.clear, lineWidth: 2)
                            )
                    }
                }
            }
        }
    }

    @MainActor
    private func loadDetail() async {
        if session.usePreviewData {
            let now = Date()
            let earlier = Calendar.current.date(byAdding: .hour, value: -5, to: now) ?? now
            detail = TaskDetailResponse(
                ok: true,
                task: task,
                comments: [
                    TaskComment(
                        id: "c_preview_new",
                        taskId: task.id,
                        author: "main",
                        content: "Pushed the latest auth changes — ready for review.",
                        createdAt: SATDateFormat.encodeISO(now)
                    ),
                    TaskComment(
                        id: "c_preview_old",
                        taskId: task.id,
                        author: "human",
                        content: "Can you wire mobile auth + workspace launch next?",
                        createdAt: SATDateFormat.encodeISO(earlier)
                    ),
                ]
            )
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        do {
            detail = try await api.fetchTask(id: task.id)
        } catch let err {
            self.error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func updateStatus(_ column: SATDisplayColumn) async {
        let apiStatus = column.defaultApiStatus
        if session.usePreviewData {
            task.status = apiStatus
            onUpdate(task)
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            let updated = try await api.patchTask(id: task.id, patch: TaskPatch(status: apiStatus))
            task = updated
            onUpdate(updated)
            SATHaptics.success()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func pingAssignees() async {
        if session.usePreviewData { return }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            try await api.pingTaskAssignees(taskId: task.id)
            SATHaptics.success()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func postComment() async {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if session.usePreviewData {
            comment = ""
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            try await api.addComment(taskId: task.id, content: text)
            comment = ""
            await loadDetail()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func deleteTask() async {
        if session.usePreviewData {
            onDelete()
            if closeInWorkspace == nil { dismiss() }
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            try await api.deleteTask(id: task.id)
            SATHaptics.success()
            onDelete()
            if closeInWorkspace == nil { dismiss() }
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}
