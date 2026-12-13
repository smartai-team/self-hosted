import Foundation

/// Tool chip copy from web `chatToolActivityChipLabel`: skill, task board, artifacts, memory, action plan, then connectors.
enum SATChatToolChips {
    static func label(for item: ChatTraceItem) -> String? {
        let skill = skillLabel(item)
        let board = taskBoardLabel(item)
        if skill != nil, board != nil { return "Using skill · Task board" }
        if let skill { return skill }
        if let board { return board }
        if let artifacts = artifactLabel(item) { return artifacts }
        if let memory = memoryLabel(item) { return memory }
        if actionPlanLabel(item) { return "Applying action plan" }
        return connectorLabel(item)
    }

    /// True when the tool payload has a command or path, including fields the display string drops.
    static func hasCommand(_ item: ChatTraceItem) -> Bool {
        var texts: [String] = []
        if let detail = item.detail { texts.append(detail) }
        collect(item.detailValue, depth: 0, into: &texts)
        let bare = bareToolName(item.name)
        return texts.contains { candidate in
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count > 1 && trimmed.lowercased() != bare
        }
    }

    private static func skillLabel(_ item: ChatTraceItem) -> String? {
        let ids = skillIDs(in: blobs(item))
        guard !ids.isEmpty else { return nil }
        let tool = bareToolName(item.name)
        if tool != "skill_workshop" { return "Reading Skill" }
        let titles = ids.map(skillTitle)
        if titles.count == 1 { return "Using skill · \(titles[0])" }
        if titles.count == 2 { return "Using skill · \(titles[0]) · \(titles[1])" }
        return "Using skill · \(titles[0]) · \(titles[1]) +\(titles.count - 2)"
    }

    private static func taskBoardLabel(_ item: ChatTraceItem) -> String? {
        let pattern = #"(?:\$SMART_AI_TEAM_SAT_JS["']*|\bsat\.js)\s+(?:--json\s+)?(list-tasks|claim-next|set-status|tasks|claim)\b"#
        var update = false
        var found = false
        for blob in blobs(item) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let range = NSRange(blob.startIndex..., in: blob)
            regex.enumerateMatches(in: blob, range: range) { match, _, stop in
                guard let match, match.numberOfRanges > 1, let verbRange = Range(match.range(at: 1), in: blob) else { return }
                found = true
                let verb = blob[verbRange].lowercased()
                if verb != "tasks" && verb != "list-tasks" {
                    update = true
                    stop.pointee = true
                }
            }
            if update { break }
        }
        guard found else { return nil }
        return update ? "Updating the task board" : "Checking the task board"
    }

    private static func artifactLabel(_ item: ChatTraceItem) -> String? {
        let tool = bareToolName(item.name)
        let readTool = ["read", "read_file", "view", "type"].contains(tool)
        let verb = #"\b(?:find|ls|tree|stat|sed|cat|head|tail|less|more|rg|grep|wc|file)\b"#
        let path = #"(?:^|[\s"'`=])(?:(?:\./)?(?:workspace/)?)artifacts/([A-Za-z0-9._-]+)"#
        for blob in blobs(item).map({ $0.replacingOccurrences(of: #"\baction-plan\s+apply\b[\s\S]*$"#, with: "action-plan apply", options: .regularExpression) }) {
            if readTool {
                if blob.range(of: path, options: .regularExpression) != nil { return "Reading Artifacts" }
            } else if blob.range(of: verb, options: .regularExpression) != nil,
                      blob.range(of: path, options: .regularExpression) != nil {
                return "Reading Artifacts"
            }
        }
        return nil
    }

    private static func memoryLabel(_ item: ChatTraceItem) -> String? {
        switch bareToolName(item.name) {
        case "memory_get": return "Reading memory"
        case "memory_search": return "Searching memory"
        default:
            let label = item.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if label.range(of: #"^searching memory$|^searched agent memory$"#, options: .regularExpression) != nil {
                return "Searching memory"
            }
            if label.range(of: #"^reading memory$|^read agent memory$"#, options: .regularExpression) != nil {
                return "Reading memory"
            }
            return nil
        }
    }

    private static func actionPlanLabel(_ item: ChatTraceItem) -> Bool {
        let pattern = #"(?:\$SMART_AI_TEAM_SAT_JS["']*|\bsat\.js)\s+action-plan\s+apply\b"#
        return blobs(item).contains { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    private static func connectorLabel(_ item: ChatTraceItem) -> String? {
        let tool = bareToolName(item.name)
        let connectorTools = ["connector_invoke", "connector_status", "connector_request", "connector_repair", "connector_capabilities"]
        var ids: [String] = []
        let invoke = #"\bconnector_invoke\b[^.\n]{0,80}\b([a-z][a-z0-9-]{1,40})\.([a-z][a-z0-9_]{1,40})\b"#
        let cli = #"\bconnectors\s+invoke\s+([a-z][a-z0-9-]{1,40})\b"#
        for blob in blobs(item) {
            if let id = firstCapture(blob, pattern: invoke) { ids.append(id) }
            if let id = firstCapture(blob, pattern: cli) { ids.append(id) }
        }
        let unique = uniqueIDs(ids)
        if unique.count == 1 { return "Using \(connectorTitle(unique[0]))" }
        if unique.count == 2 { return "Using \(connectorTitle(unique[0])) · \(connectorTitle(unique[1]))" }
        if unique.count > 2 { return "Using \(connectorTitle(unique[0])) · \(connectorTitle(unique[1])) +\(unique.count - 2)" }
        if connectorTools.contains(tool) || blobs(item).contains(where: { $0.range(of: #"\bconnectors\b"#, options: .regularExpression) != nil }) {
            return "Checking connected apps"
        }
        return nil
    }

    private static func blobs(_ item: ChatTraceItem) -> [String] {
        var out: [String] = []
        if let name = item.name, !name.isEmpty { out.append(name) }
        if let label = item.label, !label.isEmpty { out.append(label) }
        if let detail = item.detail, !detail.isEmpty { out.append(detail) }
        collect(item.detailValue, depth: 0, into: &out)
        return out
    }

    private static func collect(_ value: SATJSONValue?, depth: Int, into out: inout [String]) {
        guard let value, depth <= 5 else { return }
        switch value {
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out.append(String(trimmed.prefix(4000))) }
        case .array(let items):
            for item in items.prefix(16) { collect(item, depth: depth + 1, into: &out) }
        case .object(let fields):
            for key in ["path", "file", "target", "p", "command", "cmd", "shell_command", "script", "commandText", "cmdline", "label", "summary", "stdin", "name"] {
                collect(fields[key], depth: depth + 1, into: &out)
            }
            for key in ["arguments", "args", "input", "params", "data", "request", "call", "toolCall", "tool_call", "function", "item"] {
                collect(fields[key], depth: depth + 1, into: &out)
            }
        default:
            break
        }
    }

    private static func skillIDs(in blobs: [String]) -> [String] {
        let pattern = #"(?:^|[/\s"'`])skills/([a-z][a-z0-9-]{0,62})(?:/SKILL\.md|/|(?=[/\s"'`]|$))"#
        var ids: [String] = []
        for blob in blobs {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let range = NSRange(blob.startIndex..., in: blob)
            regex.enumerateMatches(in: blob, range: range) { match, _, _ in
                guard let match, match.numberOfRanges > 1, let idRange = Range(match.range(at: 1), in: blob) else { return }
                let prefix = blob[blob.startIndex..<idRange.lowerBound]
                if prefix.lowercased().hasSuffix("node_modules/openclaw") { return }
                ids.append(String(blob[idRange]).lowercased())
            }
        }
        return uniqueIDs(ids)
    }

    private static func skillTitle(_ id: String) -> String {
        id.split(separator: "-").enumerated().map { index, part in
            let word = String(part)
            if word.count <= 2 { return word.uppercased() }
            if index == 0 { return word.prefix(1).uppercased() + word.dropFirst() }
            return word
        }.joined(separator: " ")
    }

    private static func connectorTitle(_ id: String) -> String {
        id.split(separator: "-").map { part in
            let word = String(part)
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    private static func uniqueIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in ids {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            out.append(id)
        }
        return out
    }

    private static func bareToolName(_ name: String?) -> String {
        let raw = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = raw.range(of: #"^.*(?:__|/|:)"#, options: .regularExpression) {
            return String(raw[range.upperBound...])
        }
        return raw
    }

    private static func firstCapture(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}
