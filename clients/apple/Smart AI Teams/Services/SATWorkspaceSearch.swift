import Foundation

enum SATSearchSectionKey: String, CaseIterable, Identifiable {
    case agents, tasks, files, chats, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: "Agents"
        case .tasks: "Tasks"
        case .files: "Files"
        case .chats: "Chats"
        case .other: "Other"
        }
    }

    static var displayOrder: [SATSearchSectionKey] {
        [.agents, .tasks, .files, .chats, .other]
    }
}

enum SATSearchResultKind: String {
    case agent, task, chat, project, file
}

struct SATSearchResultItem: Identifiable, Hashable {
    let id: String
    let kind: SATSearchResultKind
    let label: String
    let detail: String
    let agentId: String?
    let sessionId: String?
    let taskId: String?
    let projectId: String?
    let filePath: String?
}

struct SATSearchSection: Identifiable {
    let key: SATSearchSectionKey
    let title: String
    let results: [SATSearchResultItem]

    var id: String { key.rawValue }
}

struct SATWorkspaceSearchCollections {
    var tasks: [TaskItem] = []
    var agents: [AgentSummary] = []
    var chats: [ChatSession] = []
    var projects: [ProjectItem] = []
    var files: [WorkspaceSearchEntry] = []
}

enum SATWorkspaceSearchLogic {
    static func tokenize(_ query: String) -> [String] {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
            .prefix(8)
            .map { String($0) }
    }

    static func matches(tokens: [String], fields: String...) -> Bool {
        guard !tokens.isEmpty else { return false }
        let haystack = fields.joined(separator: "\n").lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    static func score(query: String, primary: String, secondary: String = "") -> Int {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let a = primary.lowercased()
        let b = secondary.lowercased()
        var score = 0
        if a == q { score += 120 }
        else if a.hasPrefix(q) { score += 80 }
        else if a.contains(q) { score += 48 }
        if b == q { score += 72 }
        else if b.hasPrefix(q) { score += 36 }
        else if b.contains(q) { score += 18 }
        score -= min(24, (a.count + b.count) / 48)
        return score
    }

    static func buildSections(query: String, collections: SATWorkspaceSearchCollections, collectionsReady: Bool) -> [SATSearchSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokens = tokenize(trimmed)

        let agentResults = rankAgentResults(query: trimmed, tokens: tokens, agents: collections.agents)
        let taskResults = rankTaskResults(query: trimmed, tokens: tokens, tasks: collections.tasks)
        let chatResults = rankChatResults(query: trimmed, tokens: tokens, chats: collections.chats)
        let projectResults = rankProjectResults(query: trimmed, tokens: tokens, projects: collections.projects)
        let fileResults = collectionsReady ? fileResults(from: collections.files) : []

        let byKey: [SATSearchSectionKey: [SATSearchResultItem]] = [
            .agents: agentResults,
            .tasks: taskResults,
            .files: fileResults,
            .chats: chatResults,
            .other: projectResults,
        ]

        return SATSearchSectionKey.displayOrder.compactMap { key in
            guard let results = byKey[key], !results.isEmpty else { return nil }
            return SATSearchSection(key: key, title: key.title, results: results)
        }
    }

    private static func rankAgentResults(query: String, tokens: [String], agents: [AgentSummary]) -> [SATSearchResultItem] {
        var ranked: [(Int, SATSearchResultItem)] = []
        for agent in agents {
            let status = agent.disabled == true ? "disabled" : "active"
            guard matches(tokens: tokens, fields: agent.id, agent.name ?? "", agent.role ?? "", status) else { continue }
            let item = SATSearchResultItem(
                id: "agent:\(agent.id)",
                kind: .agent,
                label: "@\(agent.id)",
                detail: agent.disabled == true ? "Disabled agent" : (agent.role ?? "Agent"),
                agentId: agent.id,
                sessionId: nil,
                taskId: nil,
                projectId: nil,
                filePath: nil
            )
            ranked.append((score(query: query, primary: agent.id, secondary: agent.role ?? ""), item))
        }
        return topResults(from: ranked)
    }

    private static func rankTaskResults(query: String, tokens: [String], tasks: [TaskItem]) -> [SATSearchResultItem] {
        var ranked: [(Int, SATSearchResultItem)] = []
        for task in tasks {
            guard matches(tokens: tokens, fields: task.id, task.title, task.description ?? "", task.projectId ?? "") else { continue }
            let detail = task.projectId.map { "\(task.id) · project:\($0)" } ?? task.id
            let item = SATSearchResultItem(
                id: "task:\(task.id)",
                kind: .task,
                label: task.title,
                detail: detail,
                agentId: nil,
                sessionId: nil,
                taskId: task.id,
                projectId: nil,
                filePath: nil
            )
            ranked.append((score(query: query, primary: task.title, secondary: task.id), item))
        }
        return topResults(from: ranked)
    }

    private static func rankChatResults(query: String, tokens: [String], chats: [ChatSession]) -> [SATSearchResultItem] {
        var ranked: [(Int, SATSearchResultItem)] = []
        for chat in chats {
            let agent = chat.agentId ?? "main"
            guard matches(tokens: tokens, fields: chat.id, chat.displayTitle, agent, chat.lastSnippet ?? "", chat.sessionKey ?? "") else { continue }
            let detail = "@\(agent)\(chat.lastSnippet.map { " · \($0)" } ?? "")"
            let item = SATSearchResultItem(
                id: "chat:\(chat.id)",
                kind: .chat,
                label: chat.displayTitle,
                detail: detail,
                agentId: agent,
                sessionId: chat.id,
                taskId: nil,
                projectId: nil,
                filePath: nil
            )
            ranked.append((score(query: query, primary: chat.displayTitle, secondary: agent), item))
        }
        return topResults(from: ranked)
    }

    private static func rankProjectResults(query: String, tokens: [String], projects: [ProjectItem]) -> [SATSearchResultItem] {
        var ranked: [(Int, SATSearchResultItem)] = []
        for project in projects {
            guard matches(tokens: tokens, fields: project.id, project.name, project.prompt ?? "", project.description ?? "") else { continue }
            let item = SATSearchResultItem(
                id: "project:\(project.id)",
                kind: .project,
                label: project.name,
                detail: project.id,
                agentId: nil,
                sessionId: nil,
                taskId: nil,
                projectId: project.id,
                filePath: nil
            )
            ranked.append((score(query: query, primary: project.name, secondary: project.id), item))
        }
        return topResults(from: ranked)
    }

    private static func fileResults(from files: [WorkspaceSearchEntry]) -> [SATSearchResultItem] {
        files.prefix(5).map { file in
            SATSearchResultItem(
                id: "file:\(file.path)",
                kind: .file,
                label: file.name.isEmpty ? file.path : file.name,
                detail: file.path,
                agentId: nil,
                sessionId: nil,
                taskId: nil,
                projectId: nil,
                filePath: file.path
            )
        }
    }

    private static func topResults(from ranked: [(Int, SATSearchResultItem)]) -> [SATSearchResultItem] {
        ranked
            .sorted { lhs, rhs in
                if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
                return lhs.1.label.localizedCaseInsensitiveCompare(rhs.1.label) == .orderedAscending
            }
            .prefix(5)
            .map(\.1)
    }
}
