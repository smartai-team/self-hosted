import SwiftUI

struct TasksListView: View {
    @Environment(\.satTheme) private var theme

    let tasks: [TaskItem]
    let agents: [AgentSummary]
    let projects: [ProjectItem]
    var onRefresh: () async -> Void
    var onSelectTask: (TaskItem) -> Void

    @State private var groupBy: SATListGroupBy = .status
    @State private var showDoneBeforeToday = false

    private var projectById: [String: ProjectItem] {
        Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
    }

    private var startOfToday: Date {
        Calendar.current.startOfDay(for: Date())
    }

    private var filteredTasks: [TaskItem] {
        guard !showDoneBeforeToday else { return tasks }
        return tasks.filter { task in
            guard task.status == "done" else { return true }
            guard let updated = SATDateFormat.parseISO(task.updatedAt) else { return true }
            return updated >= startOfToday
        }
    }

    private var grouped: [(key: String, tasks: [TaskItem])] {
        let map: [String: [TaskItem]]
        switch groupBy {
        case .status:
            var m = Dictionary(uniqueKeysWithValues: SATDisplayColumn.allCases.map { ($0.rawValue, [TaskItem]()) })
            for t in filteredTasks {
                let key = SATDisplayColumn.column(forStatus: t.status).rawValue
                m[key, default: []].append(t)
            }
            map = m
        case .assignee:
            var m: [String: [TaskItem]] = [:]
            for t in filteredTasks {
                let ids = (t.assigneeIds ?? []).filter { !$0.isEmpty }.sorted()
                let key = ids.isEmpty ? "_unassigned_" : ids.joined(separator: ",")
                m[key, default: []].append(t)
            }
            map = m
        case .project:
            var m: [String: [TaskItem]] = [:]
            for t in filteredTasks {
                let key = (t.projectId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                m[key.isEmpty ? "_no_project_" : key, default: []].append(t)
            }
            map = m
        case .due:
            var m: [String: [TaskItem]] = [:]
            for t in filteredTasks {
                let key: String
                if let due = SATDateFormat.parseISO(t.dueAt) {
                    key = SATDateFormat.dayKey(due)
                } else {
                    key = "No date"
                }
                m[key, default: []].append(t)
            }
            map = m
        }

        let keys: [String] = {
            switch groupBy {
            case .status:
                return SATDisplayColumn.allCases.map(\.rawValue)
            case .due:
                return map.keys.sorted { a, b in
                    if a == "No date" { return false }
                    if b == "No date" { return true }
                    return a < b
                }
            default:
                return map.keys.sorted()
            }
        }()

        return keys.compactMap { key in
            guard let list = map[key], !list.isEmpty else { return nil }
            let sorted = list.sorted { priorityRank($0.priority) < priorityRank($1.priority) }
            return (key, sorted)
        }
    }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SATPopupMenuButton(
                    title: "Group: \(groupBy.label)",
                    systemImage: "line.3.horizontal.decrease.circle",
                    items: SATListGroupBy.allCases.map { g in
                        SATPopupMenuItem(id: g.rawValue, title: g.label, systemImage: "line.3.horizontal")
                    },
                    selection: Binding(
                        get: { groupBy.rawValue },
                        set: { raw in
                            if let match = SATListGroupBy(rawValue: raw) { groupBy = match }
                        }
                    )
                )
                Spacer()
                Toggle("Show older done", isOn: $showDoneBeforeToday)
                    .font(.satCaption2)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .overlay(alignment: .leading) {
                        Text("Older done")
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                            .offset(x: -72)
                    }
            }
            .padding(.horizontal, 16)

            if grouped.isEmpty {
                Text("No tasks match your filters.")
                    .font(.satSubheadline)
                    .foregroundStyle(p.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(grouped, id: \.key) { section in
                        Section {
                            ForEach(section.tasks) { task in
                                Button {
                                    SATHaptics.light()
                                    onSelectTask(task)
                                } label: {
                                    taskRow(task)
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            HStack {
                                Text(groupLabel(section.key))
                                    .font(.satSubheadline.weight(.semibold))
                                Text("\(section.tasks.count)")
                                    .font(.satCaption2)
                                    .foregroundStyle(p.primaryStrong)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .satFloatingTabBarContentInset(extra: 12)
                .refreshable { await onRefresh() }
            }
        }
    }

    private func groupLabel(_ key: String) -> String {
        switch groupBy {
        case .status:
            return SATDisplayColumn.allCases.first { $0.rawValue == key }?.label ?? key
        case .assignee:
            if key == "_unassigned_" { return "Unassigned" }
            return key.split(separator: ",").map { String($0) }.joined(separator: ", ")
        case .project:
            if key == "_no_project_" { return "No project" }
            return projectById[key]?.name ?? key
        case .due:
            if key == "No date" { return "No date" }
            if let d = dateFromDayKey(key) { return SATDateFormat.mediumDate(d) }
            return key
        }
    }

    @ViewBuilder
    private func taskRow(_ task: TaskItem) -> some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SATStatusPill(column: SATDisplayColumn.column(forStatus: task.status))
                Spacer()
                if let pr = SATTaskPriority(raw: task.priority) {
                    Text(pr.rawValue.uppercased())
                        .font(.satCaption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                }
            }
            Text(task.title)
                .font(.satSubheadline)
                .foregroundStyle(p.text)
                .multilineTextAlignment(.leading)
            HStack(spacing: 12) {
                if let pid = task.projectId, let project = projectById[pid] {
                    HStack(spacing: 4) {
                        SATProjectColorDot(color: project.color)
                        Text(project.name)
                    }
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                }
                if let due = SATDateFormat.parseISO(task.dueAt) {
                    Text(SATDateFormat.mediumDate(due))
                        .font(.satCaption2)
                        .foregroundStyle(p.primaryStrong)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func priorityRank(_ priority: String?) -> Int {
        switch priority {
        case "p0": 0
        case "p1": 1
        case "p2": 2
        case "p3": 3
        default: 2
        }
    }

    private func dateFromDayKey(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
