import Foundation

struct TaskPatch: Encodable {
    var title: String?
    var description: String?
    var status: String?
    var priority: String?
    var assigneeIds: [String]?
    var projectId: String?
    var dueAt: String?
    /// When true, `projectId` / `dueAt` are sent (including JSON null to clear).
    var touchProjectId = false
    var touchDueAt = false

    init(
        title: String? = nil,
        description: String? = nil,
        status: String? = nil,
        priority: String? = nil,
        assigneeIds: [String]? = nil,
        projectId: String? = nil,
        dueAt: String? = nil,
        touchProjectId: Bool = false,
        touchDueAt: Bool = false
    ) {
        self.title = title
        self.description = description
        self.status = status
        self.priority = priority
        self.assigneeIds = assigneeIds
        self.projectId = projectId
        self.dueAt = dueAt
        self.touchProjectId = touchProjectId
        self.touchDueAt = touchDueAt
    }

    enum CodingKeys: String, CodingKey {
        case title, description, status, priority, assigneeIds, projectId, dueAt
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(priority, forKey: .priority)
        try c.encodeIfPresent(assigneeIds, forKey: .assigneeIds)
        if touchProjectId {
            if let projectId { try c.encode(projectId, forKey: .projectId) }
            else { try c.encodeNil(forKey: .projectId) }
        }
        if touchDueAt {
            if let dueAt { try c.encode(dueAt, forKey: .dueAt) }
            else { try c.encodeNil(forKey: .dueAt) }
        }
    }
}

enum SATTaskPriority: String, CaseIterable, Identifiable {
    case p0, p1, p2, p3

    var id: String { rawValue }

    var label: String {
        switch self {
        case .p0: "P0 — Urgent"
        case .p1: "P1 — High"
        case .p2: "P2 — Normal"
        case .p3: "P3 — Low"
        }
    }

    init?(raw: String?) {
        guard let raw else { return nil }
        self.init(rawValue: raw)
    }
}
