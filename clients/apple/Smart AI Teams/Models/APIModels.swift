import Foundation

struct SATUser: Codable, Equatable {
    let email: String
    let name: String?
    let picture: String?
}

struct WorkspaceRecord: Codable, Identifiable, Equatable {
    let id: String
    let tenantId: String?
    let workspaceName: String?
    let status: String?
    let customDomainUrl: String?
    let cloudRunUrl: String?

    /// User-facing label from onboarding; falls back to workspace id only when unset.
    var displayName: String {
        let named = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return named.isEmpty ? id : named
    }
}

struct MobileWorkspacesResponse: Decodable {
    let ok: Bool
    let ready: Bool?
    let email: String?
    let workspaces: [WorkspaceRecord]?
    let workspace: WorkspaceRecord?
    let tenantBaseUrl: String?
    let launchUrl: String?
}

struct MobileConfigResponse: Decodable {
    let ok: Bool
    let controlPlaneBaseUrl: String?
    let googleOAuthConfigured: Bool?
    let appleSignInConfigured: Bool?
    let googleNativeSignInConfigured: Bool?
    let googleIosClientId: String?
    let appleClientId: String?
    let minIosVersion: String?
    let urlScheme: String?
}

struct TenantLaunchTokenResponse: Decodable {
    let ok: Bool
    let workspaceId: String
    let tenantId: String
    let tenantBaseUrl: String
    let ssoToken: String
    let expiresInSeconds: Int
}

struct MobileExchangeResponse: Decodable {
    let ok: Bool
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: SATUser
    let tenantId: String?
}

struct TasksListResponse: Decodable {
    let ok: Bool
    let tasks: [TaskItem]
}

struct TaskItem: Codable, Identifiable, Equatable, Hashable {
    let id: String
    var title: String
    var status: String?
    var priority: String?
    var assigneeIds: [String]?
    var description: String?
    var projectId: String?
    var dueAt: String?
    var createdAt: String?
    var updatedAt: String?
    var history: [StatusEvent]?

    struct StatusEvent: Codable, Hashable {
        var createdAt: String
        var changes: [Change]
        struct Change: Codable, Hashable {
            var field: String
            var to: [String]
        }
    }

}

struct ProjectItem: Codable, Identifiable, Equatable, Hashable {
    let id: String
    var name: String
    var color: String?
    var prompt: String?
    var description: String?
    var teamIds: [String]?
    var updatedAt: String?
}

struct ProjectsListResponse: Decodable {
    let ok: Bool
    let projects: [ProjectItem]
}

struct WorkspaceSearchEntry: Decodable, Identifiable, Hashable {
    let path: String
    let name: String
    let kind: String?
    let bytes: Int?
    let updatedAt: String?

    var id: String { path }
}

struct WorkspaceSearchResponse: Decodable {
    let ok: Bool
    let entries: [WorkspaceSearchEntry]?
}

struct ProjectMutationResponse: Decodable {
    let ok: Bool
    let project: ProjectItem
}

struct TaskDetailResponse: Decodable {
    let ok: Bool
    let task: TaskItem
    let comments: [TaskComment]
}

struct TaskComment: Codable, Identifiable, Equatable {
    let id: String
    let taskId: String?
    let author: String?
    let content: String
    let createdAt: String?
}

struct ChatSessionsResponse: Decodable {
    let ok: Bool
    let sessions: [ChatSession]
}

struct ChatSession: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let agentId: String?
    let title: String?
    let sessionKey: String?
    let channelId: String?
    let channelName: String?
    var runtimeSessionKey: String? = nil
    var runtimeArchivedSessionKey: String? = nil

    // Mirrors the gateway session-key resolution used by the restore endpoint.
    var effectiveRuntimeKey: String {
        let agent = agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prefix = "agent:\(agent.isEmpty ? "main" : agent):"
        let runtime = runtimeSessionKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = runtime.isEmpty ? (sessionKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : runtime
        let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        if parts.count == 3 && parts[0].lowercased() == "agent" && !parts[1].isEmpty {
            return key.lowercased().hasPrefix(prefix.lowercased()) ? key : prefix + parts[2]
        }
        if key.lowercased().hasPrefix("channel:") { return prefix + (id.isEmpty ? "main" : "chat:" + id) }
        if parts.count >= 2 && parts[0].lowercased() == "chat" && !parts[1].isEmpty {
            return prefix + "chat:" + key.dropFirst(5)
        }
        return prefix + (id.isEmpty ? (key.isEmpty ? "main" : key) : "chat:" + id)
    }

    var isResetDirectChat: Bool {
        guard mode == "agent_main", channelId?.isEmpty != false, let agentId,
              sessionKey == "agent:\(agentId):main" else { return false }
        return runtimeSessionKey?.hasPrefix("agent:\(agentId):main:reset:") == true
    }

    func needsResetStatus(after checkedKey: String?) -> Bool {
        isResetDirectChat && checkedKey != effectiveRuntimeKey
    }

    var archivedRuntimeKey: String? {
        guard channelId?.isEmpty != false, let marker = runtimeArchivedSessionKey, !marker.isEmpty else { return nil }
        // The server recorded the effective key when OpenClaw refused this session.
        // A later reset assigns a new runtime key and invalidates the older marker.
        return marker == effectiveRuntimeKey ? marker : nil
    }

    var channelMemberAgentIds: [String]? = nil
    let mode: String?
    let lastMessageAt: String?
    let lastSnippet: String?
    let updatedAt: String?
    let createdAt: String?
    let isPinned: Bool?
    let isUnread: Bool?

    var isChannel: Bool {
        let cid = channelId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = channelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !cid.isEmpty && !name.isEmpty
    }

    var isSubchat: Bool {
        !isChannel && mode == "custom"
    }

    var isDirectDM: Bool {
        !isChannel && (mode == "agent_main" || mode == nil)
    }

    var displayTitle: String { displayTitle(mainAgentName: "Pip") }

    func displayTitle(mainAgentName: String) -> String {
        if isChannel {
            let raw = (channelName ?? title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = raw.replacingOccurrences(of: "^#+", with: "", options: .regularExpression)
            return name.isEmpty ? "Channel" : "#\(name)"
        }
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if isDirectDM, agentId == "main", ["", "main", "@main", "main agent"].contains(t.lowercased()) {
            return mainAgentName
        }
        if !t.isEmpty { return t }
        if let agentId, !agentId.isEmpty { return "@\(agentId)" }
        return "Conversation"
    }

    var subtitle: String {
        let snippet = lastSnippet?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !snippet.isEmpty { return snippet }
        if isChannel { return "Channel" }
        if isSubchat { return "Subchat" }
        return agentId.map { "Direct · \($0)" } ?? "Chat"
    }
}

struct ChatMessageRecord: Codable, Identifiable, Equatable {
    let id: String
    let sessionId: String?
    let role: String?
    let author: String?
    let text: String
    let createdAt: String?
    let runtimeTrace: [ChatTraceItem]?
    let runSegments: [ChatRunSegment]?
    let voiceTranscript: Bool?
    let voiceCallEvent: SATTalkCallEvent?

    private enum CodingKeys: String, CodingKey {
        case id
        case sessionId
        case role
        case author
        case text
        case createdAt
        case runtimeTrace
        case runSegments
        case voiceTranscript
        case voiceCallEvent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = Self.lossyString(container, .id)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (decodedId?.isEmpty == false ? decodedId : nil) ?? UUID().uuidString
        self.sessionId = Self.lossyString(container, .sessionId)
        self.role = Self.lossyString(container, .role)
        self.author = Self.lossyString(container, .author)
        self.text = Self.lossyString(container, .text) ?? ""
        self.createdAt = Self.lossyString(container, .createdAt)
        self.runtimeTrace = Self.lossyTraces(container, .runtimeTrace)
        self.runSegments = Self.lossySegments(container, .runSegments)
        voiceTranscript = try? container.decodeIfPresent(Bool.self, forKey: .voiceTranscript)
        voiceCallEvent = try? container.decodeIfPresent(SATTalkCallEvent.self, forKey: .voiceCallEvent)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(sessionId, forKey: .sessionId)
        try container.encodeIfPresent(role, forKey: .role)
        try container.encodeIfPresent(author, forKey: .author)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(runtimeTrace, forKey: .runtimeTrace)
        try container.encodeIfPresent(runSegments, forKey: .runSegments)
        try container.encodeIfPresent(voiceTranscript, forKey: .voiceTranscript)
        try container.encodeIfPresent(voiceCallEvent, forKey: .voiceCallEvent)
    }

    private static func lossyString(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
    }

    private static func lossyTraces(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> [ChatTraceItem]? {
        (try? container.decodeIfPresent([ChatTraceItem].self, forKey: key)) ?? nil
    }

    private static func lossySegments(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> [ChatRunSegment]? {
        (try? container.decodeIfPresent([ChatRunSegment].self, forKey: key)) ?? nil
    }
}

struct ChatSessionDetailResponse: Decodable {
    let ok: Bool
    let session: ChatSession
    let messages: [ChatMessageRecord]

    private enum CodingKeys: String, CodingKey {
        case ok
        case session
        case messages
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        session = try container.decode(ChatSession.self, forKey: .session)
        messages = Self.decodeMessages(from: container)
    }

    /// One undecodable row must not blank the thread.
    private static func decodeMessages(from container: KeyedDecodingContainer<CodingKeys>) -> [ChatMessageRecord] {
        guard var list = try? container.nestedUnkeyedContainer(forKey: .messages) else { return [] }
        var decoded: [ChatMessageRecord] = []
        while !list.isAtEnd {
            if let message = try? list.decode(ChatMessageRecord.self) {
                decoded.append(message)
                continue
            }
            guard (try? list.decode(SATJSONValue.self)) != nil else { break }
        }
        return decoded
    }
}

struct CreateChatSessionResponse: Decodable {
    let ok: Bool
    let session: ChatSession
    let reused: Bool?
}

struct MeetingItem: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let teamId: String?
    let title: String
    let scheduledAt: String?
    let status: String?
    let type: String?
    let participantIds: [String]?
    let messages: [MeetingMessage]?
    let createdAt: String?
    let updatedAt: String?

    var displayStatus: String {
        switch status {
        case "in_progress": "In progress"
        case "completed": "Completed"
        case "scheduled": "Scheduled"
        default: status?.capitalized ?? "Meeting"
        }
    }
}

struct MeetingMessage: Codable, Identifiable, Equatable, Hashable {
    let from: String
    let content: String
    let createdAt: String?

    var id: String {
        "\(from)-\(createdAt ?? "")-\(content.hashValue)"
    }
}

struct MeetingsListResponse: Decodable {
    let ok: Bool
    let meetings: [MeetingItem]
}

struct MeetingDetailResponse: Decodable {
    let ok: Bool
    let meeting: MeetingItem
}

struct PostMeetingMessageResponse: Decodable {
    let ok: Bool
    let meeting: MeetingItem?
    let runId: String?
}

struct ArtifactItem: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let agentId: String?
    let title: String
    let kind: String?
    let description: String?
    let url: String?
    let path: String?
    let mimeType: String?
    let tags: [String]?
    let projectId: String?
    let status: String?
    let visibility: String?
    let publicSlug: String?
    let publicUrl: String?
    let createdAt: String?
    let updatedAt: String?

    var isArchived: Bool { status == "archived" }
    var isPublic: Bool { visibility == "public" }

    var kindLabel: String {
        let k = (kind ?? "artifact").trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? "artifact" : k
    }
}

struct ArtifactsListResponse: Decodable {
    let ok: Bool
    let artifacts: [ArtifactItem]
}

struct MeetingRunPollResponse: Decodable {
    let ok: Bool
    let runId: String?
    let status: String?
    let cursor: Int?
    let events: [ChatRunEvent]?
    let done: Bool?
    let error: String?
}

struct StartRunResponse: Decodable {
    let ok: Bool
    let runId: String
    let immediateMessages: [ChatMessageRecord]?
}

struct StartChatRunResult: Equatable {
    let runId: String
    let immediateMessages: [ChatMessageRecord]
}

struct AgentsListResponse: Decodable {
    let ok: Bool
    let agents: [AgentSummary]
}

struct AgentSkillsResponse: Decodable {
    let ok: Bool
    let assigned: [String]?
    let inWorkspace: [String]?
    let skills: [String]?
}

struct AgentSummary: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String?
    let emoji: String?
    let role: String?
    let disabled: Bool?
    let connected: Bool?
    let sessionsCount: Int?
    let iconId: String?
    let iconColorId: String?
    let avatarUrl: String?
    let profileImageUrl: String?
    let imageUrl: String?

    init(
        id: String,
        name: String? = nil,
        emoji: String? = nil,
        role: String? = nil,
        disabled: Bool? = nil,
        connected: Bool? = nil,
        sessionsCount: Int? = nil,
        iconId: String? = nil,
        iconColorId: String? = nil,
        avatarUrl: String? = nil,
        profileImageUrl: String? = nil,
        imageUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.role = role
        self.disabled = disabled
        self.connected = connected
        self.sessionsCount = sessionsCount
        self.iconId = iconId
        self.iconColorId = iconColorId
        self.avatarUrl = avatarUrl
        self.profileImageUrl = profileImageUrl
        self.imageUrl = imageUrl
    }

    var displayName: String {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? id : n
    }

    var isOnline: Bool { connected == true }

    var profileImageURL: URL? {
        for raw in [avatarUrl, profileImageUrl, imageUrl] {
            let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let url = URL(string: cleaned),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }
            return url
        }
        return nil
    }

    func applyingProfile(name: String?, iconId: String?, iconColorId: String?) -> AgentSummary {
        func nonempty(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return AgentSummary(
            id: id,
            name: nonempty(name) ?? self.name,
            emoji: emoji,
            role: role,
            disabled: disabled,
            connected: connected,
            sessionsCount: sessionsCount,
            iconId: nonempty(iconId) ?? self.iconId,
            iconColorId: nonempty(iconColorId) ?? self.iconColorId,
            avatarUrl: avatarUrl,
            profileImageUrl: profileImageUrl,
            imageUrl: imageUrl
        )
    }

    func replacing(disabled: Bool) -> AgentSummary {
        AgentSummary(
            id: id,
            name: name,
            emoji: emoji,
            role: role,
            disabled: disabled,
            connected: connected,
            sessionsCount: sessionsCount,
            iconId: iconId,
            iconColorId: iconColorId,
            avatarUrl: avatarUrl,
            profileImageUrl: profileImageUrl,
            imageUrl: imageUrl
        )
    }
}

struct AgentFileMeta: Decodable, Equatable {
    let path: String
    let bytes: Int?
    let modifiedAt: String?
}

struct AgentDetailResponse: Decodable {
    let ok: Bool
    let id: String
    var name: String? = nil
    var iconId: String? = nil
    var iconColorId: String? = nil
    let connected: Bool?
    let modelOverride: String?
    let defaultModel: String?
    let effectiveModel: String?
    let fallbackOverride: String?
    let defaultFallback: String?
    let effectiveFallback: String?
    let voiceId: String?
    let soul: String?
    let agentsMd: String?
    let identityMd: String?
    let memoryFiles: [AgentFileMeta]?
    let sessions: [AgentFileMeta]?
}

struct ToolsSkillsResponse: Decodable {
    let ok: Bool
    let openclaw: ToolsSkillsOpenClaw?
}

struct ToolsSkillsOpenClaw: Decodable {
    let responsesEnabled: Bool?
    let telegramEnabled: Bool?
    let hooksEnabled: Bool?
    let modelRouting: String?
    let gatewayModel: ToolsSkillsGatewayModel?
}

struct ToolsSkillsGatewayModel: Decodable {
    let primary: String?
    let fallbacks: [String]?
}

struct LiveModelCatalogResponse: Decodable {
    let ok: Bool
    let models: [String]?
    let providers: LiveModelProviders?
}

struct LiveModelProviders: Decodable {
    let codexSubscription: LiveModelProviderInfo?
    let openai: LiveModelProviderInfo?
    let googleGemini: LiveModelProviderInfo?
    let anthropic: LiveModelProviderInfo?
    let openrouter: LiveModelProviderInfo?
}

struct LiveModelProviderInfo: Decodable {
    let connected: Bool?
    let source: String?
    let models: [String]?
    let error: String?
    let credential: LiveModelCredentialInfo?
}

struct LiveModelCredentialInfo: Decodable {
    let envSet: Bool?
    let secretSet: Bool?
    let activeSource: String?
    let byokActive: Bool?
}

struct SATSimpleOkResponse: Decodable {
    let ok: Bool
    let error: String?
}

struct VoiceCatalogResponse: Decodable {
    let ok: Bool
    let voices: [VoiceOption]?
    let enabled: Bool?
}

struct VoiceOption: Decodable, Identifiable, Hashable {
    let voiceId: String
    let name: String?

    enum CodingKeys: String, CodingKey {
        case voiceId = "voice_id"
        case name
    }

    var id: String { voiceId }
    var label: String {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? voiceId : n
    }
}

struct PatchAgentModelResponse: Decodable {
    let ok: Bool
    let effectiveModel: String?
    let effectiveFallback: String?
    let modelOverride: String?
    let fallbackOverride: String?
}

struct FSWriteResponse: Decodable {
    let ok: Bool
    let error: String?
}

struct CreateAgentResponse: Decodable {
    let ok: Bool
    let agentId: String
}

struct PatchAgentResponse: Decodable {
    let ok: Bool
    let disabled: Bool?
}

struct NotificationsResponse: Decodable {
    let ok: Bool
    let notifications: [SATNotification]
}

struct SATNotification: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let to: String?
    let from: String?
    let text: String?
    let taskId: String?
    let commentId: String?
    let createdAt: String?
    let readAt: String?

    var isUnread: Bool { readAt == nil || readAt?.isEmpty == true }
}

enum ChatDeliveryError: LocalizedError {
    case unconfirmed, bindingChanged
    var errorDescription: String? {
        switch self {
        case .unconfirmed: "Couldn’t confirm this reply. Check the thread before sending again."
        case .bindingChanged: "The active chat changed. Reopen the thread to continue."
        }
    }
}

struct ChatRunPollResponse: Decodable {
    let ok: Bool
    let runId: String
    let status: String?
    let cursor: Int?
    let events: [ChatRunEvent]?
    let done: Bool?
    var terminalEvent: ChatRunEvent? {
        if status == "error" { return ChatRunEvent(kind: "done", ok: false) }
        if status == "done" { return ChatRunEvent(kind: "done", ok: true) }
        return events?.last(where: { $0.kind == "done" || $0.kind == "error" })
    }
}

struct ChatRunEvent: Decodable {
    let kind: String
    let at: String?
    let delta: String?
    let error: String?
    let ok: Bool?
    let phase: String?
    let name: String?
    let tool: String?
    let message: String?
    let code: String?

    init(
        kind: String,
        at: String? = nil,
        delta: String? = nil,
        error: String? = nil,
        ok: Bool? = nil,
        phase: String? = nil,
        name: String? = nil,
        tool: String? = nil,
        message: String? = nil,
        code: String? = nil
    ) {
        self.kind = kind
        self.at = at
        self.delta = delta
        self.error = error
        self.ok = ok
        self.phase = phase
        self.name = name
        self.tool = tool
        self.message = message
        self.code = code
    }
}
