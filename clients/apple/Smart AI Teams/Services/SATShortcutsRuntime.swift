import Foundation

enum SATShortcutsRuntime {
    private static let cpKeychainService = "com.smartaiteam.controlplane"

    struct Context {
        let workspaceName: String
        let api: TenantAPI
    }

    static func activeContext() async throws -> Context {
        guard let workspaceId = UserDefaults.standard.string(forKey: AppConfig.Keys.selectedWorkspaceId),
              let creds = TenantCredentialStore.load(workspaceId: workspaceId),
              let base = URL(string: creds.tenantBaseURL)
        else {
            throw SATShortcutError.notSignedIn
        }

        let api = TenantAPI(baseURL: base, accessToken: creds.accessToken, refreshBearer: nil)

        do {
            try await api.validateSession()
        } catch {
            let refreshed = try await TenantAPI.refresh(baseURL: base, refreshToken: creds.refreshToken)
            try TenantCredentialStore.save(
                TenantCredentials(
                    workspaceId: workspaceId,
                    tenantBaseURL: creds.tenantBaseURL,
                    accessToken: refreshed.accessToken,
                    refreshToken: refreshed.refreshToken
                )
            )
            api.updateAccessToken(refreshed.accessToken)
        }

        let workspaceName = UserDefaults.standard.string(forKey: SATAppNavigation.workspaceDisplayNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let label = (workspaceName?.isEmpty == false) ? workspaceName! : "your workspace"
        return Context(workspaceName: label, api: api)
    }

    static func fetchAgentEntities() async throws -> [AgentEntity] {
        let ctx = try await activeContext()
        let agents = try await ctx.api.fetchAgents().filter { $0.disabled != true }
        return agents.map { AgentEntity(id: $0.id, title: $0.displayName, subtitle: $0.role) }
    }

    static func pingAgent(id: String, message: String?) async throws -> String {
        let ctx = try await activeContext()
        let agentId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agentId.isEmpty else { throw SATShortcutError.invalidInput("Agent is required.") }
        try await ctx.api.pingAgent(id: agentId, message: message)
        return "Pinged @\(agentId) in \(ctx.workspaceName)."
    }

    static func summarizeOpenTasks(limit: Int = 12) async throws -> String {
        let ctx = try await activeContext()
        let tasks = try await ctx.api.fetchTasks()
        let open = tasks.filter { ($0.status ?? "") != "done" }
        if open.isEmpty { return "No open tasks in \(ctx.workspaceName)." }
        let lines = open.prefix(limit).map { task in
            let status = task.status ?? "open"
            return "• \(task.title) (\(status))"
        }
        var text = "Open tasks (\(min(open.count, limit)) of \(open.count)):\n" + lines.joined(separator: "\n")
        if open.count > limit {
            text += "\n…and \(open.count - limit) more."
        }
        return text
    }

    static func sendAgentMessage(agentId: String, text: String) async throws -> String {
        let ctx = try await activeContext()
        let agent = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agent.isEmpty else { throw SATShortcutError.invalidInput("Agent is required.") }
        guard !prompt.isEmpty else { throw SATShortcutError.invalidInput("Message is required.") }

        let session = try await ctx.api.createChatSession(agentId: agent, mode: "agent_main")
        let runId = try await ctx.api.startChatRun(sessionId: session.id, text: prompt)

        var cursor = 0
        var output = ""
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            let poll = try await ctx.api.pollRun(runId: runId, cursor: cursor)
            cursor = poll.cursor ?? cursor
            for event in poll.events ?? [] {
                if event.kind == "text_delta", let delta = event.delta {
                    output += delta
                }
                if event.kind == "error" {
                    throw SATShortcutError.apiFailed(event.error ?? "Agent run failed.")
                }
            }
            if poll.done == true { break }
            try await Task.sleep(for: .milliseconds(450))
        }

        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "@\(agent) finished without text output." }
        return trimmed
    }
}

enum SATShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case notSignedIn
    case invalidInput(String)
    case apiFailed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn:
            "Sign in to Smart AI Teams and pick a workspace in the app first."
        case .invalidInput(let message):
            LocalizedStringResource(stringLiteral: message)
        case .apiFailed(let message):
            LocalizedStringResource(stringLiteral: message)
        }
    }
}
