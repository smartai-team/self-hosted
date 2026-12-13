import SwiftUI

struct SATWorkspaceSearchSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var debouncedQuery = ""
    @State private var collections = SATWorkspaceSearchCollections()
    @State private var collectionsReady = false
    @State private var collectionsLoading = false
    @State private var filesLoading = false
    @State private var error: String?
    @State private var enabledFilters: [SATSearchSectionKey: Bool] = Dictionary(
        uniqueKeysWithValues: SATSearchSectionKey.allCases.map { ($0, true) }
    )
    @FocusState private var focused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var sections: [SATSearchSection] {
        SATWorkspaceSearchLogic.buildSections(
            query: debouncedQuery,
            collections: collections,
            collectionsReady: collectionsReady
        )
    }

    private var filteredSections: [SATSearchSection] {
        sections.filter { enabledFilters[$0.key] != false }
    }

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                VStack(spacing: 0) {
                    searchField(palette: p)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if trimmedQuery.isEmpty {
                                emptyHint(palette: p)
                            } else {
                                filterChips(palette: p)
                                resultsBody(palette: p)
                            }
                            if collectionsLoading || filesLoading {
                                Text(collectionsLoading ? "Loading search index…" : "Searching workspace files…")
                                    .font(.satCaption)
                                    .foregroundStyle(p.textMuted)
                            }
                            if let error {
                                Text(error)
                                    .font(.satCaption)
                                    .foregroundStyle(p.danger)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        SATHaptics.light()
                        dismiss()
                    }
                }
            }
            .onAppear {
                focused = true
                loadIndexIfNeeded()
            }
            .onChange(of: query) { _, newValue in
                scheduleDebounce(newValue)
            }
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func searchField(palette p: SATThemePalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(p.textMuted)
            TextField("Search tasks, agents, chats, projects, files…", text: $query)
                .font(.satBody)
                .foregroundStyle(p.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
            if !query.isEmpty {
                Button {
                    query = ""
                    debouncedQuery = ""
                    collections.files = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(p.textMuted)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surface.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(p.border.opacity(0.4), lineWidth: 1)
                )
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func emptyHint(palette p: SATThemePalette) -> some View {
        Text("Search tasks, agents, chats, projects, and workspace files.")
            .font(.satSubheadline)
            .foregroundStyle(p.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(p.surfaceMuted.opacity(0.35))
            )
    }

    @ViewBuilder
    private func filterChips(palette p: SATThemePalette) -> some View {
        if !sections.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Show")
                    .font(.satCaption2.weight(.bold))
                    .foregroundStyle(p.textMuted)
                    .textCase(.uppercase)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sections) { section in
                            let on = enabledFilters[section.key] != false
                            Button {
                                enabledFilters[section.key] = !on
                            } label: {
                                Text("\(section.title) (\(section.results.count))")
                                    .font(.satCaption.weight(.semibold))
                                    .foregroundStyle(on ? Color.white : p.text)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule().fill(on ? p.primary : p.surfaceMuted.opacity(0.55))
                                    )
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func resultsBody(palette p: SATThemePalette) -> some View {
        if filteredSections.isEmpty, !collectionsLoading, !filesLoading, collectionsReady {
            Text("No matches for “\(debouncedQuery)”.")
                .font(.satSubheadline)
                .foregroundStyle(p.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(p.surfaceMuted.opacity(0.35))
                )
        } else {
            ForEach(filteredSections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    Text(section.title.uppercased())
                        .font(.satCaption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(p.textMuted)
                    ForEach(section.results) { item in
                        Button {
                            select(item)
                        } label: {
                            resultRow(item, palette: p)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func resultRow(_ item: SATSearchResultItem, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.label)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(item.detail)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Text(item.kind.rawValue)
                .font(.satCaption2.weight(.bold))
                .foregroundStyle(p.primaryStrong)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(p.primarySoft.opacity(0.5)))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.surface.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(p.border.opacity(0.35), lineWidth: 1)
        )
    }

    private func scheduleDebounce(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                debouncedQuery = trimmed
                if trimmed.isEmpty {
                    collections.files = []
                    filesLoading = false
                } else {
                    searchFiles(trimmed)
                }
            }
        }
    }

    @MainActor
    private func loadIndexIfNeeded() {
        guard !collectionsReady, !collectionsLoading else { return }
        if session.usePreviewData {
            collections = SATWorkspaceSearchCollections(
                tasks: PreviewData.tasks,
                agents: PreviewData.agents,
                chats: PreviewData.sessions,
                projects: PreviewData.projects,
                files: []
            )
            collectionsReady = true
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            collectionsReady = true
            return
        }
        collectionsLoading = true
        error = nil
        Task {
            do {
                async let tasksR = api.fetchTasks()
                async let agentsR = api.fetchAgents()
                async let chatsR = api.fetchChatSessions()
                async let projectsR = api.fetchProjects()
                let loaded = SATWorkspaceSearchCollections(
                    tasks: try await tasksR,
                    agents: try await agentsR,
                    chats: try await chatsR,
                    projects: try await projectsR,
                    files: []
                )
                await MainActor.run {
                    collections = loaded
                    collectionsReady = true
                    collectionsLoading = false
                }
            } catch let err {
                await MainActor.run {
                    error = UserFacingError.message(for: err)
                    collectionsReady = true
                    collectionsLoading = false
                }
            }
        }
    }

    @MainActor
    private func searchFiles(_ q: String) {
        if session.usePreviewData {
            collections.files = []
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        filesLoading = true
        Task {
            do {
                let entries = try await api.searchWorkspaceFiles(query: q)
                await MainActor.run {
                    collections.files = entries
                    filesLoading = false
                }
            } catch let err {
                await MainActor.run {
                    collections.files = []
                    filesLoading = false
                    error = error ?? UserFacingError.message(for: err)
                }
            }
        }
    }

    @MainActor
    private func select(_ item: SATSearchResultItem) {
        SATHaptics.light()
        dismiss()
        switch item.kind {
        case .agent:
            guard let agentId = item.agentId else { return }
            SATAppNavigation.setPending(route: .agents)
            SATAppNavigation.setPendingAgentDetail(agentId: agentId)
            NotificationCenter.default.post(name: .satNavigationPending, object: nil)
            NotificationCenter.default.post(name: .satOpenAgentDetail, object: nil, userInfo: ["agentId": agentId])
        case .task:
            guard let taskId = item.taskId else { return }
            SATAppNavigation.setPending(route: .tasks)
            SATAppNavigation.setPendingTaskOpen(taskId: taskId)
            NotificationCenter.default.post(name: .satNavigationPending, object: nil)
            NotificationCenter.default.post(name: .satOpenTaskDetail, object: nil, userInfo: ["taskId": taskId])
        case .chat:
            guard let agentId = item.agentId, let sessionId = item.sessionId else { return }
            SATAppNavigation.setPending(route: .chat, agentId: agentId)
            NotificationCenter.default.post(name: .satNavigationPending, object: nil)
            NotificationCenter.default.post(
                name: .satOpenAgentChat,
                object: nil,
                userInfo: ["agentId": agentId, "sessionId": sessionId]
            )
        case .project:
            guard let projectId = item.projectId else { return }
            SATAppNavigation.setPending(route: .tasks)
            SATAppNavigation.setPendingProject(projectId: projectId)
            NotificationCenter.default.post(name: .satNavigationPending, object: nil)
            NotificationCenter.default.post(name: .satOpenProjectsTab, object: nil, userInfo: ["projectId": projectId])
        case .file:
            if let path = item.filePath {
                UIPasteboard.general.string = path
                session.showBanner("Copied file path. Open Files on web Mission Control to browse.", isError: false)
            }
        }
    }
}
