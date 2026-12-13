import SwiftUI

struct TasksCalendarView: View {
    @Environment(\.satTheme) private var theme

    let tasks: [TaskItem]
    let projects: [ProjectItem]
    var onRefresh: () async -> Void
    var onSelectTask: (TaskItem) -> Void
    var onCreateTask: (Date?) -> Void

    @State private var anchor = Date()
    @State private var viewMode: CalendarViewMode = .month

    enum CalendarViewMode: String, CaseIterable, Identifiable {
        case month, week

        var id: String { rawValue }
        var label: String { rawValue.capitalized }
    }

    private var projectById: [String: ProjectItem] {
        Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
    }

    private var tasksWithDue: [TaskItem] {
        tasks.filter { SATDateFormat.parseISO($0.dueAt) != nil }
    }

    private func tasks(on day: Date) -> [TaskItem] {
        let key = SATDateFormat.dayKey(day)
        return tasksWithDue.filter {
            guard let due = SATDateFormat.parseISO($0.dueAt) else { return false }
            return SATDateFormat.dayKey(due) == key
        }
    }

    var body: some View {
        let p = theme.palette
        VStack(spacing: 12) {
            HStack {
                Button { shiftAnchor(-1) } label: {
                    Image(systemName: "chevron.left.circle.fill")
                        .font(.title3)
                        .foregroundStyle(p.primary)
                }
                Spacer()
                Text(headerTitle)
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
                Spacer()
                Button { shiftAnchor(1) } label: {
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.title3)
                        .foregroundStyle(p.primary)
                }
            }
            .padding(.horizontal, 16)

            Picker("View", selection: $viewMode) {
                ForEach(CalendarViewMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            if viewMode == .month {
                monthGrid
            } else {
                weekList
            }
        }
        .refreshable { await onRefresh() }
    }

    private var headerTitle: String {
        switch viewMode {
        case .month:
            return anchor.formatted(.dateTime.month(.wide).year())
        case .week:
            let start = startOfWeek(anchor)
            let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
            return "\(SATDateFormat.mediumDate(start)) – \(SATDateFormat.mediumDate(end))"
        }
    }

    @ViewBuilder
    private var monthGrid: some View {
        let p = theme.palette
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let cells = monthCells(for: anchor)

        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(["S", "M", "T", "W", "T", "F", "S"], id: \.self) { label in
                    Text(label)
                        .font(.satCaption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                }
                ForEach(cells, id: \.date) { cell in
                    dayCell(cell)
                }
            }
            .padding(.horizontal, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tasks this month")
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                        .padding(.horizontal, 16)
                    ForEach(monthTasksSorted, id: \.id) { task in
                        calendarTaskRow(task)
                            .padding(.horizontal, 16)
                    }
                }
                .satFloatingTabBarContentInset(extra: 16)
            }
        }
    }

    @ViewBuilder
    private var weekList: some View {
        let p = theme.palette
        let days = weekDays(anchor)
        ScrollView {
            VStack(spacing: 12) {
                ForEach(days, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(dayTitle(day))
                                .font(.satSubheadline.weight(.semibold))
                                .foregroundStyle(p.text)
                            Spacer()
                            Button {
                                onCreateTask(day)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(p.primary)
                            }
                        }
                        let dayTasks = tasks(on: day)
                        if dayTasks.isEmpty {
                            Text("No due tasks")
                                .font(.satCaption)
                                .foregroundStyle(p.textMuted)
                        } else {
                            ForEach(dayTasks) { task in
                                calendarTaskRow(task)
                            }
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                            .fill(p.surfaceMuted.opacity(0.45))
                    )
                }
            }
            .padding(.horizontal, 16)
            .satFloatingTabBarContentInset(extra: 16)
        }
    }

    private var monthTasksSorted: [TaskItem] {
        let start = startOfMonth(anchor)
        let end = endOfMonth(anchor)
        return tasksWithDue
            .filter {
                guard let due = SATDateFormat.parseISO($0.dueAt) else { return false }
                return due >= start && due <= end
            }
            .sorted {
                let da = SATDateFormat.parseISO($0.dueAt) ?? .distantFuture
                let db = SATDateFormat.parseISO($1.dueAt) ?? .distantFuture
                return da < db
            }
    }

    @ViewBuilder
    private func dayCell(_ cell: MonthCell) -> some View {
        let p = theme.palette
        let dayTasks = tasks(on: cell.date)
        let isToday = Calendar.current.isDateInToday(cell.date)
        Button {
            if dayTasks.count == 1, let only = dayTasks.first {
                onSelectTask(only)
            } else if dayTasks.isEmpty {
                onCreateTask(cell.date)
            }
        } label: {
            VStack(spacing: 4) {
                Text("\(Calendar.current.component(.day, from: cell.date))")
                    .font(.satCaption.weight(isToday ? .bold : .regular))
                    .foregroundStyle(cell.isCurrentMonth ? p.text : p.textMuted.opacity(0.6))
                if !dayTasks.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(dayTasks.prefix(3)) { task in
                            Circle()
                                .fill(dotColor(for: task))
                                .frame(width: 5, height: 5)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isToday ? p.primarySoft.opacity(0.55) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                onCreateTask(cell.date)
            }
        )
    }

    @ViewBuilder
    private func calendarTaskRow(_ task: TaskItem) -> some View {
        let p = theme.palette
        Button {
            SATHaptics.light()
            onSelectTask(task)
        } label: {
            HStack(spacing: 10) {
                SATProjectColorDot(color: task.projectId.flatMap { projectById[$0]?.color })
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.satSubheadline)
                        .foregroundStyle(p.text)
                        .multilineTextAlignment(.leading)
                    if let due = SATDateFormat.parseISO(task.dueAt) {
                        Text(SATDateFormat.mediumDateTime(due))
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                    }
                }
                Spacer()
                SATStatusPill(column: SATDisplayColumn.column(forStatus: task.status))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                    .fill(p.surface.opacity(0.92))
            )
        }
        .buttonStyle(SATPressStyle())
    }

    private func dotColor(for task: TaskItem) -> Color {
        if let pid = task.projectId, let hex = projectById[pid]?.color {
            return Color(hex: SATProjectColors.normalizedHex(hex))
        }
        return theme.palette.primary
    }

    private func shiftAnchor(_ delta: Int) {
        let cal = Calendar.current
        switch viewMode {
        case .month:
            anchor = cal.date(byAdding: .month, value: delta, to: anchor) ?? anchor
        case .week:
            anchor = cal.date(byAdding: .day, value: 7 * delta, to: anchor) ?? anchor
        }
    }

    private struct MonthCell: Hashable {
        let date: Date
        let isCurrentMonth: Bool
    }

    private func monthCells(for month: Date) -> [MonthCell] {
        let cal = Calendar.current
        let start = startOfMonth(month)
        let days = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let leading = cal.component(.weekday, from: start) - 1
        var cells: [MonthCell] = []
        if leading > 0 {
            for i in stride(from: leading, to: 0, by: -1) {
                if let d = cal.date(byAdding: .day, value: -i, to: start) {
                    cells.append(MonthCell(date: d, isCurrentMonth: false))
                }
            }
        }
        for d in 0..<days {
            if let date = cal.date(byAdding: .day, value: d, to: start) {
                cells.append(MonthCell(date: date, isCurrentMonth: true))
            }
        }
        while cells.count % 7 != 0 {
            if let last = cells.last?.date, let next = cal.date(byAdding: .day, value: 1, to: last) {
                cells.append(MonthCell(date: next, isCurrentMonth: false))
            } else { break }
        }
        return cells
    }

    private func startOfMonth(_ date: Date) -> Date {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return Calendar.current.date(from: c) ?? date
    }

    private func endOfMonth(_ date: Date) -> Date {
        let start = startOfMonth(date)
        let cal = Calendar.current
        let days = cal.range(of: .day, in: .month, for: date)?.count ?? 30
        return cal.date(byAdding: .day, value: days - 1, to: start) ?? date
    }

    private func startOfWeek(_ date: Date) -> Date {
        let cal = Calendar.current
        let day = cal.component(.weekday, from: date) - 1
        return cal.date(byAdding: .day, value: -day, to: cal.startOfDay(for: date)) ?? date
    }

    private func weekDays(_ anchor: Date) -> [Date] {
        let start = startOfWeek(anchor)
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
    }

    private func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}
