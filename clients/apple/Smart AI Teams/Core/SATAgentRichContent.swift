import Foundation

enum SATAgentRichMarkers {
    static let actionsStart = "ACTIONS_JSON_START"
    static let actionsEnd = "ACTIONS_JSON_END"
    static let appliedPrefix = "ACTION_PLAN_APPLIED"
    static let interactiveStart = "SAT_INTERACTIVE_QUESTIONS_START"
    static let interactiveEnd = "SAT_INTERACTIVE_QUESTIONS_END"
}

struct SATActionPlanCreate: Codable, Equatable, Identifiable {
    var id: String { "\(title ?? "")-\(assigneeIds?.joined() ?? "")" }
    let title: String?
    let description: String?
    let status: String?
    let priority: String?
    let assigneeIds: [String]?
    let projectId: String?
}

struct SATActionPlanWakeAgent: Codable, Equatable, Identifiable {
    var id: String { agentId }
    let agentId: String
    let message: String

    init(agentId: String, message: String = "") {
        self.agentId = agentId
        self.message = message
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let raw = try? single.decode(String.self) {
            self.init(agentId: raw.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let agentId = (try? container.decode(String.self, forKey: .agentId))
            ?? (try? container.decode(String.self, forKey: .id))
            ?? ""
        let message = (try? container.decode(String.self, forKey: .message))
            ?? (try? container.decode(String.self, forKey: .prompt))
            ?? ""
        self.init(agentId: agentId, message: message)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(agentId, forKey: .agentId)
        if !message.isEmpty {
            try container.encode(message, forKey: .message)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case agentId, id, message, prompt
    }
}

struct SATActionPlanData: Codable, Equatable {
    let version: Int?
    let comments: [SATActionPlanComment]?
    let updates: [SATActionPlanUpdate]?
    let creates: [SATActionPlanCreate]?
    let wakeAgents: [SATActionPlanWakeAgent]?

    struct SATActionPlanComment: Codable, Equatable {
        let taskId: String?
        let author: String?
        let content: String?
    }

    struct SATActionPlanUpdate: Codable, Equatable {
        let taskId: String?
        let title: String?
        let status: String?
        let priority: String?
    }
}

struct SATAppliedActionCounts: Equatable {
    let comments: Int
    let updates: Int
    let creates: Int
    let sharingGrants: Int
    let sharingRevokes: Int
    let meetingReplies: Int
    let wakeAgents: Int
    let crons: Int
    let artifacts: Int
    let workflows: Int

    var summary: String {
        var parts = [
            "comments \(comments)",
            "updates \(updates)",
            "creates \(creates)",
            "wake agents \(wakeAgents)",
        ]
        if crons > 0 { parts.append("crons \(crons)") }
        if artifacts > 0 { parts.append("artifacts \(artifacts)") }
        if workflows > 0 { parts.append("workflows \(workflows)") }
        return parts.joined(separator: " · ")
    }
}

struct SATInteractiveQuestionOption: Codable, Equatable, Identifiable {
    let id: String
    let label: String
}

struct SATInteractiveQuestion: Codable, Equatable, Identifiable {
    let id: String
    let prompt: String
    let mode: String
    let options: [SATInteractiveQuestionOption]
    let allowCustom: Bool?
    let customLabel: String?

    var isMulti: Bool { mode.lowercased() == "multi" }
}

struct SATInteractiveQuestionsPayload: Codable, Equatable {
    let version: Int
    let questions: [SATInteractiveQuestion]
}

struct ParsedAgentMessage: Equatable {
    let cleanMarkdown: String
    let media: [String]
    let actionPlan: SATActionPlanData?
    let appliedCounts: SATAppliedActionCounts?
    let interactiveQuestions: SATInteractiveQuestionsPayload?
    let taskList: SATChatTaskList?
}

enum SATAgentRichContent {
    static func parse(_ text: String, includePartialArtifacts: Bool = true, isStreaming: Bool = false) -> ParsedAgentMessage {
        let segments = SATChatVisuals.segments(text, streaming: isStreaming)
        if segments.contains(where: { if case .visual = $0 { true } else { false } }) {
            // Existing action/media parsers operate only on prose. Strings in a
            // static visual cannot introduce a second capability or rich card.
            var replacements: [(String, String)] = []
            let protected = segments.map { segment -> String in
                switch segment {
                case .markdown(let value): return value
                case .visual(let source, let closed):
                    let token = "SATVISUAL" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                    replacements.append((token, "```openui\n" + source + (closed ? "\n```" : "")))
                    return "\n\n" + token + "\n\n"
                }
            }.joined()
            let parsed = parseProse(protected, includePartialArtifacts: includePartialArtifacts)
            var markdown = parsed.cleanMarkdown
            for (token, source) in replacements { markdown = markdown.replacingOccurrences(of: token, with: source) }
            return ParsedAgentMessage(cleanMarkdown: markdown, media: parsed.media, actionPlan: parsed.actionPlan, appliedCounts: parsed.appliedCounts, interactiveQuestions: parsed.interactiveQuestions, taskList: parsed.taskList)
        }
        return parseProse(text, includePartialArtifacts: includePartialArtifacts)
    }

    private static func parseProse(_ text: String, includePartialArtifacts: Bool) -> ParsedAgentMessage {
        let source = String(text)
        let (mediaClean, media) = SATChatMedia.extractMediaArtifacts(from: source)
        let (actionClean, actionPlan) = extractActionPlan(from: mediaClean, includePartial: includePartialArtifacts)
        let (countsClean, appliedCounts) = extractAppliedActionCounts(from: actionClean)
        let (interactiveClean, interactive) = extractInteractiveQuestions(from: countsClean, includePartial: includePartialArtifacts)
        let (taskClean, taskList) = SATChatTaskLists.extract(from: interactiveClean)
        let markdown = prepareChatMarkdown(taskClean)
        return ParsedAgentMessage(
            cleanMarkdown: markdown,
            media: media,
            actionPlan: actionPlan,
            appliedCounts: appliedCounts,
            interactiveQuestions: interactive,
            taskList: taskList
        )
    }

    static func renderableQuestions(_ payload: SATInteractiveQuestionsPayload?) -> [SATInteractiveQuestion] {
        guard let payload else { return [] }
        return payload.questions
            .prefix(5)
            .filter { question in
                !question.id.isEmpty
                    && !question.prompt.isEmpty
                    && question.options.count >= 2
            }
    }

    static func formatInteractiveAnswers(_ payload: SATInteractiveQuestionsPayload, answers: [String: SATInteractiveAnswer]) -> String {
        var lines = ["Here are my selections:"]
        for question in payload.questions.prefix(5) {
            guard let answer = answers[question.id] else { continue }
            let labels = question.options.filter { answer.optionIds.contains($0.id) }.map(\.label)
            var bits = labels
            let custom = answer.custom.trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty { bits.append("Other: \(custom)") }
            if !bits.isEmpty {
                lines.append("• \(question.prompt) — \(bits.joined(separator: "; "))")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Extraction

    private static func extractActionPlan(from text: String, includePartial: Bool) -> (String, SATActionPlanData?) {
        guard let match = text.range(of: #"(?i)ACTIONS_JSON_START\s*([\s\S]*?)\s*ACTIONS_JSON_END"#, options: .regularExpression) else {
            if includePartial, let partial = stripTrailingPartialBlock(text, startMarker: SATAgentRichMarkers.actionsStart) {
                return (partial, nil)
            }
            return (text, nil)
        }
        let matched = String(text[match])
        let jsonRange = matched.range(of: #"(?i)ACTIONS_JSON_START\s*"#, options: .regularExpression)
        let endRange = matched.range(of: #"\s*ACTIONS_JSON_END"#, options: .regularExpression)
        var parsed: SATActionPlanData?
        if let jsonRange, let endRange {
            let json = String(matched[jsonRange.upperBound..<endRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = json.data(using: .utf8) {
                parsed = try? JSONDecoder.api.decode(SATActionPlanData.self, from: data)
            }
        }
        var clean = text
        clean.removeSubrange(match)
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), parsed)
    }

    private static func extractAppliedActionCounts(from text: String) -> (String, SATAppliedActionCounts?) {
        guard let match = text.range(of: #"(?i)\n?ACTION_PLAN_APPLIED\s+([^\n]+)\n?"#, options: .regularExpression) else {
            return (text, nil)
        }
        let chunk = String(text[match])
            .replacingOccurrences(of: #"(?i)^\n?ACTION_PLAN_APPLIED\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        func read(_ key: String) -> Int {
            guard let m = chunk.range(of: "\(key)=([0-9]+)", options: [.regularExpression, .caseInsensitive]) else { return 0 }
            return Int(String(chunk[m]).split(separator: "=").last ?? Substring("0")) ?? 0
        }
        let counts = SATAppliedActionCounts(
            comments: read("comments"),
            updates: read("updates"),
            creates: read("creates"),
            sharingGrants: read("sharingGrants"),
            sharingRevokes: read("sharingRevokes"),
            meetingReplies: read("meetingReplies"),
            wakeAgents: read("wakeAgents"),
            crons: read("crons"),
            artifacts: read("artifacts"),
            workflows: read("workflows")
        )
        var clean = text
        clean.removeSubrange(match)
        clean = clean.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), counts)
    }

    private static func extractInteractiveQuestions(from text: String, includePartial: Bool) -> (String, SATInteractiveQuestionsPayload?) {
        let pattern = #"(?i)SAT_INTERACTIVE_QUESTIONS_START\s*([\s\S]*?)\s*SAT_INTERACTIVE_QUESTIONS_END"#
        guard let match = text.range(of: pattern, options: .regularExpression) else {
            if includePartial, let partial = stripTrailingPartialBlock(text, startMarker: SATAgentRichMarkers.interactiveStart) {
                return (partial, nil)
            }
            return (text, nil)
        }
        let matched = String(text[match])
        var parsed: SATInteractiveQuestionsPayload?
        if let jsonStart = matched.range(of: #"(?i)SAT_INTERACTIVE_QUESTIONS_START\s*"#, options: .regularExpression),
           let jsonEnd = matched.range(of: #"\s*SAT_INTERACTIVE_QUESTIONS_END"#, options: .regularExpression) {
            let json = String(matched[jsonStart.upperBound..<jsonEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = json.data(using: .utf8),
               let payload = try? JSONDecoder.api.decode(SATInteractiveQuestionsPayload.self, from: data),
               payload.version == 1 {
                parsed = payload
            }
        }
        var clean = text
        clean.removeSubrange(match)
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), parsed)
    }

    private static func stripTrailingPartialBlock(_ text: String, startMarker: String) -> String? {
        guard let start = text.range(of: startMarker, options: .caseInsensitive) else { return nil }
        return String(text[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Markdown prep

    private static let sectionHeaders = [
        "Executive summary",
        "Actions",
        "Blockers",
        "Optional next move",
    ]

    static func prepareChatMarkdown(_ text: String) -> String {
        let visualSegments = SATChatVisuals.segments(text, streaming: false)
        if visualSegments.contains(where: { if case .visual = $0 { true } else { false } }) {
            // Formatting prose must never rewrite quoted data or fence boundaries.
            return visualSegments.map { segment in
                switch segment {
                case .markdown(let markdown): return prepareChatMarkdown(markdown)
                case .visual(let source, let closed): return "```openui\n" + source + (closed ? "\n```" : "")
                }
            }.joined(separator: "\n\n")
        }
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return "" }

        for header in sectionHeaders {
            let escaped = NSRegularExpression.escapedPattern(for: header)
            result = result.replacingOccurrences(
                of: "([.!?])\\s*(\(escaped))(?=\\S)",
                with: "$1\n\n## $2\n\n",
                options: .regularExpression
            )
            result = result.replacingOccurrences(
                of: "(?<=[a-z])(\(escaped))(?=\\S)",
                with: "\n\n## $1\n\n",
                options: .regularExpression
            )
            result = result.replacingOccurrences(
                of: "(?m)^\(escaped)(?=\\S)",
                with: "## \(header)\n\n",
                options: .regularExpression
            )
            result = result.replacingOccurrences(
                of: "(?m)^\(escaped)$",
                with: "## \(header)",
                options: .regularExpression
            )
        }

        result = normalizeLineBreaks(result)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizeLineBreaks(_ markdown: String) -> String {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var paragraphs: [String] = []
        var current: [String] = []

        func isListOrHeader(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return false }
            // List markers: -, *, +, 1., etc.
            let listPattern = #"^([-*+]|\d+\.)\s"#
            let isList = trimmed.range(of: listPattern, options: .regularExpression) != nil
            // Header marker: #
            let isHeader = trimmed.hasPrefix("#")
            return isList || isHeader
        }

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    paragraphs.append(current.joined(separator: "  \n"))
                    current = []
                }
            } else if isListOrHeader(line) {
                if !current.isEmpty {
                    paragraphs.append(current.joined(separator: "  \n"))
                    current = []
                }
                paragraphs.append(line)
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            paragraphs.append(current.joined(separator: "  \n"))
        }
        return paragraphs.joined(separator: "\n\n")
    }
}

struct SATInteractiveAnswer: Equatable {
    var optionIds: [String] = []
    var custom: String = ""
}
