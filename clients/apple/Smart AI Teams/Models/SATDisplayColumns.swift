import Foundation

/// Board/list status grouping aligned with web `taskBoardDisplayColumns`.
enum SATDisplayColumn: String, CaseIterable, Identifiable {
    case to_do
    case blocked
    case in_progress
    case review
    case needs_approval
    case done

    var id: String { rawValue }

    var label: String {
        switch self {
        case .to_do: "To Do"
        case .blocked: "Blocked"
        case .in_progress: "In progress"
        case .review: "Needs QA"
        case .needs_approval: "Needs Approval"
        case .done: "Done"
        }
    }

    var apiStatuses: Set<String> {
        switch self {
        case .to_do: ["inbox", "assigned"]
        case .blocked: ["blocked"]
        case .in_progress: ["in_progress"]
        case .review: ["review"]
        case .needs_approval: ["needs_approval"]
        case .done: ["done"]
        }
    }

    /// Default API status when creating or moving a task into this column (matches web `defaultStatus`).
    var defaultApiStatus: String {
        switch self {
        case .to_do: "inbox"
        case .blocked: "blocked"
        case .in_progress: "in_progress"
        case .review: "review"
        case .needs_approval: "needs_approval"
        case .done: "done"
        }
    }

    static func column(forStatus status: String?) -> SATDisplayColumn {
        let raw = String(status ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return SATDisplayColumn.allCases.first { $0.apiStatuses.contains(raw) } ?? .to_do
    }
}

enum SATListGroupBy: String, CaseIterable, Identifiable {
    case status, assignee, project, due

    var id: String { rawValue }

    var label: String {
        switch self {
        case .status: "Status"
        case .assignee: "Assignee"
        case .project: "Project"
        case .due: "Due date"
        }
    }
}
