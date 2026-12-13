import SwiftUI

enum TasksAreaMode: String, CaseIterable, Identifiable {
    case board, list, calendar, projects

    var id: String { rawValue }

    var label: String {
        switch self {
        case .board: "Board"
        case .list: "List"
        case .calendar: "Calendar"
        case .projects: "Projects"
        }
    }

    var icon: String {
        switch self {
        case .board: "square.grid.2x2"
        case .list: "list.bullet"
        case .calendar: "calendar"
        case .projects: "folder"
        }
    }

    static var segmentOptions: [SATSegmentOption<TasksAreaMode>] {
        allCases.map { SATSegmentOption($0, title: $0.label, systemImage: $0.icon) }
    }
}

struct TasksHubView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    @State private var mode: TasksAreaMode = .board
    @State private var tasks: [TaskItem] = []
    @State private var agents: [AgentSummary] = []
    @State private var projects: [ProjectItem] = []
    @State private var loading = true
    @State private var error: String?
    #if targetEnvironment(macCatalyst)
    @Environment(MacWorkspaceHistory.self) private var history: MacWorkspaceHistory?
    #endif
    @State private var selectedTask: TaskItem?
    @State private var showCreateTask = false
    @State private var createTaskDueAt: Date?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tasksToolbar

                Group {
                    if loading {
                        SATShimmerStack(rows: 4)
                            .padding(.top, 4)
                    } else if let error {
                        SATEmptyState(
                            icon: "checklist",
                            title: "Tasks unavailable",
                            message: error,
                            actionTitle: "Retry",
                            action: { Task { await reload() } }
                        )
                    } else {
                        content
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .satWorkspaceNavigationBar()
            .animation(SATMotion.spring, value: mode)
            .overlay(alignment: .bottomTrailing) {
                if mode != .projects {
                    createTaskFAB
                }
            }
            .task { await reload() }
            .onChange(of: session.isShowingCachedWorkspace) { wasCached, cached in
                if wasCached && !cached { Task { await reload() } }
            }
            .sheet(isPresented: $showCreateTask) {
                TaskFormSheet(
                    mode: .create(initialDueAt: createTaskDueAt),
                    agents: agents,
                    projects: projects
                ) { created in
                    upsertTask(created)
                }
                .satModalEnvironments(session: session, theme: theme)
            }
            .onAppear { consumePendingSearchNavigation() }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenTaskDetail)) { note in
                openTask(from: note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenTaskByTitle)) { note in
                guard let title = note.userInfo?["title"] as? String else { return }
                openTask(matchingTitle: title)
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenProjectsTab)) { _ in
                withAnimation(SATMotion.spring) { mode = .projects }
            }
            .sheet(item: $selectedTask) { task in
                TaskDetailView(
                    task: task,
                    agents: agents,
                    projects: projects,
                    onUpdate: { upsertTask($0) },
                    onDelete: {
                        tasks.removeAll { $0.id == task.id }
                        selectedTask = nil
                    }
                )
                .satModalEnvironments(session: session, theme: theme)
            }
        }
    }

    private func openTaskItem(_ task: TaskItem) {
        #if targetEnvironment(macCatalyst)
        if let history { history.open(.task(task, agents, projects)); return }
        #endif
        selectedTask = task
    }

    @ViewBuilder
    private var tasksToolbar: some View {
        VStack(alignment: .leading, spacing: 12) {
            SATSegmentedControl(
                options: TasksAreaMode.segmentOptions,
                selection: $mode
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var createTaskFAB: some View {
        SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: "New task") {
            presentCreateTask()
        }
    }

    private func presentCreateTask(dueAt: Date? = nil) {
        createTaskDueAt = dueAt
        showCreateTask = true
    }

    @ViewBuilder
    private var content: some View {
        Group {
            switch mode {
            case .board:
                TasksBoardView(
                    tasks: tasks,
                    agents: agents,
                    projects: projects,
                    onRefresh: { await reload() }
                ) { openTaskItem($0) }
            case .list:
                TasksListView(
                    tasks: tasks,
                    agents: agents,
                    projects: projects,
                    onRefresh: { await reload() }
                ) { openTaskItem($0) }
            case .calendar:
                TasksCalendarView(
                    tasks: tasks,
                    projects: projects,
                    onRefresh: { await reload() },
                    onSelectTask: { task in
                        openTaskItem(task)
                    },
                    onCreateTask: { due in
                        presentCreateTask(dueAt: due)
                    }
                )
            case .projects:
                ProjectsListView(
                    projects: $projects,
                    onProjectsChanged: { Task { await reloadProjectsOnly() } },
                    onRefresh: { await reload() }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(mode)
        .transition(
            .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.98)).combined(with: .offset(x: 12)),
                removal: .opacity.combined(with: .scale(scale: 0.98)).combined(with: .offset(x: -12))
            )
        )
    }

    @MainActor
    private func reload() async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData {
            tasks = PreviewData.tasks
            agents = PreviewData.agents
            projects = PreviewData.projects
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            async let taskList = api.fetchTasks()
            async let agentList = api.fetchAgents()
            async let projectList = api.fetchProjects()
            tasks = try await taskList
            agents = try await agentList
            projects = try await projectList
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func reloadProjectsOnly() async {
        if session.usePreviewData {
            projects = PreviewData.projects
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        projects = (try? await api.fetchProjects()) ?? projects
    }

    private func consumePendingSearchNavigation() {
        if SATAppNavigation.consumePendingProject() != nil {
            mode = .projects
        }
        if let taskId = SATAppNavigation.consumePendingTaskOpen() {
            openTask(taskId: taskId)
        }
        if let title = SATAppNavigation.consumePendingTaskTitleMatch() {
            openTask(matchingTitle: title)
        }
    }

    private func openTask(from note: Notification) {
        guard let taskId = note.userInfo?["taskId"] as? String else { return }
        openTask(taskId: taskId)
    }

    private func openTask(taskId: String) {
        Task { @MainActor in
            if let task = tasks.first(where: { $0.id == taskId }) {
                openTaskItem(task)
                return
            }
            guard let api = session.makeTenantAPI(), !session.usePreviewData else { return }
            do {
                let resp = try await api.fetchTask(id: taskId)
                upsertTask(resp.task)
                openTaskItem(resp.task)
            } catch let err {
                error = UserFacingError.message(for: err)
            }
        }
    }

    private func openTask(matchingTitle title: String) {
        Task { @MainActor in
            if tasks.isEmpty, !session.usePreviewData, let api = session.makeTenantAPI() {
                tasks = (try? await api.fetchTasks()) ?? tasks
            }
            let needle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !needle.isEmpty else { return }
            if let exact = tasks.first(where: { $0.title.lowercased() == needle }) {
                openTaskItem(exact)
                return
            }
            if let fuzzy = tasks.first(where: {
                let candidate = $0.title.lowercased()
                return candidate.contains(needle) || needle.contains(candidate)
            }) {
                openTaskItem(fuzzy)
                return
            }
            withAnimation(SATMotion.spring) { mode = .list }
        }
    }

    private func upsertTask(_ updated: TaskItem) {
        if let idx = tasks.firstIndex(where: { $0.id == updated.id }) {
            withAnimation(SATMotion.spring) { tasks[idx] = updated }
        } else {
            withAnimation(SATMotion.spring) { tasks.insert(updated, at: 0) }
        }
        if selectedTask?.id == updated.id {
            selectedTask = updated
        }
    }
}
