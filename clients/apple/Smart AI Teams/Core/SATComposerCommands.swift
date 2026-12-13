import Foundation

enum SATComposerCommandKind: String, Equatable {
    case agent
    case skill
    case project
}

struct SATComposerCommandOption: Identifiable, Equatable {
    let key: String
    let kind: SATComposerCommandKind
    let token: String
    let meta: String?

    var id: String { key }

    var trigger: String {
        switch kind {
        case .agent: "@"
        case .skill: "/"
        case .project: "//"
        }
    }
}

struct SATComposerCommandMatch: Equatable {
    let kind: SATComposerCommandKind
    let start: Int
    let query: String
}

enum SATComposerCommands {
    private static let agentPattern = try! NSRegularExpression(pattern: "(^|\\s)@([a-z0-9-]*)$", options: [.caseInsensitive])
    private static let skillPattern = try! NSRegularExpression(pattern: "(^|\\s)/([a-z0-9/_-]*)$", options: [.caseInsensitive])
    private static let projectPattern = try! NSRegularExpression(pattern: "(^|\\s)//([a-z0-9_-]*)$", options: [.caseInsensitive])

    static func buildSkillCommandToken(_ value: String) -> String {
        var token = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while token.hasPrefix("/") { token.removeFirst() }
        token = token
            .replacingOccurrences(of: "\\s+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "[^a-zA-Z0-9/_-]+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-/"))
        return token.lowercased()
    }

    static func findCommandAtCaret(draft: String, caret: Int) -> SATComposerCommandMatch? {
        let at = min(max(0, caret), draft.count)
        let head = String(draft.prefix(at))

        let agent = match(head, regex: agentPattern, triggerLength: 1)
        let skill = match(head, regex: skillPattern, triggerLength: 1)
        let project = match(head, regex: projectPattern, triggerLength: 2)

        let best = max(agent?.start ?? -1, skill?.start ?? -1, project?.start ?? -1)
        if best < 0 { return nil }

        if best == project?.start, let project {
            return SATComposerCommandMatch(kind: .project, start: project.start, query: project.query)
        }
        if best == skill?.start, let skill {
            return SATComposerCommandMatch(kind: .skill, start: skill.start, query: skill.query)
        }
        if best == agent?.start, let agent {
            return SATComposerCommandMatch(kind: .agent, start: agent.start, query: agent.query)
        }
        return nil
    }

    static func agentOptions(agentIds: [String]) -> [SATComposerCommandOption] {
        agentIds
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { SATComposerCommandOption(key: "agent:\($0)", kind: .agent, token: $0, meta: nil) }
    }

    static func projectOptions(projects: [ProjectItem], teams: [TeamItem]) -> [SATComposerCommandOption] {
        let teamNameById = Dictionary(uniqueKeysWithValues: teams.map { ($0.id, $0.displayName) })
        return projects.map { project in
            let teamNames = (project.teamIds ?? [])
                .compactMap { teamNameById[$0] ?? $0 }
                .filter { !$0.isEmpty }
            var metaParts: [String] = []
            if project.name != project.id { metaParts.append(project.name) }
            if !teamNames.isEmpty { metaParts.append("teams: \(teamNames.joined(separator: ", "))") }
            return SATComposerCommandOption(
                key: "project:\(project.id)",
                kind: .project,
                token: project.id,
                meta: metaParts.isEmpty ? nil : metaParts.joined(separator: " | ")
            )
        }
    }

    static func skillOptions(scopedAgentIds: [String], skillsByAgent: [String: [String]]) -> [SATComposerCommandOption] {
        var byToken: [String: (label: String, agentIds: Set<String>)] = [:]
        for agentId in scopedAgentIds {
            for skillName in skillsByAgent[agentId] ?? [] {
                let label = skillName.trimmingCharacters(in: .whitespacesAndNewlines)
                let token = buildSkillCommandToken(label)
                guard !label.isEmpty, !token.isEmpty else { continue }
                if var existing = byToken[token] {
                    existing.agentIds.insert(agentId)
                    byToken[token] = existing
                } else {
                    byToken[token] = (label: label, agentIds: [agentId])
                }
            }
        }

        var out: [SATComposerCommandOption] = [
            SATComposerCommandOption(key: "skill:goal", kind: .skill, token: "goal", meta: "always available"),
            SATComposerCommandOption(key: "skill:create-skill", kind: .skill, token: "create-skill", meta: "always available"),
            SATComposerCommandOption(key: "skill:create-artifact", kind: .skill, token: "create-artifact", meta: "always available"),
            SATComposerCommandOption(key: "skill:create-task", kind: .skill, token: "create-task", meta: "always available"),
            SATComposerCommandOption(key: "skill:create-agent", kind: .skill, token: "create-agent", meta: "hire under you"),
        ]
        let reservedTokens = Set(out.map(\.token))

        for (token, info) in byToken.sorted(by: { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }) {
            if reservedTokens.contains(token) { continue }
            var metaParts: [String] = []
            if info.label != token { metaParts.append(info.label) }
            let owners = info.agentIds.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            if !owners.isEmpty { metaParts.append("for \(owners.joined(separator: ", "))") }
            out.append(
                SATComposerCommandOption(
                    key: "skill:\(token)",
                    kind: .skill,
                    token: token,
                    meta: metaParts.isEmpty ? nil : metaParts.joined(separator: " | ")
                )
            )
        }
        return out
    }

    static func candidates(
        mode: SATComposerCommandKind,
        query: String,
        agentIds: [String],
        projects: [ProjectItem],
        teams: [TeamItem],
        scopedAgentIds: [String],
        skillsByAgent: [String: [String]]
    ) -> [SATComposerCommandOption] {
        let pool: [SATComposerCommandOption]
        switch mode {
        case .agent:
            pool = agentOptions(agentIds: agentIds)
        case .skill:
            pool = skillOptions(scopedAgentIds: scopedAgentIds, skillsByAgent: skillsByAgent)
        case .project:
            pool = projectOptions(projects: projects, teams: teams)
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(pool.prefix(8)) }

        let starts = pool.filter { $0.token.lowercased().hasPrefix(q) }
        let startKeys = Set(starts.map(\.key))
        let contains = pool.filter { option in
            if startKeys.contains(option.key) { return false }
            if option.token.lowercased().contains(q) { return true }
            return option.meta?.lowercased().contains(q) == true
        }
        return Array((starts + contains).prefix(8))
    }

    static func insertCommand(
        draft: String,
        option: SATComposerCommandOption,
        start: Int,
        query: String,
        caret: Int
    ) -> (text: String, caret: Int) {
        let trigger = option.trigger
        let safeStart = min(max(0, start), draft.count)
        let triggerEnd = safeStart + trigger.count + query.count
        let safeCaret = min(max(0, caret), draft.count)
        let insertEnd = max(safeStart, min(triggerEnd, safeCaret))
        let replacement = "\(trigger)\(option.token) "
        var next = draft
        let startIndex = next.index(next.startIndex, offsetBy: safeStart)
        var endIndex = next.index(next.startIndex, offsetBy: insertEnd)
        // Reuse an existing separator without consuming the following message.
        if endIndex < next.endIndex, next[endIndex] == " " {
            endIndex = next.index(after: endIndex)
        }
        next.replaceSubrange(startIndex..<endIndex, with: replacement)
        return (next, safeStart + replacement.count)
    }

    private static func match(
        _ head: String,
        regex: NSRegularExpression,
        triggerLength: Int
    ) -> (start: Int, query: String)? {
        let range = NSRange(head.startIndex..., in: head)
        guard let match = regex.firstMatch(in: head, options: [], range: range),
              match.numberOfRanges >= 3,
              let queryRange = Range(match.range(at: 2), in: head)
        else { return nil }

        let query = String(head[queryRange])
        let matchEnd = head.distance(from: head.startIndex, to: queryRange.upperBound)
        let start = matchEnd - query.count - triggerLength
        guard start >= 0 else { return nil }
        return (start, query)
    }
}
