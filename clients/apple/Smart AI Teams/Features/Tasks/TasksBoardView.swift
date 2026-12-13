import SwiftUI

struct TasksBoardView: View {
    @Environment(\.satTheme) private var theme

    let tasks: [TaskItem]
    let agents: [AgentSummary]
    let projects: [ProjectItem]
    var onRefresh: () async -> Void
    var onSelectTask: (TaskItem) -> Void

    @State private var focusedColumn: SATDisplayColumn?

    private var columns: [SATDisplayColumn] {
        SATDisplayColumn.allCases
    }

    private var projectById: [String: ProjectItem] {
        Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
    }

    var body: some View {
        VStack(spacing: 10) {
            columnStrip
            tasksBoard
                .refreshable { await onRefresh() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if focusedColumn == nil {
                focusedColumn = columns.first
            }
        }
    }

    @ViewBuilder
    private var columnStrip: some View {
        let p = theme.palette
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(columns) { col in
                        let active = focusedColumn == col
                        let count = tasks.filter { SATDisplayColumn.column(forStatus: $0.status) == col }.count
                        Button {
                            SATHaptics.selection()
                            withAnimation(SATMotion.spring) {
                                focusedColumn = col
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(col.label)
                                    .font(.satCaption.weight(.semibold))
                                Text("\(count)")
                                    .font(.satCaption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(active ? Color.white.opacity(0.22) : p.primarySoft.opacity(0.55)))
                                    .clipShape(Capsule())
                            }
                            .foregroundStyle(active ? Color.white : p.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(active ? p.primary : p.surfaceMuted.opacity(0.65))
                            )
                            .overlay(
                                Capsule().stroke(p.border.opacity(active ? 0 : 0.35), lineWidth: 1)
                            )
                        }
                        .id(col.id)
                    }
                }
                .padding(.horizontal, 16)
                .background(SATHorizontalScrollConfigurator())
            }
            .frame(height: 44)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .padding(.top, 12)
            .onChange(of: focusedColumn) { _, column in
                guard let column else { return }
                withAnimation(SATMotion.spring) {
                    proxy.scrollTo(column.id, anchor: .center)
                }
            }
        }
    }

    private var tasksBoard: some View {
        GeometryReader { geo in
            let boardHeight = max(geo.size.height, 120)
            let columnWidth = max(geo.size.width - 32, 280)

            TabView(selection: $focusedColumn) {
                ForEach(columns) { col in
                    columnView(col, columnHeight: boardHeight, columnWidth: columnWidth)
                        .tag(col as SATDisplayColumn?)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: geo.size.width, height: boardHeight)
            .onChange(of: focusedColumn) { old, new in
                guard old != new, new != nil else { return }
                SATHaptics.selection()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func columnView(
        _ col: SATDisplayColumn,
        columnHeight: CGFloat,
        columnWidth: CGFloat
    ) -> some View {
        let p = theme.palette
        let items = tasks.filter { SATDisplayColumn.column(forStatus: $0.status) == col }

        VStack(alignment: .leading, spacing: 10) {
            columnHeader(col, count: items.count, palette: p)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    if items.isEmpty {
                        Text("No tasks")
                            .font(.satCaption)
                            .foregroundStyle(p.textMuted)
                            .frame(maxWidth: .infinity, minHeight: 72)
                    } else {
                        ForEach(items) { task in
                            Button {
                                SATHaptics.light()
                                onSelectTask(task)
                            } label: {
                                taskCard(task)
                            }
                            .buttonStyle(SATPressStyle())
                        }
                    }
                }
                .satFloatingTabBarContentInset(extra: 12)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: columnWidth, height: columnHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surfaceMuted.opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(p.border.opacity(0.3), lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func columnHeader(_ col: SATDisplayColumn, count: Int, palette p: SATThemePalette) -> some View {
        HStack {
            Text(col.label)
                .font(.satSubheadline)
                .foregroundStyle(p.textMuted)
            Text("\(count)")
                .font(.satCaption2)
                .foregroundStyle(p.primaryStrong)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(p.primarySoft.opacity(0.8))
                .clipShape(Capsule())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    @ViewBuilder
    private func taskCard(_ task: TaskItem) -> some View {
        let p = theme.palette
        let column = SATDisplayColumn.column(forStatus: task.status)
        VStack(alignment: .leading, spacing: 10) {
            SATStatusPill(column: column)
            Text(task.title)
                .font(.satSubheadline)
                .foregroundStyle(p.text)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            if let pid = task.projectId, let project = projectById[pid] {
                HStack(spacing: 6) {
                    SATProjectColorDot(color: project.color)
                    Text(project.name)
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
            }
            if let due = SATDateFormat.parseISO(task.dueAt) {
                Label(SATDateFormat.mediumDate(due), systemImage: "calendar")
                    .font(.satCaption2)
                    .foregroundStyle(p.primaryStrong)
            }
            if let assignees = task.assigneeIds, !assignees.isEmpty {
                HStack(spacing: -6) {
                    ForEach(assignees.prefix(3), id: \.self) { id in
                        if let agent = agents.first(where: { $0.id == id }) {
                            SATAgentAvatar(agent: agent, size: .xs)
                        } else {
                            SATAgentAvatar(agentId: id, size: .xs)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(theme.palette.surface.opacity(0.95))
                .shadow(color: p.shadowSoft, radius: 8, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(p.border.opacity(0.35), lineWidth: 1)
        )
    }
}

struct SATProjectColorDot: View {
    let color: String?

    var body: some View {
        Circle()
            .fill(Color(hex: SATProjectColors.normalizedHex(color)))
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
    }

}
