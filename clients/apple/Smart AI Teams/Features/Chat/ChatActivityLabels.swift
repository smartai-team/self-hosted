import Foundation

/// Human-readable labels for chat run trace events — aligned with web `ChatPage.tsx` activity chrome.
enum ChatActivityLabels {
    static func isNoiseStatusPhase(_ phase: String) -> Bool {
        if isEphemeralClientActivityPhase(phase) { return true }
        let value = phase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value == "saving" { return true }
        return value.range(of: #"(^|\s)(done|completed)($|\s)"#, options: .regularExpression) != nil
    }

    /// Status phases the web never turns into a chip. See `isEphemeralClientActivityPhase`.
    static func isEphemeralClientActivityPhase(_ phase: String) -> Bool {
        let value = normalizePhase(phase)
        if value.isEmpty { return false }
        if value == "client sent"
            || value == "starting"
            || value == "started"
            || value == "action plan applied"
            || value == "channel agent session ready"
            || value == "channel agent started"
            || value == "preflight ok"
            || value == "channel agent gateway"
            || value == "runtime event agent"
            || value == "runtime event chat" {
            return true
        }
        if value.range(of: #"^session thinking\b"#, options: .regularExpression) != nil,
           value.range(of: #"\b(fail|error)\b"#, options: .regularExpression) == nil {
            return true
        }
        if value.range(of: #"^agent run\b"#, options: .regularExpression) != nil { return true }
        if value.range(of: #"^lifecycle\b"#, options: .regularExpression) != nil,
           value.range(of: #"error|fail"#, options: .regularExpression) == nil {
            return true
        }
        if isCodexAppServerBookkeeping(value) || value.contains("codex app server") { return true }
        if value.range(of: #"^runtime event agent "#, options: .regularExpression) != nil,
           value.contains("codex app server") {
            return true
        }
        return false
    }

    static func isVisibleActivityItem(_ item: ChatTraceItem) -> Bool {
        let label = item.label ?? ""
        if label.range(of: "SAT_CONNECTOR_APPROVAL_START", options: .caseInsensitive) != nil { return false }
        if item.kind == "tool" {
            if isInternalRuntimeTool(item.name) { return false }
            if SATChatToolChips.label(for: item) != nil { return true }
            if isShellTool(item.name) { return hasShellCommand(item) }
            return true
        }
        return !isEphemeralClientActivityPhase(item.phase)
    }

    private static func isInternalRuntimeTool(_ name: String?) -> Bool {
        switch bareToolName(name) {
        case "openclaw", "runtime", "team-runtime", "team_runtime", "agent-runtime", "agent_runtime":
            return true
        default:
            return false
        }
    }

    private static func isShellTool(_ name: String?) -> Bool {
        let bare = bareToolName(name)
        return bare.range(of: #"^(exec|shell|terminal|bash|zsh|sh|process)$|exec|shell|terminal|process"#, options: .regularExpression) != nil
    }

    private static func hasShellCommand(_ item: ChatTraceItem) -> Bool {
        SATChatToolChips.hasCommand(item)
    }

    private static func bareToolName(_ name: String?) -> String {
        let raw = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = raw.range(of: #"^.*(?:__|/|:)"#, options: .regularExpression) {
            return String(raw[range.upperBound...])
        }
        return raw
    }

    static func visibleActivityItems(_ items: [ChatTraceItem]) -> [ChatTraceItem] {
        items.filter(isVisibleActivityItem)
    }

    static func isTrailingCoordinationPhase(_ phase: String) -> Bool {
        let value = phase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return false }
        if value.range(of: #"^lifecycle:end"#, options: .regularExpression) != nil { return true }
        if value.range(of: #"^agent:[^:]+:lifecycle:end"#, options: .regularExpression) != nil { return true }
        if value.hasPrefix("agent_run:") { return true }
        if value == "runtime_event:chat" { return true }
        return false
    }

    static func title(for item: ChatTraceItem) -> String {
        let phase = normalizePhase(item.phase)
        if phase.contains("chat approval continue bridge") {
            if let label = humanChipLabel(item.label) { return label }
            return phase.contains("denied") ? "Denied" : "Allowed"
        }
        if item.kind == "tool" {
            if let specialized = SATChatToolChips.label(for: item) { return specialized }
            if let label = humanChipLabel(item.label), label.caseInsensitiveCompare(item.name ?? "") != .orderedSame {
                return label
            }
            return friendlyToolName(item.name)
        }
        return friendlyStatusTitle(phase: item.phase)
    }

    static func stage(for item: ChatTraceItem?) -> String {
        guard let item else { return "Thinking" }

        let phase = item.phase.lowercased()
        let name = (item.name ?? "").lowercased()

        // 1. Searching / Researching
        if item.kind == "tool" {
            if name.range(of: #"search|google|perplexity|grep|find|web_search"#, options: .regularExpression) != nil ||
               name.contains("browser") || name.contains("computer") {
                return "Searching"
            }
            return "Using tools"
        }

        // 2. Planning / Preparing
        if phase.range(of: #"starting|preflight|context|model|preparing|selecting"#, options: .regularExpression) != nil {
            return "Planning"
        }

        // 3. Known Stream Stages
        if phase.contains("connecting runtime http") { return "Streaming" }
        if phase.range(of: #"gateway ws pairing|gateway ws failed.*pairing"#, options: .regularExpression) != nil {
            return "Needs attention"
        }
        if phase.range(of: #"fallback|recover|retry|without final text|no assistant text|degraded|polling"#, options: .regularExpression) != nil {
            return "Recovering"
        }
        if phase.range(of: #"saving|done|completed"#, options: .regularExpression) != nil {
            return "Finalizing"
        }

        return "Thinking"
    }

    /// Matches web `traceStatusActivityLabel`: lifecycle and agent-run bookkeeping stay "Working".
    private static func friendlyStatusTitle(phase: String) -> String {
        let p = normalizePhase(phase)
        if p.range(of: #"chat approval continue bridge denied"#, options: .regularExpression) != nil { return "Denied" }
        if p.contains("chat approval continue bridge") { return "Allowed" }
        if p.contains("chat work continue bridge") { return "Planning next steps" }
        if p.contains("user aborted") || p.contains("user_aborted") { return "Working" }
        if p.contains("memory flush failure suppressed") { return "Working" }
        if p.range(of: #"error|failed|timeout|aborted|run lost"#, options: .regularExpression) != nil,
           !p.contains("retrying") {
            return "Needs attention"
        }
        if p.range(of: #"gateway ws pairing required|gateway ws failed.*pairing"#, options: .regularExpression) != nil {
            return "Pairing required"
        }
        if p.contains("external content approval required") { return "Needs browsing approval" }
        if isOpeningPhase(p) { return "Thinking" }
        if isHttpFallbackPhase(p) { return "Recovering" }
        if p.range(of: #"saving|saved|done|completed"#, options: .regularExpression) != nil { return "Finalizing" }
        if let wake = capture(p, pattern: #"action plan receipt wake (.+)$"#) { return "Queued @\(wake)" }
        if let sub = capture(p, pattern: #"action plan receipt subagent (.+)$"#) { return "Sub-agent @\(sub)" }
        if p.range(of: #"^subagent spawned$|subagent spawned "#, options: .regularExpression) != nil { return "Working" }
        if p.contains("action plan receipt creates") { return "Created tasks" }
        if p.contains("action plan receipt updates") { return "Updated tasks" }
        if p.contains("action plan receipt artifacts") { return "Published artifacts" }
        if p.contains("computer use relay mirrored navigate") { return "Navigating browser" }
        if p.contains("computer use relay mirrored screenshot") { return "Capturing screenshot" }
        if p.range(of: #"^action plan started$|action plan started "#, options: .regularExpression) != nil {
            return "Applying action plan"
        }
        if p.range(of: #"preflight|queued|^starting$|^started$|client sent|connecting gateway|gateway ws connected|gateway started|^action plan applied$|action plan applied "#, options: .regularExpression) != nil {
            return "Thinking"
        }
        if p.range(of: #"session verbose|session model|runtime http model|^model |switching model|session model chat fit|model fallback"#, options: .regularExpression) != nil {
            return "Thinking"
        }
        if p.range(of: #"generating answer|agent run|lifecycle|heartbeat|end grace|runtime http finalize|streaming|model chain|fallback step|connecting runtime http"#, options: .regularExpression) != nil {
            return "Working"
        }
        return "Working"
    }

    private static func friendlyToolName(_ name: String?) -> String {
        let n = (name ?? "tool").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n == "sleep" || n == "sat_sleep" { return "Waiting" }
        if n == "openclaw" || n == "runtime" || n == "team-runtime" || n == "team_runtime" || n == "agent-runtime" || n == "agent_runtime" {
            return "Working"
        }
        if n.range(of: #"browser|computer_use|web|fetch|crawl|scrape"#, options: .regularExpression) != nil { return "Browsing" }
        if n.range(of: #"git|repo|branch|commit|push|pull|merge|rebase"#, options: .regularExpression) != nil { return "Working with git" }
        if n.range(of: #"write|edit|patch|apply|create|update|mkdir|move|delete|\brm\b"#, options: .regularExpression) != nil { return "Editing files" }
        if n.range(of: #"search|grep|rg|read|file|fs|list|glob|find|dir|memory"#, options: .regularExpression) != nil { return "Searching" }
        if n.range(of: #"task|agent|plan|session|subagent|update_plan"#, options: .regularExpression) != nil { return "Planning" }
        if n.range(of: #"exec|shell|terminal|process|code"#, options: .regularExpression) != nil { return "Running command" }
        return "Working"
    }

    private static func isCodexAppServerBookkeeping(_ value: String) -> Bool {
        let collapsed = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if collapsed.range(of: #"codex\s+app\s+server"#, options: .regularExpression) != nil { return true }
        if collapsed.range(of: #"^codex\b"#, options: .regularExpression) != nil,
           collapsed.range(of: #"\b(app\s+server|appserver|harness)\b"#, options: .regularExpression) != nil {
            return true
        }
        let last = collapsed.split(separator: " ").last.map(String.init) ?? ""
        return last == "item" || last == "items" || last == "usage" || last == "hook"
    }

    private static func normalizePhase(_ phase: String) -> String {
        phase
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "openclaw", with: "runtime")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ":", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func isOpeningPhase(_ p: String) -> Bool {
        if p.range(of: #"error|failed|timeout|aborted|run lost|pairing"#, options: .regularExpression) != nil { return false }
        if p.contains("action plan receipt") { return false }
        if p.range(of: #"^(queued|streaming|client sent|starting|started)$"#, options: .regularExpression) != nil { return true }
        if p.contains("streaming") { return true }
        if p.range(of: #"waiting for agent runtime gateway|agent runtime gateway warming|agent runtime gateway ready"#, options: .regularExpression) != nil { return true }
        if p.range(of: #"connecting gateway|gateway ws connected|gateway started|runtime connected|session verbose|preparing context"#, options: .regularExpression) != nil { return true }
        if p.contains("resume pending run") { return true }
        if p.range(of: #"session model chat fit|session model|switching model|^model |preflight|checking workspace"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func isHttpFallbackPhase(_ p: String) -> Bool {
        if p.range(of: #"error|failed|timeout|aborted|run lost|pairing"#, options: .regularExpression) != nil,
           !p.contains("retrying") {
            return false
        }
        return p.range(of: #"recovering|runtime http recovery|gateway ws recovered|polling fallback|connecting runtime http|runtime http model|runtime http retrying|runtime session reset http|runtime http no output skip|runtime http switching model|gateway ws skipped peer busy"#, options: .regularExpression) != nil
    }

    /// Server labels are often the raw phase. Only keep a short human phrase.
    private static func humanChipLabel(_ raw: String?) -> String? {
        let label = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !label.isEmpty, label.count <= 48 else { return nil }
        if label.contains(":") || label.contains("_") { return nil }
        if label.range(of: #"[0-9a-f]{8,}"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        let normalized = normalizePhase(label)
        if normalized.contains("lifecycle") || normalized.contains("agent run") { return nil }
        return label
    }

    private static func capture(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

struct ChatTraceItem: Identifiable, Codable, Equatable {
    let id: String
    let kind: String
    let phase: String
    let name: String?
    let detail: String?
    /// Server-computed chip copy. Activity `detail` is often an object, so this is the stable label.
    let label: String?
    /// Original `detail` payload. Artifact cards and connector chips read fields the display string drops.
    let detailValue: SATJSONValue?

    enum CodingKeys: String, CodingKey {
        case id
        case at
        case kind
        case phase
        case name
        case detail
        case label
    }

    init(
        id: String,
        kind: String,
        phase: String,
        name: String?,
        detail: String?,
        label: String? = nil,
        detailValue: SATJSONValue? = nil
    ) {
        self.id = id
        self.kind = kind
        self.phase = phase
        self.name = name
        self.detail = detail
        self.label = label
        self.detailValue = detailValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = Self.lossyScalar(container, .id)
        let at = Self.lossyScalar(container, .at)
        let label = Self.lossyScalar(container, .label)
        let kind = Self.lossyScalar(container, .kind) ?? "status"
        let phase = Self.lossyScalar(container, .phase) ?? (kind == "tool" ? "tool" : "status")
        let detailValue = Self.decodeJSONValue(container, .detail)
        self.id = decodedId ?? "\(at ?? UUID().uuidString)-\(kind)-\(phase)-\(label ?? "")"
        self.kind = kind
        self.phase = phase
        self.name = Self.lossyScalar(container, .name)
        self.detailValue = detailValue
        self.detail = Self.detailString(from: detailValue)
        self.label = label
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(phase, forKey: .phase)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(detail, forKey: .detail)
        try container.encodeIfPresent(label, forKey: .label)
    }

    /// Trace `detail` is `unknown` on the server (string, number, or tool/approval object).
    /// A type mismatch here used to reject the entire session history.
    private static func decodeJSONValue(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> SATJSONValue? {
        guard let value = try? container.decodeIfPresent(SATJSONValue.self, forKey: key) else { return nil }
        return value
    }

    private static func lossyScalar(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        guard let value = try? container.decodeIfPresent(SATJSONValue.self, forKey: key) else { return nil }
        return scalarString(from: value)
    }

    private static func detailString(from value: SATJSONValue?) -> String? {
        guard let value else { return nil }
        switch value {
        case .string, .bool, .number:
            return scalarString(from: value)
        case .object(let fields):
            for key in ["label", "message", "summary", "error", "headline", "text"] {
                if let text = scalarString(from: fields[key]) {
                    return clip(text)
                }
            }
            return nil
        case .array(let items):
            let joined = items.compactMap { detailString(from: $0) }.joined(separator: ", ")
            return joined.isEmpty ? nil : clip(joined)
        case .null:
            return nil
        }
    }

    private static func scalarString(from value: SATJSONValue?) -> String? {
        guard let value else { return nil }
        switch value {
        case .string(let raw):
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .bool(let flag):
            return String(flag)
        case .number(let number):
            if number.rounded() == number, number <= Double(Int.max), number >= Double(Int.min) {
                return String(Int(number))
            }
            return String(number)
        default:
            return nil
        }
    }

    private static func clip(_ text: String) -> String {
        text.count > 180 ? String(text.prefix(180)) : text
    }
}
