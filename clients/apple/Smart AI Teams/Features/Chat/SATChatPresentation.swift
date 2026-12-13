import Foundation

// MARK: - Published artifacts

struct SATPublishedArtifact: Identifiable, Equatable {
    let id: String
    let title: String
    let kind: String?
    let path: String?
    let url: String?

    var kindLabel: String {
        let raw = (kind ?? "artifact").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "artifact" : raw.replacingOccurrences(of: "_", with: " ")
    }
}

enum SATChatArtifacts {
    static func collect(segments: [ChatRunSegment], traces: [ChatTraceItem] = []) -> [SATPublishedArtifact] {
        var items: [ChatTraceItem] = traces
        for segment in segments {
            switch segment {
            case .activity(_, let activity):
                items.append(contentsOf: activity)
            case .subagent(_, _, _, _, _, let activity, _, _):
                items.append(contentsOf: activity)
            case .text, .thinking, .ignored:
                break
            }
        }
        var seen = Set<String>()
        var artifacts: [SATPublishedArtifact] = []
        for item in items where item.phase.lowercased().contains("action_plan_receipt") {
            for artifact in receiptArtifacts(in: item.detailValue) where seen.insert(artifact.id.lowercased()).inserted {
                artifacts.append(artifact)
            }
        }
        return artifacts
    }

    static func openURL(for artifact: SATPublishedArtifact, tenantBase: URL?) -> URL? {
        let raw = (artifact.url ?? artifact.path ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if let absolute = URL(string: raw), absolute.scheme?.hasPrefix("http") == true {
            return absolute
        }
        guard raw.hasPrefix("/"), let tenantBase else { return nil }
        return URL(string: raw, relativeTo: tenantBase)?.absoluteURL
    }

    private static func receiptArtifacts(in value: SATJSONValue?) -> [SATPublishedArtifact] {
        guard case .object(let fields)? = value else { return [] }
        let rows: [SATJSONValue]
        if case .array(let items)? = fields["items"] {
            rows = items
        } else {
            rows = [.object(fields)]
        }
        return rows.compactMap { receiptArtifact(from: $0) }
    }

    private static func receiptArtifact(from value: SATJSONValue) -> SATPublishedArtifact? {
        guard case .object(let fields) = value else { return nil }
        let id = string(fields["artifactId"]) ?? string(fields["id"]) ?? ""
        let title = string(fields["title"]) ?? id
        let path = string(fields["path"])
        let url = string(fields["url"])
        guard !id.isEmpty || !title.isEmpty || path != nil || url != nil else { return nil }
        let stable = id.isEmpty ? (path ?? url ?? title) : id
        return SATPublishedArtifact(
            id: stable,
            title: title.isEmpty ? "Artifact" : title,
            kind: string(fields["kind"]),
            path: path,
            url: url
        )
    }

    private static func string(_ value: SATJSONValue?) -> String? {
        guard case .string(let raw)? = value else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Connector approvals

struct SATConnectorApproval: Identifiable, Equatable {
    let id: String
    let agentId: String
    let connectorId: String
    let connectorTitle: String
    let actionTitle: String
    let summary: String
    let headline: String
    let canAlwaysAllow: Bool
    var status: String?

    var cardTitle: String {
        let summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            return summary.prefix(1).uppercased() + summary.dropFirst()
        }
        let headline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        if !headline.isEmpty { return headline.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        let action = actionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return action.isEmpty ? "Needs approval" : action
    }

    var isOpen: Bool {
        let value = (status ?? "pending").lowercased()
        return value == "pending" || value == "failed"
    }
}

enum SATApprovalDecision: String {
    case allow
    case allowWindow = "allow_window"
    case alwaysAllow = "always_allow"
    case deny

    var chipLabel: String {
        switch self {
        case .allow: "Allowed"
        case .allowWindow: "Allowed for 1 hour"
        case .alwaysAllow: "Always allowed"
        case .deny: "Denied"
        }
    }
}

struct SATConnectorApprovalResolveResponse: Decodable {
    let ok: Bool?
    let error: String?
    let decision: String?
    let approvals: [Row]?

    struct Row: Decodable {
        let id: String?
        let headline: String?
        let ok: Bool?
        let error: String?
        let status: String?
    }
}

enum SATChatApprovals {
    static let startMarker = "SAT_CONNECTOR_APPROVAL_START"
    static let endMarker = "SAT_CONNECTOR_APPROVAL_END"

    static func extract(from text: String) -> (cleanText: String, approvals: [SATConnectorApproval]) {
        let pattern = "\(startMarker)\\s*([\\s\\S]*?)\\s*\(endMarker)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return (strip(text), [])
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var approvals: [SATConnectorApproval] = []
        var seen = Set<String>()
        for match in matches where match.numberOfRanges > 1 {
            let json = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let approval = parse(json), seen.insert(approval.id).inserted else { continue }
            approvals.append(approval)
            if approvals.count == 8 { break }
        }
        return (strip(text), approvals)
    }

    static func isReply(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        if value.range(of: #"^(Approved|Denied)(?: \d+ queued writes?(?: in one batch)?)?: (ran |did not run )"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return value.range(of: #"^Connector write (approved|denied):"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func continueMessage(decision: SATApprovalDecision, results: [(headline: String, ok: Bool, error: String?)]) -> String {
        let labels = results.map { $0.headline.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }.filter { !$0.isEmpty }
        let declined = labels.isEmpty ? "the queued write" : labels.joined(separator: "; ")
        if decision == .deny {
            return "Denied: did not run \(declined). Do not retry the same payload. Continue with other work or ask for a different path."
        }
        let joined = results.enumerated().map { index, row in
            let label = index < labels.count ? labels[index] : row.headline
            if row.ok { return label }
            let reason = row.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return reason.isEmpty ? "\(label) — failed" : "\(label) — failed: \(reason)"
        }.joined(separator: "; ")
        let ran = joined.isEmpty ? "the queued write" : joined
        let next = results.contains(where: \.ok)
            ? "The approved write already executed server-side. Do not invoke it again; report it as done and continue with the next remaining step."
            : "Continue if anything is left."
        switch decision {
        case .alwaysAllow:
            return "Approved: ran \(ran). Matching writes for this agent are allowed going forward. \(next)"
        case .allowWindow:
            let count = max(results.count, 1)
            return "Approved \(count) queued write\(count == 1 ? "" : "s"): ran \(ran). Matching writes for this agent are pre-approved for the next 1 hour, so keep working without parking new approval cards for this action. \(next)"
        case .allow, .deny:
            return "Approved: ran \(ran). \(next)"
        }
    }

    static func bridgePhase(for decision: SATApprovalDecision) -> String {
        decision == .deny ? "chat_approval_continue_bridge_denied" : "chat_approval_continue_bridge_allowed"
    }

    private static func strip(_ text: String) -> String {
        let pattern = "\(startMarker)\\s*[\\s\\S]*?\\s*\(endMarker)"
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        var cleaned = text
        if let regex {
            cleaned = regex.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: (cleaned as NSString).length), withTemplate: "")
        }
        if let range = cleaned.range(of: startMarker, options: .caseInsensitive) {
            cleaned = String(cleaned[..<range.lowerBound])
        }
        while cleaned.contains("\n\n\n") {
            cleaned = cleaned.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parse(_ json: String) -> SATConnectorApproval? {
        guard let data = json.data(using: .utf8),
              let value = try? JSONDecoder().decode(SATJSONValue.self, from: data),
              case .object(let fields) = value,
              let id = string(fields["id"]), !id.isEmpty
        else { return nil }
        return SATConnectorApproval(
            id: id,
            agentId: string(fields["agentId"]) ?? "",
            connectorId: string(fields["connectorId"]) ?? "",
            connectorTitle: string(fields["connectorTitle"]) ?? "Connector",
            actionTitle: string(fields["actionTitle"]) ?? "Write",
            summary: string(fields["summary"]) ?? "",
            headline: string(fields["headline"]) ?? "",
            canAlwaysAllow: bool(fields["canAlwaysAllow"]),
            status: string(fields["status"])
        )
    }

    private static func string(_ value: SATJSONValue?) -> String? {
        guard case .string(let raw)? = value else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func bool(_ value: SATJSONValue?) -> Bool {
        if case .bool(let flag)? = value { return flag }
        return false
    }
}

// MARK: - Same-bubble continuations

struct SATThreadTurn: Equatable {
    var id: String
    var role: String
    var text: String
    var author: String?
    var runtimeTrace: [ChatTraceItem]
    var runSegments: [ChatRunSegment]

    var isVoiceTranscript = false
    var voiceCallEvent: SATTalkCallEvent?

    var isAssistant: Bool { role == "assistant" }
    var isUser: Bool { role == "user" }
}

enum SATChatContinuations {
    static func fold(_ turns: [SATThreadTurn]) -> [SATThreadTurn] {
        var output: [SATThreadTurn] = []
        var index = 0
        while index < turns.count {
            let turn = turns[index]
            if turn.isVoiceTranscript || turn.voiceCallEvent != nil {
                output.append(turn)
                index += 1
                continue
            }
            guard turn.isAssistant else {
                if turn.isUser && SATChatApprovals.isReply(turn.text) {
                    index += 1
                    continue
                }
                output.append(turn)
                index += 1
                continue
            }
            var merged = turn
            var cursor = index + 1
            while cursor < turns.count {
                var skippedUsersAreApprovals = true
                var sawApproval = false
                var probe = cursor
                while probe < turns.count && !turns[probe].isAssistant {
                    let between = turns[probe]
                    if between.isVoiceTranscript || between.voiceCallEvent != nil { break }
                    if between.isUser && SATChatApprovals.isReply(between.text) {
                        sawApproval = true
                    } else if between.isUser && !between.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        skippedUsersAreApprovals = false
                        break
                    }
                    probe += 1
                }
                let next = probe < turns.count ? turns[probe] : nil
                let asked = merged.text.contains(SATChatApprovals.startMarker)
                let canFold = sawApproval || (asked && skippedUsersAreApprovals)
                guard canFold,
                      let next,
                      next.isAssistant, !next.isVoiceTranscript,
                      sameAuthor(merged.author, next.author)
                else { break }
                let bridgeText = turns[cursor..<probe].last(where: { $0.isUser && SATChatApprovals.isReply($0.text) })?.text
                    ?? "Approved: ran the queued write."
                merged = merge(previous: merged, next: next, bridgeText: bridgeText)
                cursor = probe + 1
            }
            output.append(merged)
            index = max(cursor, index + 1)
        }
        return output
    }

    static func bridgeSegment(label: String, denied: Bool) -> ChatRunSegment {
        let phase = denied
            ? "chat_approval_continue_bridge_denied"
            : "chat_approval_continue_bridge_allowed"
        let item = ChatTraceItem(
            id: "bridge-\(label)",
            kind: "status",
            phase: phase,
            name: nil,
            detail: label,
            label: label
        )
        return .activity(id: "bridge-\(phase)", items: [item])
    }

    private static func merge(previous: SATThreadTurn, next: SATThreadTurn, bridgeText: String) -> SATThreadTurn {
        let label = bridgeLabel(bridgeText)
        let denied = label == "Denied"
        var segments = previous.runSegments
        if !segments.contains(where: { if case .text(_, let content) = $0 { return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } else { return false } }),
           !previous.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            segments.append(.text(id: "text-before-\(previous.id)", content: previous.text))
        }
        segments.append(bridgeSegment(label: label, denied: denied))
        if next.runSegments.isEmpty {
            let nextText = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !nextText.isEmpty {
                segments.append(.text(id: "text-next-\(next.id)", content: "\n\n\(nextText)"))
            }
        } else {
            segments.append(contentsOf: next.runSegments)
        }
        let joined = [previous.text, next.text]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        return SATThreadTurn(
            id: previous.id,
            role: previous.role,
            text: joined,
            author: previous.author ?? next.author,
            runtimeTrace: previous.runtimeTrace + next.runtimeTrace,
            runSegments: segments
        )
    }

    static func bridgeLabel(_ text: String) -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.range(of: #"^denied\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || value.lowercased().hasPrefix("connector write denied:") {
            return "Denied"
        }
        if value.range(of: #"allowed going forward"#, options: .caseInsensitive) != nil {
            return "Always allowed"
        }
        if let window = value.range(of: #"pre-approved for the next ([^.]+)"#, options: [.regularExpression, .caseInsensitive]) {
            let sentence = String(value[window])
            if let next = sentence.range(of: #"next\s+(.+)$"#, options: .regularExpression) {
                let duration = sentence[next].replacingOccurrences(of: #"^next\s+"#, with: "", options: .regularExpression)
                if !duration.isEmpty { return "Allowed for \(duration)" }
            }
        }
        return "Allowed"
    }

    private static func sameAuthor(_ left: String?, _ right: String?) -> Bool {
        func bare(_ value: String?) -> String {
            (value ?? "").replacingOccurrences(of: #"^@+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let a = bare(left)
        let b = bare(right)
        if a.isEmpty || b.isEmpty { return true }
        return a == b
    }
}

// MARK: - Status chip marks

enum SATActivityMark: Equatable {
    case connector(String)
    case skill
    case sat
}

enum SATActivityChips {
    static func marks(for item: ChatTraceItem) -> [SATActivityMark] {
        let label = ChatActivityLabels.title(for: item)
        let blob = [item.name, item.phase, item.label, item.detail].compactMap { $0 }.joined(separator: "\n").lowercased()
        var marks: [SATActivityMark] = []
        if let connector = connectorID(in: blob) {
            marks.append(.connector(connector))
        }
        let skillContext = "\(blob)\n\(label)"
        if blob.contains("skills/") || skillContext.range(of: #"\bskill\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            marks.append(.skill)
        }
        if item.phase.lowercased().contains("subagent") || usesProductMark(blob: blob, label: label) {
            marks.append(.sat)
        }
        return Array(marks.prefix(3))
    }

    private static func connectorID(in blob: String) -> String? {
        let patterns = [
            #"connector_(?:invoke|status|request|repair|capabilities)\b[^.\n]{0,80}\b([a-z][a-z0-9-]{1,40})\."#,
            #"\b([a-z][a-z0-9-]{1,40})\.[a-z][a-z0-9_]{1,40}\b"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: blob, range: NSRange(location: 0, length: (blob as NSString).length)),
                  match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: blob)
            else { continue }
            let id = String(blob[range])
            if id != "http" && id != "https" && id != "www" { return id }
        }
        return nil
    }

    private static func usesProductMark(blob: String, label: String) -> Bool {
        let hay = "\(blob)\n\(label.lowercased())"
        let hints = ["task board", "reading artifacts", "searching memory", "reading memory", "applying action plan", "action_plan"]
        return hints.contains { hay.contains($0) }
    }
}

// MARK: - Agent plan (chat-task-list)

struct SATChatTaskList: Equatable {
    var title: String
    var items: [Item]
    var shouldContinue: Bool
    var blocker: String?

    struct Item: Equatable, Identifiable {
        var id: String
        var title: String
        var status: Status
        var note: String?

        enum Status: String, Equatable {
            case todo, doing, done, blocked, cancelled

            var label: String {
                switch self {
                case .todo: "To do"
                case .doing: "In progress"
                case .done: "Done"
                case .blocked: "Blocked"
                case .cancelled: "Cancelled"
                }
            }
        }
    }

    var completedCount: Int {
        items.filter { $0.status == .done || $0.status == .cancelled }.count
    }
}

enum SATChatTaskLists {
    static func extract(from text: String) -> (cleanText: String, list: SATChatTaskList?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let whole = parse(trimmed) {
            return ("", whole)
        }

        var lists: [SATChatTaskList] = []
        var source = replacing(pattern: #"```chat-task-list\s*([\s\S]*?)```"#, in: text) { body in
            if let list = parse(body) { lists.append(list) }
            return ""
        }
        source = replacing(pattern: #"```(?:json|javascript|js|chat-task-list)?\s*([\s\S]*?)```"#, in: source) { body in
            guard let list = parse(body) else { return nil }
            lists.append(list)
            return ""
        }
        if let trailing = trailingList(in: source) {
            lists.append(trailing.list)
            source = String(source[..<trailing.start])
        }
        source = source.replacingOccurrences(
            of: #"<!--\s*SAT_CONTINUE_WORK\s*(?:-->|--)?"#,
            with: "",
            options: .regularExpression
        )
        source = stripIncompleteTail(source)
        while source.contains("\n\n\n") {
            source = source.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return (source.trimmingCharacters(in: .whitespacesAndNewlines), lists.last)
    }

    static func parse(_ raw: String) -> SATChatTaskList? {
        let source = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = source.first, first == "{" || first == "\"" else { return nil }
        guard let data = source.data(using: .utf8),
              let value = try? JSONDecoder().decode(SATJSONValue.self, from: data)
        else { return nil }
        if case .string(let inner) = value { return parse(inner) }
        guard case .object(let fields) = value else { return nil }
        guard case .array(let rows)? = fields["items"] else { return nil }
        var seen = Set<String>()
        var items: [SATChatTaskList.Item] = []
        for (index, row) in rows.enumerated() {
            guard case .object(let item) = row else { continue }
            let title = text(item["title"]) ?? text(item["text"]) ?? text(item["task"]) ?? ""
            guard !title.isEmpty else { continue }
            var id = slug(text(item["id"]) ?? "", fallback: "task-\(index + 1)")
            while !seen.insert(id).inserted { id = "\(id)-\(index + 1)" }
            let note = text(item["note"]) ?? text(item["detail"]) ?? text(item["blocker"])
            items.append(SATChatTaskList.Item(
                id: id,
                title: title,
                status: status(text(item["status"])),
                note: note
            ))
        }
        guard !items.isEmpty else { return nil }
        let title = text(fields["title"]) ?? text(fields["name"]) ?? "Agent plan"
        return SATChatTaskList(
            title: title.isEmpty ? "Agent plan" : title,
            items: items,
            shouldContinue: bool(fields["continue"]),
            blocker: text(fields["blocker"])
        )
    }

    private static func trailingList(in text: String) -> (start: String.Index, list: SATChatTaskList)? {
        var searchEnd = text.endIndex
        while let brace = text[..<searchEnd].lastIndex(of: "{") {
            if let list = parse(String(text[brace...])) {
                var start = brace
                while start > text.startIndex {
                    let previous = text.index(before: start)
                    if !text[previous].isWhitespace { break }
                    start = previous
                }
                return (start, list)
            }
            searchEnd = brace
        }
        return nil
    }

    private static func stripIncompleteTail(_ text: String) -> String {
        var source = text
        if let range = source.range(of: #"```chat-task-list\b[\s\S]*$"#, options: .regularExpression) {
            source = String(source[..<range.lowerBound])
        }
        if let range = source.range(of: #"```(?:json|javascript|js)?\s*\n?\s*\{[\s\S]*$"#, options: .regularExpression),
           source[range].contains("\"items\"") {
            source = String(source[..<range.lowerBound])
        }
        if let range = source.range(of: #"\n\s*\{\s*\n[\s\S]*"items"\s*:\s*\[[\s\S]*$"#, options: .regularExpression),
           parse(String(source[range])) == nil {
            source = String(source[..<range.lowerBound])
        }
        return source.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replacing(pattern: String, in text: String, transform: (String) -> String?) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result = text
        for match in matches.reversed() {
            guard let full = Range(match.range, in: result) else { continue }
            let body: String
            if match.numberOfRanges > 1, let bodyRange = Range(match.range(at: 1), in: result) {
                body = String(result[bodyRange])
            } else {
                body = ""
            }
            guard let replacement = transform(body) else { continue }
            result.replaceSubrange(full, with: replacement)
        }
        return result
    }

    private static func text(_ value: SATJSONValue?) -> String? {
        guard case .string(let raw)? = value else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func bool(_ value: SATJSONValue?) -> Bool {
        if case .bool(let flag)? = value { return flag }
        return false
    }

    private static func status(_ raw: String?) -> SATChatTaskList.Item.Status {
        switch (raw ?? "").lowercased() {
        case "doing", "in_progress", "in-progress", "active": .doing
        case "done", "complete", "completed", "checked": .done
        case "blocked", "waiting": .blocked
        case "cancelled", "canceled", "skipped": .cancelled
        default: .todo
        }
    }

    private static func slug(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleaned = trimmed.replacingOccurrences(of: #"[^a-z0-9._-]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? fallback : cleaned
    }
}
