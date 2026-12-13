import SwiftUI

struct ProjectsListView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    @Binding var projects: [ProjectItem]
    var onProjectsChanged: () -> Void
    var onRefresh: () async -> Void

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
