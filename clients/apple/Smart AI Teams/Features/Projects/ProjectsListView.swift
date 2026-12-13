import SwiftUI

struct ProjectsListView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    @Binding var projects: [ProjectItem]
    var onProjectsChanged: () -> Void
    var onRefresh: () async -> Void

    @State private var teams: [TeamItem] = []
    @State private var showCreate = false
    @State private var editing: ProjectItem?
    @State private var error: String?

    private var sorted: [ProjectItem] {
        projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            if let error {
                Text(error)
                    .font(.satFootnote)
                    .foregroundStyle(p.danger)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            if sorted.isEmpty {
                SATEmptyState(
                    icon: "folder",
                    title: "No projects yet",
                    message: "Group tasks by project and give agents shared context.",
                    actionTitle: "Create project",
                    action: { showCreate = true }
                )
            } else {
                List {
                    ForEach(sorted) { project in
                        Button {
                            editing = project
                        } label: {
                            projectRow(project)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .satFloatingTabBarContentInset(extra: 12)
                .refreshable { await onRefresh() }
            }
        }
        .task(id: session.activeWorkspace?.id) {
            teams = []
            guard !session.usePreviewData, let api = session.makeTenantAPI() else { return }
            let rows = try? await api.fetchTeams()
            if !Task.isCancelled { teams = rows ?? [] }
        }
        .overlay(alignment: .bottomTrailing) {
            SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: "Create project") {
                showCreate = true
            }
        }
        .sheet(isPresented: $showCreate) {
            ProjectFormSheet(mode: .create) { saved in
                upsert(saved)
                onProjectsChanged()
            }
        }
        .sheet(item: $editing) { project in
            ProjectFormSheet(mode: .edit(project)) { saved in
                upsert(saved)
                onProjectsChanged()
            }
        }
    }

    @ViewBuilder
    private func projectRow(_ project: ProjectItem) -> some View {
        let p = theme.palette
        HStack(spacing: 12) {
            SATProjectColorDot(color: project.color)
                .scaleEffect(1.4)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(project.id)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                SATProfileStack(ids: (project.teamIds ?? []).flatMap { id in teams.first { $0.id == id }?.members ?? [] })
                if let prompt = project.prompt, !prompt.isEmpty {
                    Text(prompt)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(2)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted)
        }
        .padding(.vertical, 6)
    }

    private func upsert(_ project: ProjectItem) {
        if let idx = projects.firstIndex(where: { $0.id == project.id }) {
            projects[idx] = project
        } else {
            projects.append(project)
        }
        projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct SATProfileStack: View {
    let ids: [String]
    var body: some View {
        let ordered = ids.reduce(into: [String]()) { if !$0.contains($1) && !$1.isEmpty { $0.append($1) } }
        if !ordered.isEmpty {
            HStack(spacing: -6) {
                ForEach(ordered.prefix(7), id: \.self) { id in
                    SATAgentAvatar(agentId: id, size: .small)
                }
                if ordered.count > 7 { Text("+\(ordered.count - 7)").padding(.leading, 10).font(.caption) }
            }.accessibilityElement(children: .ignore).accessibilityLabel(ordered.joined(separator: ", "))
        }
    }
}
