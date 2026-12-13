import SwiftUI

struct TaskFormSheet: View {
    enum Mode {
        case create(initialDueAt: Date? = nil)
        case edit(TaskItem)

        var title: String {
            switch self {
            case .create: "New task"
            case .edit: "Edit task"
            }
        }
    }

    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    let agents: [AgentSummary]
    var projects: [ProjectItem] = []
    var onSaved: (TaskItem) -> Void

    @State private var taskTitle = ""
    @State private var description = ""
    @State private var status: SATDisplayColumn = .to_do
    @State private var priority: SATTaskPriority = .p2
    @State private var assigneeIds: Set<String> = []
    @State private var selectedProjectId: String?
    @State private var hasDueDate = false
    @State private var dueAt = Date()
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        fieldLabel("Title", palette: p)
                        TextField("What needs to get done?", text: $taskTitle, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(12)
                            .background(fieldBackground(p))

                        fieldLabel("Description", palette: p)
                        TextField("Optional details…", text: $description, axis: .vertical)
                            .lineLimit(3...8)
                            .padding(12)
                            .background(fieldBackground(p))

                        fieldLabel("Status", palette: p)
                        statusPicker

                        fieldLabel("Priority", palette: p)
                        priorityPicker

                        if !agents.isEmpty {
                            fieldLabel("Assignees", palette: p)
                            assigneePicker
                        }

                        if !projects.isEmpty {
                            projectPicker
                        }

                        Toggle("Due date", isOn: $hasDueDate)
                            .font(.satSubheadline)
                            .tint(p.primary)
                        if hasDueDate {
                            DatePicker("Due", selection: $dueAt, displayedComponents: [.date, .hourAndMinute])
                                .datePickerStyle(.graphical)
                                .tint(p.primary)
                        }

                        SATButton(
                            title: mode.title == "New task" ? "Create task" : "Save changes",
                            systemImage: "checkmark.circle.fill",
                            isLoading: working
                        ) {
                            Task { await save() }
                        }
                        .disabled(taskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if let error {
                            Text(error).font(.satFootnote).foregroundStyle(p.danger)
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear(perform: seedFromMode)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    @ViewBuilder
    private var statusPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SATDisplayColumn.allCases) { column in
                    Button {
                        SATHaptics.selection()
                        status = column
                    } label: {
                        SATStatusPill(column: column)
                            .opacity(status == column ? 1 : 0.5)
                            .overlay(
                                Capsule().stroke(status == column ? theme.palette.primary : .clear, lineWidth: 2)
                            )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var priorityPicker: some View {
        let p = theme.palette
        VStack(spacing: 8) {
            ForEach(SATTaskPriority.allCases) { pr in
                Button {
                    SATHaptics.selection()
                    priority = pr
                } label: {
                    HStack {
                        Text(pr.label)
                            .font(.satSubheadline)
                            .foregroundStyle(p.text)
                        Spacer()
                        if priority == pr {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(p.primary)
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                            .fill(priority == pr ? p.primarySoft.opacity(0.65) : p.surfaceMuted.opacity(0.5))
                    )
                }
            }
        }
    }

    private var projectPicker: some View {
        SATPopupSelectField(
            label: "Project",
            placeholder: "No project",
            items: projectMenuItems,
            selection: Binding(
                get: { selectedProjectId ?? "" },
                set: { selectedProjectId = $0.isEmpty ? nil : $0 }
            ),
            searchable: projects.count > 8,
            searchPlaceholder: "Search projects…"
        )
    }

    private var projectMenuItems: [SATPopupMenuItem] {
        let none = SATPopupMenuItem(id: "", title: "No project", systemImage: "tray")
        let sorted = projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let rows = sorted.map { project in
            SATPopupMenuItem(
                id: project.id,
                title: project.name,
                subtitle: project.id,
                colorHex: project.color
            )
        }
        return [none] + rows
    }

    @ViewBuilder
    private var assigneePicker: some View {
        let p = theme.palette
        FlowLayout(spacing: 8) {
            ForEach(agents) { agent in
                let selected = assigneeIds.contains(agent.id)
                Button {
                    SATHaptics.selection()
                    if selected { assigneeIds.remove(agent.id) } else { assigneeIds.insert(agent.id) }
                } label: {
                    HStack(spacing: 6) {
                        SATAgentAvatar(agent: agent, size: .xs, content: .emojiOrInitial)
                        Text(agent.displayName)
                            .font(.satCaption)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .foregroundStyle(selected ? Color.white : p.text)
                    .background(
                        Capsule().fill(selected ? p.primary : p.surfaceMuted.opacity(0.7))
                    )
                }
            }
        }
    }

    private func fieldLabel(_ text: String, palette p: SATThemePalette) -> some View {
        Text(text)
            .font(.satSubheadline)
            .foregroundStyle(p.textMuted)
    }

    private func fieldBackground(_ p: SATThemePalette) -> some View {
        RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
            .fill(p.surfaceMuted.opacity(0.55))
    }

    private func seedFromMode() {
        switch mode {
        case .create(let initialDue):
            if let initialDue {
                hasDueDate = true
                dueAt = initialDue
            }
        case .edit(let task):
            taskTitle = task.title
            description = task.description ?? ""
            status = SATDisplayColumn.column(forStatus: task.status)
            priority = SATTaskPriority(raw: task.priority) ?? .p2
            assigneeIds = Set(task.assigneeIds ?? [])
            selectedProjectId = task.projectId
            if let parsed = SATDateFormat.parseISO(task.dueAt) {
                hasDueDate = true
                dueAt = parsed
            }
        }
    }

    @MainActor
    private func save() async {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiStatus = status.defaultApiStatus
        let assignees = Array(assigneeIds)
        let dueISO = hasDueDate ? SATDateFormat.encodeISO(dueAt) : nil
        let projectId = selectedProjectId

        working = true
        error = nil
        defer { working = false }

        if session.usePreviewData {
            let id: String = {
                if case .edit(let t) = mode { return t.id }
                return "t\(Int.random(in: 1000...9999))"
            }()
            let item = TaskItem(
                id: id,
                title: title,
                status: apiStatus,
                priority: priority.rawValue,
                assigneeIds: assignees,
                description: desc.isEmpty ? nil : desc,
                projectId: projectId,
                dueAt: dueISO,
                createdAt: nil,
                updatedAt: nil
            )
            onSaved(item)
            dismiss()
            SATHaptics.success()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let saved: TaskItem
            switch mode {
            case .create:
                saved = try await api.createTask(
                    title: title,
                    description: desc.isEmpty ? nil : desc,
                    status: apiStatus,
                    priority: priority.rawValue,
                    assigneeIds: assignees,
                    projectId: projectId,
                    dueAt: dueISO
                )
            case .edit(let task):
                saved = try await api.patchTask(
                    id: task.id,
                    patch: TaskPatch(
                        title: title,
                        description: desc.isEmpty ? "" : desc,
                        status: apiStatus,
                        priority: priority.rawValue,
                        assigneeIds: assignees,
                        projectId: projectId,
                        dueAt: dueISO,
                        touchProjectId: true,
                        touchDueAt: true
                    )
                )
            }
            SATHaptics.success()
            onSaved(saved)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

/// Simple wrapping row for assignee chips.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var frames: [CGRect] = []

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: y + rowHeight), frames)
    }
}
