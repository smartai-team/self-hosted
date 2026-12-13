import Foundation

private struct VoiceAgentsStatusResponse: Decodable, Sendable {
    let ok: Bool
    let enabled: Bool?
}

struct TenantAPI {
    let baseURL: URL
    private var client: APIClient
    var studio: SATStudioAPI { SATStudioAPI(client: client) }

    init(
        baseURL: URL,
        accessToken: String,
        refreshBearer: (@MainActor () async throws -> String?)? = nil,
        urlSession: URLSession = SATURLSession.shared,
        authorizedCache: SATAuthorizedCacheAccess? = nil
    ) {
        self.baseURL = baseURL
        self.client = APIClient(
            baseURL: baseURL,
            bearerToken: accessToken,
            refreshBearer: refreshBearer,
            urlSession: urlSession,
            authorizedCache: authorizedCache
        )
    }

    @MainActor
    func cachedChatSessions() -> [ChatSession]? {
        let response: ChatSessionsResponse? = client.cachedRead("/api/chat/sessions")
        return response?.sessions
    }

    @MainActor
    func cachedChatSession(id: String) -> ChatSessionDetailResponse? {
        client.cachedRead("/api/chat/sessions/\(SATPathEncoding.encodePathComponent(id))")
    }

    func updateAccessToken(_ token: String) {
        client.bearerToken = token
    }

    @MainActor
    static func exchangeSSO(baseURL: URL, ssoToken: String, urlSession: URLSession = SATURLSession.shared,
                            wakePolicy: SATWorkspaceWakePolicy = SATWorkspaceWakePolicy(),
                            beforeAttempt: () throws -> Void = {},
                            onWaiting: (Int) -> Void = { _ in }) async throws -> MobileExchangeResponse {
        let client = APIClient(baseURL: baseURL, bearerToken: nil, refreshBearer: nil, urlSession: urlSession, bodyEncoder: .camelCase)
        struct Body: Encodable { let ssoToken: String }
        let requestID = UUID().uuidString
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        let began = ContinuousClock.now
        do {
            let result: MobileExchangeResponse = try await wakePolicy.run(onWaiting: onWaiting) { timeout, attempt in
                try beforeAttempt()
                await SATAgentProfileDiagnostics.shared.record(stage: "workspace_open.exchange", outcome: "start", request: requestID, scope: scope,
                    elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["attempt": String(attempt)])
                do {
                    let response: MobileExchangeResponse = try await client.request("/auth/mobile/exchange", method: "POST", body: Body(ssoToken: ssoToken), retryOnUnauthorized: false, diagnosticID: requestID, timeout: timeout)
                    return response
                } catch {
                    let code = error is SATWorkspaceWakeError ? "startup_not_accepted" : SATAgentProfileDiagnostics.errorCode(error)
                    await SATAgentProfileDiagnostics.shared.record(stage: "workspace_open.exchange", outcome: "failure", request: requestID, scope: scope,
                        elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["attempt": String(attempt), "code": code])
                    throw error
                }
            }
            await SATAgentProfileDiagnostics.shared.record(stage: "workspace_open.exchange", outcome: "success", request: requestID, scope: scope,
                elapsed: SATAgentProfileDiagnostics.elapsed(since: began))
            return result
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "workspace_open", outcome: "failure", request: requestID, scope: scope,
                elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": error is SATWorkspaceWakeError ? "startup_deadline" : SATAgentProfileDiagnostics.errorCode(error)])
            throw error
        }
    }

    static func refresh(baseURL: URL, refreshToken: String, urlSession: URLSession = SATURLSession.shared) async throws -> MobileExchangeResponse {
        let client = APIClient(baseURL: baseURL, bearerToken: nil, refreshBearer: nil, urlSession: urlSession, bodyEncoder: .camelCase)
        struct Body: Encodable { let refreshToken: String }
        return try await client.request("/auth/mobile/refresh", method: "POST", body: Body(refreshToken: refreshToken), retryOnUnauthorized: false)
    }

    static func logout(baseURL: URL, refreshToken: String?) async {
        let client = APIClient(baseURL: baseURL, bearerToken: nil, refreshBearer: nil, bodyEncoder: .camelCase)
        struct Body: Encodable { let refreshToken: String? }
        try? await client.requestVoid(
            "/auth/mobile/logout",
            method: "POST",
            body: Body(refreshToken: refreshToken),
            retryOnUnauthorized: false
        )
    }

    func fetchAgentReadiness(timeout: TimeInterval = 3, diagnosticID: String? = nil) async throws -> SATAgentReadiness {
        try await client.request("/api/health/ready", retryOnUnauthorized: false, diagnosticID: diagnosticID, timeout: min(3, max(0.01, timeout)))
    }

    func validateSession(expectedEmail: String? = nil, expectedTenantID: String? = nil) async throws {
        struct Resp: Decodable { let ok: Bool; let user: SATUser?; let tenantId: String? }
        let response: Resp = try await client.request("/auth/mobile/session")
        guard response.ok else { throw APIError.http(status: 401, message: "Please sign in again.", code: "UNAUTHORIZED") }
        if let email = expectedEmail,
           response.user?.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != email.lowercased() {
            throw APIError.http(status: 403, message: "Please sign in to this workspace again.", code: "TENANT_PRINCIPAL_MISMATCH")
        }
        if let tenantID = expectedTenantID, response.tenantId != tenantID {
            throw APIError.http(status: 403, message: "Please reopen this workspace.", code: "TENANT_MISMATCH")
        }
    }

    func factoryAvailable() async throws -> Bool {
        let response: SATFactoryAccess = try await client.request("/api/factories?view=assignees")
        return response.ok
    }

    func fetchFactories() async throws -> SATFactoryWorkspace {
        try await client.request("/api/factories")
    }

    func saveFactory(_ settings: SATFactorySettings, existing: SATFactory?) async throws -> SATFactory {
        let request = SATFactorySave(settings: settings, revision: existing?.revision)
        let response: SATFactoryResponse
        if let existing {
            response = try await client.request("/api/factories/\(SATPathEncoding.encodePathComponent(existing.id))", method: "PATCH", body: request)
        } else {
            response = try await client.request("/api/factories", method: "POST", body: request)
        }
        return response.factory
    }

    func saveFactorySchedule(_ factory: SATFactory, cadence: SATFactoryCadence) async throws -> SATFactory {
        let response: SATFactoryResponse = try await client.request(
            "/api/factories/\(SATPathEncoding.encodePathComponent(factory.id))/schedule", method: "PUT",
            body: SATFactoryScheduleSave(cadence: cadence, revision: factory.revision)
        )
        return response.factory
    }

    func fetchFactoryEvidence(factoryID: String, ticketID: String) async throws -> SATFactoryEvidence {
        let factory = SATPathEncoding.encodePathComponent(factoryID)
        let ticket = SATPathEncoding.encodePathComponent(ticketID)
        return try await client.request("/api/factories/\(factory)/ticket/\(ticket)/results")
    }

    func fetchTasks() async throws -> [TaskItem] {
        let resp: TasksListResponse = try await client.request("/api/tasks")
        return resp.tasks
    }

    func fetchTask(id: String) async throws -> TaskDetailResponse {
        try await client.request("/api/tasks/\(SATPathEncoding.encodePathComponent(id))")
    }

    func createTask(
        title: String,
        description: String? = nil,
        status: String = "inbox",
        priority: String = "p2",
        assigneeIds: [String] = [],
        projectId: String? = nil,
        dueAt: String? = nil
    ) async throws -> TaskItem {
        struct Body: Encodable {
            let title: String
            let description: String?
            let status: String
            let priority: String
            let assigneeIds: [String]
            let projectId: String?
            let dueAt: String?
        }
        struct Resp: Decodable { let ok: Bool; let task: TaskItem }
        let resp: Resp = try await client.request(
            "/api/tasks",
            method: "POST",
            body: Body(
                title: title,
                description: description,
                status: status,
                priority: priority,
                assigneeIds: assigneeIds,
                projectId: projectId,
                dueAt: dueAt
            )
        )
        return resp.task
    }

    func fetchProjects() async throws -> [ProjectItem] {
        let resp: ProjectsListResponse = try await client.request("/api/projects")
        return resp.projects
    }

    func searchWorkspaceFiles(query: String, limit: Int = 10) async throws -> [WorkspaceSearchEntry] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let resp: WorkspaceSearchResponse = try await client.request(
            "/api/fs/__snapshot__?op=search&limit=\(limit)&q=\(encoded)"
        )
        return (resp.entries ?? []).map { entry in
            WorkspaceSearchEntry(
                path: SATWorkspaceFileRules.normalizeBrowsePath(entry.path),
                name: entry.name,
                kind: entry.kind,
                bytes: entry.bytes,
                updatedAt: entry.updatedAt
            )
        }
    }

    func uploadWorkspaceSnapshotFile(path: String, contentBase64: String) async throws {
        struct Body: Encodable {
            let op: String = "upload"
            let p: String
            let contentBase64: String
        }
        struct Resp: Decodable { let ok: Bool; let error: String? }
        let resp: Resp = try await client.request(
            "/api/fs/__snapshot__",
            method: "POST",
            body: Body(p: path, contentBase64: contentBase64)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Upload failed", code: nil)
        }
    }

    func createProject(
        name: String,
        color: String = "#64748b",
        prompt: String = "",
        teamIds: [String] = []
    ) async throws -> ProjectItem {
        struct Body: Encodable {
            let name: String
            let color: String
            let prompt: String
            let description: String
            let teamIds: [String]
        }
        let resp: ProjectMutationResponse = try await client.request(
            "/api/projects",
            method: "POST",
            body: Body(
                name: name,
                color: color,
                prompt: prompt,
                description: prompt,
                teamIds: teamIds
            )
        )
        return resp.project
    }

    func updateProject(
        id: String,
        name: String,
        color: String,
        prompt: String,
        teamIds: [String] = []
    ) async throws -> ProjectItem {
        struct Body: Encodable {
            let name: String
            let color: String
            let prompt: String
            let description: String
            let teamIds: [String]
        }
        let resp: ProjectMutationResponse = try await client.request(
            "/api/projects/\(SATPathEncoding.encodePathComponent(id))",
            method: "PUT",
            body: Body(
                name: name,
                color: color,
                prompt: prompt,
                description: prompt,
                teamIds: teamIds
            )
        )
        return resp.project
    }

    func patchTask(id: String, patch: TaskPatch) async throws -> TaskItem {
        struct Resp: Decodable { let ok: Bool; let task: TaskItem }
        let resp: Resp = try await client.request(
            "/api/tasks/\(SATPathEncoding.encodePathComponent(id))",
            method: "PATCH",
            body: patch
        )
        return resp.task
    }

    func patchTask(id: String, status: String) async throws -> TaskItem {
        try await patchTask(id: id, patch: TaskPatch(status: status))
    }

    func deleteTask(id: String) async throws {
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/tasks/\(SATPathEncoding.encodePathComponent(id))",
            method: "DELETE"
        )
    }

    func addComment(taskId: String, content: String) async throws {
        struct Body: Encodable { let content: String; let author: String = "human" }
        try await client.requestVoid(
            "/api/tasks/\(SATPathEncoding.encodePathComponent(taskId))/comments",
            method: "POST",
            body: Body(content: content)
        )
    }

    func fetchChatSessions() async throws -> [ChatSession] {
        let resp: ChatSessionsResponse = try await client.request("/api/chat/sessions")
        return resp.sessions
    }

    func fetchChatSession(id: String) async throws -> ChatSessionDetailResponse {
        try await client.request("/api/chat/sessions/\(SATPathEncoding.encodePathComponent(id))")
    }

    func patchChatSession(id: String, isPinned: Bool? = nil, isUnread: Bool? = nil) async throws -> ChatSession {
        struct Body: Encodable {
            let isPinned: Bool?
            let isUnread: Bool?
        }
        struct Resp: Decodable { let ok: Bool; let session: ChatSession }
        let resp: Resp = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(id))",
            method: "PATCH",
            body: Body(isPinned: isPinned, isUnread: isUnread)
        )
        return resp.session
    }

    func updateChatChannelMembers(channelId: String, memberAgentIds: [String]) async throws -> ChatSession {
        struct Body: Encodable {
            let memberAgentIds: [String]
        }
        struct Resp: Decodable {
            let ok: Bool
            let session: ChatSession
        }
        let resp: Resp = try await client.request(
            "/api/chat/channels/\(SATPathEncoding.encodePathComponent(channelId))",
            method: "PATCH",
            body: Body(memberAgentIds: memberAgentIds)
        )
        return resp.session
    }

    func updateChatMessageText(sessionId: String, messageId: String, text: String) async throws -> ChatMessageRecord {
        struct Body: Encodable {
            let text: String
        }
        struct Resp: Decodable {
            let ok: Bool
            let message: ChatMessageRecord
        }
        let resp: Resp = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(sessionId))/messages/\(SATPathEncoding.encodePathComponent(messageId))",
            method: "PATCH",
            body: Body(text: text)
        )
        return resp.message
    }

    func deleteChatSession(id: String) async throws {
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(id))",
            method: "DELETE"
        )
    }

    func createChatSession(
        agentId: String,
        mode: String = "agent_main",
        title: String? = nil,
        channelName: String? = nil
    ) async throws -> ChatSession {
        struct Body: Encodable {
            let agentId: String
            let mode: String?
            let title: String?
            let channelName: String?
        }
        let resp: CreateChatSessionResponse = try await client.request(
            "/api/chat/sessions",
            method: "POST",
            body: Body(
                agentId: agentId,
                mode: channelName == nil ? mode : nil,
                title: title,
                channelName: channelName
            )
        )
        return resp.session
    }

    func fetchMeetings() async throws -> [MeetingItem] {
        let resp: MeetingsListResponse = try await client.request("/api/teams/meetings")
        return resp.meetings
    }

    func createMeeting(
        title: String,
        participantIds: [String],
        scheduledAt: String? = nil,
        status: String = "scheduled"
    ) async throws -> MeetingItem {
        struct Body: Encodable {
            let title: String
            let participantIds: [String]
            let scheduledAt: String
            let type: String
            let status: String
        }
        let when = scheduledAt ?? SATDateFormat.encodeISO(Date())
        let resp: MeetingDetailResponse = try await client.request(
            "/api/teams/meetings",
            method: "POST",
            body: Body(
                title: title,
                participantIds: participantIds,
                scheduledAt: when,
                type: "text",
                status: status
            )
        )
        return resp.meeting
    }

    func fetchMeeting(id: String) async throws -> MeetingItem {
        let resp: MeetingDetailResponse = try await client.request(
            "/api/teams/meetings/\(SATPathEncoding.encodePathComponent(id))"
        )
        return resp.meeting
    }

    func postMeetingMessage(meetingId: String, content: String) async throws -> PostMeetingMessageResponse {
        struct Body: Encodable { let from: String = "human"; let content: String }
        return try await client.request(
            "/api/teams/meetings/\(SATPathEncoding.encodePathComponent(meetingId))/messages",
            method: "POST",
            body: Body(content: content)
        )
    }

    func pollMeetingRun(runId: String, cursor: Int) async throws -> MeetingRunPollResponse {
        try await client.request(
            "/api/teams/meetings/runs/\(SATPathEncoding.encodePathComponent(runId))?cursor=\(cursor)"
        )
    }

    func startChatRun(sessionId: String, text: String) async throws -> String {
        let result = try await startChatRunDetailed(sessionId: sessionId, text: text)
        return result.runId
    }

    func archivedStatus(of session: ChatSession) async throws -> Bool {
        struct Status: Decodable { let ok: Bool; let archived: Bool; let runtimeKey: String? }
        let status: Status = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(session.id))/runtime-archive", timeout: 12)
        guard status.ok else { throw APIError.decode }
        if let key = status.runtimeKey {
            guard key == session.effectiveRuntimeKey else { throw ChatDeliveryError.bindingChanged }
        } else {
            // Older servers don't echo the key. Check which binding the status described.
            let fresh = try await fetchChatSession(id: session.id)
            guard fresh.session.effectiveRuntimeKey == session.effectiveRuntimeKey else { throw ChatDeliveryError.bindingChanged }
        }
        return status.archived
    }

    func restoreChat(sessionId: String, runtimeKey: String) async throws {
        struct Restore: Encodable { let runtimeKey: String }
        struct Result: Decodable { let ok: Bool; let archived: Bool }
        let result: Result = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(sessionId))/runtime-archive",
            method: "POST", body: Restore(runtimeKey: runtimeKey), retryOnUnauthorized: false, timeout: 27)
        guard result.ok && !result.archived else { throw APIError.decode }
    }

    func startChatRunDetailed(
        sessionId: String,
        text: String,
        supportsVisuals: Bool = false,
        model: String? = nil,
        continuation: Bool = false,
        continuationSourceMessageId: String? = nil
    ) async throws -> StartChatRunResult {
        struct Body: Encodable {
            let text: String
            let continuation: Bool?
            let continuationSourceMessageId: String?
            let responseFormat: String?
            let model: String?

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(text, forKey: .text)
                try container.encodeIfPresent(continuation, forKey: .continuation)
                try container.encodeIfPresent(continuationSourceMessageId, forKey: .continuationSourceMessageId)
                try container.encodeIfPresent(responseFormat, forKey: .responseFormat)
                try container.encodeIfPresent(model, forKey: .model)
            }

            private enum CodingKeys: String, CodingKey {
                case text
                case continuation
                case continuationSourceMessageId
                case responseFormat
                case model
            }
        }
        let resp: StartRunResponse = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(sessionId))/runs",
            method: "POST",
            body: Body(
                text: text,
                continuation: continuation ? true : nil,
                continuationSourceMessageId: continuation ? continuationSourceMessageId : nil,
                responseFormat: supportsVisuals && !continuation ? SATChatVisuals.responseFormat : nil,
                model: continuation ? nil : model
            )
        )
        return StartChatRunResult(runId: resp.runId, immediateMessages: resp.immediateMessages ?? [])
    }

    func resolveConnectorApproval(id: String, decision: String) async throws -> SATConnectorApprovalResolveResponse {
        struct Body: Encodable { let decision: String }
        return try await client.request(
            "/api/connectors/approvals/\(SATPathEncoding.encodePathComponent(id))/resolve",
            method: "POST",
            body: Body(decision: decision)
        )
    }

    func pollRun(runId: String, cursor: Int) async throws -> ChatRunPollResponse {
        try await client.request("/api/chat/runs/\(SATPathEncoding.encodePathComponent(runId))?cursor=\(cursor)")
    }

    func resolvePipMention() async throws -> String {
        struct Response: Decodable { let agentId: String }
        let response: Response = try await client.request("/api/agents/resolve-mention/pip")
        return response.agentId
    }

    func fetchAgents(forceProfileRefresh: Bool = false) async throws -> [AgentSummary] {
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        let request = UUID().uuidString
        let start = ProcessInfo.processInfo.systemUptime
        await MainActor.run { SATAgentIdentityDirectory.shared.prepare(scope: scope) }
        let listToken = await MainActor.run { SATAgentIdentityDirectory.shared.readToken(id: "__roster__", scope: scope) }
        await SATAgentProfileDiagnostics.shared.record(stage: "agents.list", outcome: "start", request: request, scope: scope)
        do {
        guard listToken != nil else { throw CancellationError() }
        let resp: AgentsListResponse = try await client.request("/api/agents", diagnosticID: request)
        let agents = resp.agents
        let pendingBackfill = await MainActor.run { () -> [AgentSummary]? in
            guard let listToken, SATAgentIdentityDirectory.shared.isCurrent(listToken) else { return nil }
            SATAgentIdentityDirectory.shared.ingest(agents, scope: scope)
            return SATAgentIdentityDirectory.shared.beginBackfill(agents, scope: scope, force: forceProfileRefresh)
        }
        guard let backfill = pendingBackfill else { throw CancellationError() }
        await SATAgentProfileDiagnostics.shared.record(stage: "agents.list", outcome: "success", request: request, scope: scope,
            elapsed: ProcessInfo.processInfo.systemUptime - start, fields: ["count": String(agents.count), "backfillCount": String(backfill.count)])
        if !backfill.isEmpty {
            let api = self
            Task {
                await api.backfillSavedIdentities(backfill)
            }
        }
        return agents
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "agents.list", outcome: "failure", request: request, scope: scope,
                elapsed: ProcessInfo.processInfo.systemUptime - start, fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            throw error
        }
    }

    /// GET /api/agents/:id is where a custom profile color is stored. The list can lag behind it.
    private func backfillSavedIdentities(_ agents: [AgentSummary]) async {
        let width = 4
        var index = 0
        await withTaskGroup(of: Void.self) { group in
            func enqueueNext() {
                guard index < agents.count else { return }
                let id = agents[index].id
                index += 1
                group.addTask {
                    do { _ = try await self.fetchAgent(id: id) }
                    catch { /* fetchAgent records the failure and makes the profile eligible for retry. */ }
                }
            }
            for _ in 0..<min(width, agents.count) {
                enqueueNext()
            }
            while await group.next() != nil {
                enqueueNext()
            }
        }
    }

    func fetchAgentSkillCommandNames(agentId: String) async throws -> [String] {
        let id = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return [] }
        let resp: AgentSkillsResponse = try await client.request(
            "/api/agents/\(SATPathEncoding.encodePathComponent(id))/skills"
        )
        let assigned = resp.assigned ?? resp.skills ?? []
        let inWorkspace = resp.inWorkspace ?? []
        var seen = Set<String>()
        var merged: [String] = []
        for raw in assigned + inWorkspace {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let key = name.lowercased()
            guard seen.insert(key).inserted else { continue }
            merged.append(name)
        }
        return merged.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func fetchTeams() async throws -> [TeamItem] {
        let resp: TeamsListResponse = try await client.request("/api/teams")
        return resp.teams
    }

    func createTeam(id: String, name: String, members: [String], lead: String?) async throws -> TeamItem {
        struct Body: Encodable {
            let id: String
            let name: String?
            let members: [String]
            let lead: String?
        }
        struct Resp: Decodable {
            let ok: Bool
            let team: TeamItem?
            let error: String?
        }
        let resp: Resp = try await client.request(
            "/api/teams",
            method: "POST",
            body: Body(
                id: id,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name,
                members: members,
                lead: lead?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? lead : nil
            )
        )
        guard resp.ok, let team = resp.team else {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to create team", code: nil)
        }
        return team
    }

    func updateTeam(id: String, name: String, members: [String], lead: String?) async throws -> TeamItem {
        struct Body: Encodable {
            let name: String?
            let members: [String]
            let lead: String?

            enum CodingKeys: String, CodingKey {
                case name
                case members
                case lead
            }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(name, forKey: .name)
                try container.encode(members, forKey: .members)
                if let lead {
                    try container.encode(lead, forKey: .lead)
                } else {
                    try container.encodeNil(forKey: .lead)
                }
            }
        }
        struct Resp: Decodable {
            let ok: Bool
            let team: TeamItem?
            let error: String?
        }
        let resp: Resp = try await client.request(
            "/api/teams/\(SATPathEncoding.encodePathComponent(id))",
            method: "PUT",
            body: Body(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name,
                members: members,
                lead: lead?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? lead : nil
            )
        )
        guard resp.ok, let team = resp.team else {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to update team", code: nil)
        }
        return team
    }

    func fetchAgentsMd() async throws -> String {
        let resp: AgentsMdResponse = try await client.request("/api/team/agents-md")
        return resp.content ?? ""
    }

    func fetchCronJobs() async throws -> CronListResponse {
        try await client.request("/api/cron")
    }

    func fetchCronStatus(jobId: String) async throws -> PulseStatusResponse {
        // Encode a query value, including delimiters that urlQueryAllowed permits.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let encoded = jobId.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let response: PulseStatusResponse = try await client.request("/api/cron/status?jobId=\(encoded)")
        guard response.ok else { throw APIError.decode }
        return response
    }

    func fetchWorkflows() async throws -> [SATWorkflow] {
        let response: SATWorkflowsResponse = try await client.request("/api/workflows")
        guard response.ok else { throw APIError.decode }
        return response.workflows
    }

    func createWorkflowDraft(_ draft: SATWorkflowDraft) async throws -> SATWorkflow {
        struct Response: Decodable { let ok: Bool; let workflow: SATWorkflow }
        let request = UUID().uuidString
        let began = ContinuousClock.now
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        await SATAgentProfileDiagnostics.shared.record(stage: "automation.workflow.create", outcome: "start", request: request, scope: scope)
        do {
            let response: Response = try await client.request("/api/workflows", method: "POST", body: SATWorkflowCreateRequest(draft: draft))
            guard response.ok, !response.workflow.id.isEmpty else { throw APIError.decode }
            let duration = began.duration(to: .now).components
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.workflow.create", outcome: "success", request: request, scope: scope,
                elapsed: Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
            return response.workflow
        } catch {
            let duration = began.duration(to: .now).components
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.workflow.create", outcome: "failure", request: request, scope: scope,
                elapsed: Double(duration.seconds) + Double(duration.attoseconds) / 1e18, fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            throw error
        }
    }

    /// Use the compact run index, which omits large step outputs.
    func fetchWorkflowRuns(limit: Int = 200) async throws -> [SATWorkflowRun] {
        let response: SATWorkflowRunsResponse = try await client.request("/api/workflows/runs?limit=\(max(1, min(limit, 400)))")
        guard response.ok else { throw APIError.decode }
        return response.runs
    }

    func fetchPulseRuns(limit: Int = 200, agentId: String? = nil) async throws -> [PulseRunRecord] {
        var path = "/api/pulses/runs?limit=\(max(1, min(limit, 500)))"
        if let agentId, !agentId.isEmpty {
            let encoded = agentId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? agentId
            path += "&agentId=\(encoded)"
        }
        let resp: PulseRunsResponse = try await client.request(path)
        return resp.runs
    }

    func fetchPulseStatus(jobId: String) async throws -> PulseStatusResponse {
        let encoded = jobId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? jobId
        return try await client.request("/api/pulses/status?jobId=\(encoded)")
    }

    func saveAgentsMdOverlay(_ overlay: String) async throws {
        struct Body: Encodable { let content: String }
        let resp: SaveAgentsMdResponse = try await client.request(
            "/api/team/agents-md",
            method: "PUT",
            body: Body(content: overlay)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to save org chart", code: nil)
        }
    }

    func createCronJob(
        jobId: String,
        name: String,
        schedule: CronSchedule,
        message: String,
        agentId: String,
        enabled: Bool = true,
        deliver: Bool = false,
        timeoutSeconds: Int? = nil,
        model: String? = nil
    ) async throws -> CronJobItem {
        struct Payload: Encodable {
            let kind: String
            let message: String
            let deliver: Bool
            let agentId: String
            let timeoutSeconds: Int?
            let model: String?
        }
        struct ManualSchedule: Encodable { let kind = "manual" }
        struct CronExprSchedule: Encodable {
            let kind = "cron"
            let expr: String
            let tz: String?
        }
        struct Body: Encodable {
            let jobId: String
            let name: String
            let enabled: Bool
            let schedule: AnyEncodable
            let sessionTarget: String
            let wakeMode: String
            let payload: Payload
        }

        let schedulePayload: AnyEncodable
        if schedule.kind == "manual" {
            schedulePayload = AnyEncodable(ManualSchedule())
        } else {
            schedulePayload = AnyEncodable(
                CronExprSchedule(expr: schedule.expr ?? "*/15 * * * *", tz: schedule.tz)
            )
        }

        let resp: CreateCronJobResponse = try await client.request(
            "/api/cron",
            method: "POST",
            body: Body(
                jobId: jobId,
                name: name,
                enabled: enabled,
                schedule: schedulePayload,
                sessionTarget: "main",
                wakeMode: "now",
                payload: Payload(kind: "agentTurn", message: message, deliver: deliver, agentId: agentId, timeoutSeconds: timeoutSeconds, model: model)
            )
        )
        guard resp.ok == true, let job = resp.job, job.jobId == jobId else {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to create automation", code: nil)
        }
        return job
    }

    func runPulse(jobId: String) async throws {
        struct Body: Encodable { let jobId: String }
        struct Resp: Decodable { let ok: Bool; let error: String? }
        let resp: Resp = try await client.request("/api/pulses/run", method: "POST", body: Body(jobId: jobId))
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Pulse run failed", code: nil)
        }
    }

    func runCronJob(jobId: String) async throws {
        struct Body: Encodable { let jobId: String }
        let _: CronRunResponse = try await client.request("/api/cron/run", method: "POST", body: Body(jobId: jobId))
    }

    func fetchAgent(id: String) async throws -> AgentDetailResponse {
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        let request = UUID().uuidString
        let start = ProcessInfo.processInfo.systemUptime
        await MainActor.run { SATAgentIdentityDirectory.shared.prepare(scope: scope) }
        let readToken = await MainActor.run { SATAgentIdentityDirectory.shared.readToken(id: id, scope: scope) }
        await SATAgentProfileDiagnostics.shared.record(stage: "agent.detail", outcome: "start", request: request, scope: scope, fields: ["agent": id])
        do {
        guard readToken != nil else { throw CancellationError() }
        let detail: AgentDetailResponse = try await client.request("/api/agents/\(SATPathEncoding.encodePathComponent(id))", diagnosticID: request)
        let fields = await MainActor.run { () -> [String: String]? in
            guard let readToken, SATAgentIdentityDirectory.shared.isCurrent(readToken) else { return nil }
            let saved = detail.savedProfile
            SATAgentIdentityDirectory.shared.remember(
                id: id,
                name: detail.name,
                iconId: saved.iconId ?? detail.iconId,
                iconColorId: saved.colorId ?? detail.iconColorId,
                authoritative: true,
                scope: scope
            )
            SATAgentIdentityDirectory.shared.completeBackfill(id: id, scope: scope, success: true)
            return ["agent": id, "icon": SATProfileIcon.knownIconId(saved.iconId ?? detail.iconId) ?? "missing_or_unknown",
                    "color": SATProfileIcon.knownColorId(saved.colorId ?? detail.iconColorId) ?? "missing_or_unknown",
                    "apiIcon": SATProfileIcon.knownIconId(detail.iconId) ?? "missing_or_unknown",
                    "apiColor": SATProfileIcon.knownColorId(detail.iconColorId) ?? "missing_or_unknown",
                    "markdownIcon": SATProfileIcon.identityFields(in: detail.identityMd).iconId ?? "placeholder_or_missing",
                    "identityPresent": String(detail.identityMd != nil), "accepted": String(SATAgentIdentityDirectory.shared.scope == scope)]
        }
        guard let fields else { throw CancellationError() }
        await SATAgentProfileDiagnostics.shared.record(stage: "agent.detail", outcome: "success", request: request, scope: scope,
            elapsed: ProcessInfo.processInfo.systemUptime - start, fields: fields)
        return detail
        } catch {
            await MainActor.run {
                if let readToken, SATAgentIdentityDirectory.shared.isCurrent(readToken) {
                    SATAgentIdentityDirectory.shared.completeBackfill(id: id, scope: scope, success: false)
                }
            }
            await SATAgentProfileDiagnostics.shared.record(stage: "agent.detail", outcome: "failure", request: request, scope: scope,
                elapsed: ProcessInfo.processInfo.systemUptime - start, fields: ["agent": id, "code": SATAgentProfileDiagnostics.errorCode(error)])
            throw error
        }
    }

    func updateAgentProfile(id: String, draft: SATAgentProfileDraft) async throws -> SATAgentProfileResponse {
        struct Body: Encodable { let name: String; let iconId: String; let iconColorId: String }
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        let request = UUID().uuidString
        let start = ProcessInfo.processInfo.systemUptime
        let writeToken = await MainActor.run { SATAgentIdentityDirectory.shared.writeToken(id: id, scope: scope) }
        guard writeToken != nil else { throw CancellationError() }
        await SATAgentProfileDiagnostics.shared.record(stage: "profile.save", outcome: "start", request: request, scope: scope, fields: ["agent": id])
        do {
            let saved: SATAgentProfileResponse = try await client.request(
                "/api/agents/\(SATPathEncoding.encodePathComponent(id))/identity", method: "PATCH",
                body: Body(name: draft.normalizedName, iconId: draft.iconId, iconColorId: draft.colorId), diagnosticID: request)
            guard saved.ok, saved.id == id else { throw APIError.decode }
            await MainActor.run {
                if let writeToken {
                    SATAgentIdentityDirectory.shared.acceptSaved(id: id, name: saved.name, iconId: saved.iconId,
                        iconColorId: saved.iconColorId, token: writeToken)
                }
            }
            await SATAgentProfileDiagnostics.shared.record(stage: "profile.save", outcome: "success", request: request, scope: scope,
                elapsed: ProcessInfo.processInfo.systemUptime - start, fields: ["agent": id])
            return saved
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "profile.save", outcome: "unconfirmed", request: request, scope: scope,
                elapsed: ProcessInfo.processInfo.systemUptime - start, fields: ["agent": id, "code": SATAgentProfileDiagnostics.errorCode(error)])
            throw error
        }
    }

    func createAgent(
        id: String,
        name: String,
        role: String,
        emoji: String,
        theme: String,
        model: String? = nil,
        generateWithAi: Bool = true
    ) async throws -> String {
        struct Body: Encodable {
            let id: String
            let name: String
            let role: String
            let emoji: String
            let theme: String
            let model: String?
            let generateWithAi: Bool
        }
        let resp: CreateAgentResponse = try await client.request(
            "/api/agents",
            method: "POST",
            body: Body(
                id: id,
                name: name,
                role: role,
                emoji: emoji,
                theme: theme,
                model: model,
                generateWithAi: generateWithAi
            )
        )
        return resp.agentId
    }

    func createManualPulseForAgent(agentId: String) async throws -> String {
        let jobId = SATAutomationCatalog.defaultPulseJobId(agentId: agentId)
        let message = SATAutomationCatalog.defaultPulseMessage(agentId: agentId)
        do {
            _ = try await createCronJob(
                jobId: jobId,
                name: SATAutomationCatalog.boardPulseName(agentDisplayName: agentId),
                schedule: CronSchedule(expr: nil, tz: nil, kind: "manual"),
                message: message,
                agentId: agentId,
                deliver: false
            )
            return jobId
        } catch let err as APIError {
            if err.statusCode == 409 { return jobId }
            throw err
        }
    }

    func upgradeAgentPulseToSchedule(agentId: String, expr: String = "0 */3 * * *", current: @MainActor () -> Bool = { true }) async throws {
        guard current(), !Task.isCancelled else { throw CancellationError() }
        let jobId = SATAutomationCatalog.defaultPulseJobId(agentId: agentId)
        // PUT replaces the payload; retain the raw supported settings, including
        // legacy delivery fields even when delivery itself is disabled.
        struct StoredJobs: Decodable { let ok: Bool; let jobs: [[String: SATJSONValue]] }
        let response: StoredJobs = try await client.request("/api/cron")
        guard current(), !Task.isCancelled else { throw CancellationError() }
        guard response.ok, let stored = response.jobs.first(where: { $0["jobId"]?.stringValue == jobId }) else { throw APIError.decode }
        guard stored["payload"]?.objectValue != nil else { throw APIError.decode }
        var timezone = stored["schedule"]?.objectValue?["tz"]?.stringValue ?? ""
        if timezone.isEmpty {
            let setting = try await fetchSettingsTimezone()
            guard current(), !Task.isCancelled else { throw CancellationError() }
            guard setting.ok, let value = setting.timezone, !value.isEmpty, TimeZone(identifier: value) != nil else { throw APIError.decode }
            timezone = value
        }
        guard TimeZone(identifier: timezone) != nil else { throw APIError.decode }
        let supported = Set(["name", "enabled", "sessionTarget", "wakeMode", "payload"])
        var body = stored.filter { supported.contains($0.key) }
        body["schedule"] = .object(["kind": .string("cron"), "expr": .string(expr), "tz": .string(timezone)])
        guard current(), !Task.isCancelled else { throw CancellationError() }
        let ack: SATSimpleOkResponse = try await client.request(
            "/api/cron/\(SATPathEncoding.encodePathComponent(jobId))", method: "PUT", body: body, retryOnUnauthorized: false)
        guard ack.ok else { throw APIError.decode }
    }

    func disableAndDeleteCronJob(jobId: String, current: @MainActor () -> Bool = { true }) async throws {
        struct Disable: Encodable { let enabled = false }
        let path = "/api/cron/" + SATPathEncoding.encodePathComponent(jobId)
        let request = UUID().uuidString
        let scope = SATAgentProfileDiagnostics.scope(baseURL)
        let began = ContinuousClock.now
        guard current(), !Task.isCancelled else { throw CancellationError() }
        await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.disable_before_delete", outcome: "start", request: request, scope: scope)
        guard current(), !Task.isCancelled else { throw CancellationError() }
        do {
            let ack: SATSimpleOkResponse = try await client.request(path, method: "PATCH", body: Disable(), retryOnUnauthorized: false, diagnosticID: request)
            guard ack.ok else { throw APIError.decode }
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.disable_before_delete", outcome: "acknowledged", request: request, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began))
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.disable_before_delete", outcome: "unconfirmed", request: request, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            throw SATCronDeletionError.disableUnconfirmed
        }
        guard current(), !Task.isCancelled else { throw CancellationError() }
        await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.delete", outcome: "start", request: request, scope: scope)
        guard current(), !Task.isCancelled else { throw CancellationError() }
        do {
            let ack: SATSimpleOkResponse = try await client.request(path, method: "DELETE", retryOnUnauthorized: false, diagnosticID: request)
            guard ack.ok else { throw APIError.decode }
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.delete", outcome: "acknowledged", request: request, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began))
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.delete", outcome: "unconfirmed", request: request, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            throw SATCronDeletionError.deleteUnconfirmed
        }
    }

    func setAgentDisabled(id: String, disabled: Bool) async throws {
        struct Body: Encodable { let disabled: Bool }
        let _: PatchAgentResponse = try await client.request(
            "/api/agents/\(SATPathEncoding.encodePathComponent(id))",
            method: "PATCH",
            body: Body(disabled: disabled)
        )
    }

    func deleteAgent(id: String) async throws {
        struct Body: Encodable { let confirmId: String }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/agents/\(SATPathEncoding.encodePathComponent(id))",
            method: "DELETE",
            body: Body(confirmId: id)
        )
    }

    @MainActor func fetchSupportedModelCatalog(catalog supplied: SATPublicModelCatalog? = nil) -> LiveModelCatalogResponse {
        let catalog = supplied ?? SATPublicModelCatalog.shared
        catalog.refreshIfNeeded()
        return LiveModelCatalogResponse(ok: true, models: catalog.models, providers: nil)
    }

    // Settings/connection diagnostics explicitly need actual provider state.
    func fetchLiveModelCatalog() async throws -> LiveModelCatalogResponse {
        try await client.request("/api/admin/models/catalog")
    }

    func fetchToolsSkills() async throws -> ToolsSkillsResponse {
        try await client.request("/api/tools-skills")
    }

    func setDefaultModel(primary: String, fallbacks: [String]) async throws -> SATSimpleOkResponse {
        struct SetDefaultModelRequest: Encodable {
            let primary: String
            let fallbacks: [String]
        }
        return try await client.request("/api/admin/openclaw-config/set-default-model", method: "POST", body: SetDefaultModelRequest(primary: primary, fallbacks: fallbacks))
    }

    func fetchVoiceCatalog() async throws -> (enabled: Bool, voices: [VoiceOption]) {
        // Sequential awaits — `async let` decodes in a nonisolated child task, which breaks
        // MainActor-isolated Decodable under SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor.
        let voices: VoiceCatalogResponse = try await client.request("/api/voice/voices")
        let agents: VoiceAgentsStatusResponse = try await client.request("/api/voice/agents")
        return (agents.enabled == true, voices.voices ?? [])
    }

    func fetchTalkCapability() async throws -> SATTalkCapability {
        let response: SATTalkCapabilityResponse = try await client.request("/api/voice/agents")
        return response.resolvedCapability
    }

    #if targetEnvironment(macCatalyst)
    func macTaskStep(session: String, task: String, app: String, elements: [MacTaskElement],
                     completed: [String], image: Data?) async throws -> MacComputerAction {
        struct Input: Encodable {
            let operation: String
            let task: String
            let app: String
            let elements: [MacTaskElement]
            let completed: [String]
            let image: String?
        }
        struct Response: Decodable { let action: MacComputerAction }
        let response: Response = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(session))/mac-plan",
            method: "POST", body: Input(operation: UUID().uuidString, task: task, app: app, elements: elements,
                                       completed: completed, image: image?.base64EncodedString()),
            retryOnUnauthorized: false, timeout: 65)
        return response.action
    }

    func appendDesktopResult(sessionId: String, text: String) async throws {
        struct Body: Encodable { let role = "assistant"; let text: String; let entryId: String }
        let response: SATAppendVoiceMessageResponse = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(sessionId))/messages/append",
            method: "POST", body: Body(text: text, entryId: "desktop-" + UUID().uuidString))
        guard response.message != nil else { throw APIError.decode }
    }
    #endif

    func appendVoiceChatMessage(
        sessionId: String,
        role: SATTalkTranscriptEntry.Role,
        text: String,
        stableVoiceId: String
    ) async throws -> ChatMessageRecord? {
        struct Body: Encodable {
            let role: String
            let text: String
            let entryId: String
        }
        let response: SATAppendVoiceMessageResponse = try await client.request(
            "/api/chat/sessions/\(SATPathEncoding.encodePathComponent(sessionId))/messages/append",
            method: "POST",
            body: Body(role: role.rawValue, text: text, entryId: stableVoiceId)
        )
        return response.message
    }

    func patchAgentModel(id: String, model: String?, fallback: String?) async throws -> PatchAgentModelResponse {
        struct Body: Encodable {
            let model: String?
            let fallback: String?
        }
        return try await client.request(
            "/api/agents/\(SATPathEncoding.encodePathComponent(id))/model",
            method: "PATCH",
            body: Body(model: model, fallback: fallback)
        )
    }

    func patchAgentVoice(id: String, voiceId: String?) async throws {
        struct Body: Encodable { let voiceId: String? }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/agents/\(SATPathEncoding.encodePathComponent(id))/voice",
            method: "PATCH",
            body: Body(voiceId: voiceId)
        )
    }

    func writeAgentSoul(agentId: String, content: String) async throws {
        struct Body: Encodable {
            let op: String = "write"
            let p: String = "SOUL.md"
            let content: String
        }
        let resp: FSWriteResponse = try await client.request(
            "/api/fs/\(SATPathEncoding.encodePathComponent(agentId))",
            method: "POST",
            body: Body(content: content)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to save SOUL.md", code: nil)
        }
    }

    func writeAgentIdentity(agentId: String, content: String) async throws {
        struct Body: Encodable {
            let op: String = "write"
            let p: String = "IDENTITY.md"
            let content: String
        }
        let resp: FSWriteResponse = try await client.request(
            "/api/fs/\(SATPathEncoding.encodePathComponent(agentId))",
            method: "POST",
            body: Body(content: content)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to save IDENTITY.md", code: nil)
        }
    }

    func listAgentDirectory(agentId: String, path: String = "") async throws -> [FSEntry] {
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        let encodedAgent = SATPathEncoding.encodePathComponent(agentId)
        let resp: FSListResponse = try await client.request("/api/fs/\(encodedAgent)?op=list&p=\(encodedPath)")
        return resp.entries ?? []
    }

    func searchAgentFiles(agentId: String, query: String, limit: Int = 40) async throws -> [WorkspaceSearchEntry] {
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let encodedAgent = SATPathEncoding.encodePathComponent(agentId)
        let resp: WorkspaceSearchResponse = try await client.request(
            "/api/fs/\(encodedAgent)?op=search&limit=\(limit)&q=\(encodedQuery)"
        )
        return resp.entries ?? []
    }

    func readAgentFile(agentId: String, path: String) async throws -> FSReadResponse {
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        let encodedAgent = SATPathEncoding.encodePathComponent(agentId)
        return try await client.request("/api/fs/\(encodedAgent)?op=read&p=\(encodedPath)")
    }

    func fetchAgentRawFile(agentId: String, path: String) async throws -> Data {
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        let encodedAgent = SATPathEncoding.encodePathComponent(agentId)
        return try await client.requestData("/api/fs/\(encodedAgent)?op=raw&p=\(encodedPath)")
    }

    func writeAgentFile(agentId: String, path: String, content: String) async throws {
        struct Body: Encodable {
            let op: String = "write"
            let p: String
            let content: String
        }
        let encodedAgent = SATPathEncoding.encodePathComponent(agentId)
        let resp: FSWriteResponse = try await client.request(
            "/api/fs/\(encodedAgent)",
            method: "POST",
            body: Body(p: path, content: content)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Write failed", code: nil)
        }
    }

    func pingAgent(id: String, message: String? = nil) async throws {
        struct Body: Encodable { let message: String? }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/mobile/v1/agents/\(SATPathEncoding.encodePathComponent(id))/ping",
            method: "POST",
            body: Body(message: message)
        )
    }

    func pingTaskAssignees(taskId: String) async throws {
        struct Empty: Encodable {}
        struct Resp: Decodable { let ok: Bool; let pinged: Int? }
        let _: Resp = try await client.request(
            "/api/mobile/v1/tasks/\(SATPathEncoding.encodePathComponent(taskId))/ping-assignees",
            method: "POST",
            body: Empty()
        )
    }

    func fetchPlatformMe(usageDetail: Bool = true) async throws -> PlatformMeResponse {
        let flag = usageDetail ? "1" : "0"
        let request = UUID().uuidString
        let began = ContinuousClock.now
        let value: PlatformMeResponse = try await client.request("/api/platform/me?usageDetail=\(flag)", diagnosticID: request)
        let elapsed = began.duration(to: .now).components
        await SATAgentProfileDiagnostics.shared.record(stage: "platform_me.application", outcome: value.ok ? "success" : "failure",
            request: request, scope: SATAgentProfileDiagnostics.scope(client.baseURL),
            elapsed: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18,
            fields: ["ok": String(value.ok),
                     "featureWorkflows": value.featureAccess?.workflows.map { String($0) } ?? "missing",
                     "featureImagine": value.featureAccess?.imagine.map { String($0) } ?? "missing",
                     "featureBuild": value.featureAccess?.build.map { String($0) } ?? "missing"])
        return value
    }

    func fetchPlatformStorage() async throws -> PlatformStorageResponse {
        try await client.request("/api/platform/storage")
    }

    func fetchPlatformPlans() async throws -> PlatformPlansResponse {
        try await client.request("/api/platform/plans")
    }

    func beginBillingCheckout(
        plan: String,
        billingInterval: String,
        successUrl: String,
        cancelUrl: String
    ) async throws -> BillingCheckoutResponse {
        struct Body: Encodable {
            let plan: String
            let billingInterval: String
            let successUrl: String
            let cancelUrl: String
        }
        return try await client.request(
            "/api/billing/checkout-session",
            method: "POST",
            body: Body(
                plan: plan,
                billingInterval: billingInterval,
                successUrl: successUrl,
                cancelUrl: cancelUrl
            )
        )
    }

    func fetchWorkspaceSkills() async throws -> [WorkspaceSkillItem] {
        let resp: WorkspaceSkillsResponse = try await client.request("/api/skills-marketplace/workspace-skills")
        return resp.skills ?? []
    }

    func fetchWorkspaceSkillEntries() async throws -> [WorkspaceSkillEntry] {
        let resp: WorkspaceSkillsResponse = try await client.request("/api/skills-marketplace/workspace-skills")
        if let entries = resp.entries, !entries.isEmpty {
            return entries
        }
        return (resp.skills ?? []).map {
            WorkspaceSkillEntry(id: $0.id, name: $0.name, source: "team", agentId: nil)
        }
    }

    func fetchSkillsMarketplaceState() async throws -> SkillsMarketplaceState {
        let path = "workspace/.smart-ai-team/skills-marketplace/state.json"
        do {
            let file = try await readWorkspaceFile(path: path)
            guard file.ok, let content = file.content?.data(using: .utf8) else {
                return .empty
            }
            let decoded = try JSONDecoder.api.decode(SkillsMarketplaceState.self, from: content)
            return decoded
        } catch let error as APIError {
            if error.statusCode == 404 { return .empty }
            throw error
        }
    }

    func fetchSkillsStaleness() async throws -> SkillsStalenessResponse {
        try await client.request("/api/skills-marketplace/staleness")
    }

    func fetchSkillRepositories() async throws -> [SkillRepositoryItem] {
        let resp: SkillRepositoriesResponse = try await client.request("/api/skills-marketplace/repositories")
        return resp.repositories ?? []
    }

    func discoverSkills(repoUrl: String) async throws -> SkillsDiscoverResponse {
        struct Body: Encodable { let repoUrl: String }
        return try await client.request(
            "/api/skills-marketplace/discover",
            method: "POST",
            body: Body(repoUrl: repoUrl)
        )
    }

    func downloadSkillContent(rawUrl: String) async throws -> String {
        struct Body: Encodable { let rawUrl: String }
        let resp: SkillDownloadResponse = try await client.request(
            "/api/skills-marketplace/download",
            method: "POST",
            body: Body(rawUrl: rawUrl)
        )
        guard resp.ok, let content = resp.content else {
            throw APIError.http(status: 500, message: resp.error ?? "Download failed", code: nil)
        }
        return content
    }

    func installSkillContent(skillId: String, content: String) async throws -> SkillInstallResponse {
        struct Body: Encodable { let skillId: String; let content: String }
        return try await client.request(
            "/api/skills-marketplace/install",
            method: "POST",
            body: Body(skillId: skillId, content: content)
        )
    }

    func registerTeamSkill(skillId: String) async throws -> SkillMutationResponse {
        struct Body: Encodable { let skillId: String }
        return try await client.request(
            "/api/skills-marketplace/register-team-skill",
            method: "POST",
            body: Body(skillId: skillId)
        )
    }

    func promoteAgentSkill(agentId: String, skillId: String) async throws -> SkillMutationResponse {
        struct Body: Encodable { let agentId: String; let skillId: String }
        return try await client.request(
            "/api/skills-marketplace/promote-agent-skill",
            method: "POST",
            body: Body(agentId: agentId, skillId: skillId)
        )
    }

    func uninstallSkill(skillId: String) async throws -> SkillMutationResponse {
        struct Body: Encodable { let skillId: String }
        return try await client.request(
            "/api/skills-marketplace/uninstall",
            method: "POST",
            body: Body(skillId: skillId)
        )
    }

    func syncSkillAssignments() async throws -> SkillSyncResponse {
        struct Empty: Encodable {}
        return try await client.request(
            "/api/skills-marketplace/assignments/sync",
            method: "POST",
            body: Empty()
        )
    }

    func writeWorkspaceFile(path: String, content: String) async throws {
        struct Body: Encodable {
            let op: String = "write"
            let p: String
            let content: String
        }
        let browsePath = SATWorkspaceFileRules.snapshotRequestPath(forBrowsePath: path)
        let resp: FSWriteResponse = try await client.request(
            "/api/fs/__snapshot__",
            method: "POST",
            body: Body(p: browsePath, content: content)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Write failed", code: nil)
        }
    }

    func writeSkillsMarketplaceState(_ state: SkillsMarketplaceState) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        let content = String(data: data, encoding: .utf8) ?? "{}"
        try await writeWorkspaceFile(
            path: "workspace/.smart-ai-team/skills-marketplace/state.json",
            content: content
        )
    }

    func readSkillPlaybook(skillId: String) async throws -> String {
        let path = "workspace/skills/\(skillId)/SKILL.md"
        let file = try await readWorkspaceFile(path: path)
        guard file.ok, let content = file.content, !content.isEmpty else {
            throw APIError.http(status: 404, message: "Skill playbook not found", code: nil)
        }
        return content
    }

    func fetchOAuthConnectorStatus() async throws -> OAuthConnectorsStatusResponse {
        try await client.request("/api/oauth/connectors/status")
    }

    func fetchGitOAuthStatus() async throws -> GitOAuthStatusResponse {
        try await client.request("/api/oauth/git/status")
    }

    func fetchConnectorRegistry() async throws -> [ConnectorRegistryEntry] {
        let resp: ConnectorRegistryResponse = try await client.request("/api/connectors/registry")
        return resp.connectors ?? []
    }

    func fetchMobileConnectors(instance: String = "default") async throws -> [MobileConnectorItem] {
        let encoded = instance.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? instance
        do {
            let resp: MobileConnectorsResponse = try await client.request("/api/mobile/v1/connectors?instance=\(encoded)")
            return resp.connectors ?? []
        } catch let api as APIError {
            switch api {
            case .decode:
                // Undeployed route or unexpected payload — fall back to registry metadata.
                return try await mobileConnectorsFromRegistry()
            case .http(let status, _, _) where status == 404:
                return try await mobileConnectorsFromRegistry()
            default:
                throw api
            }
        }
    }

    private func mobileConnectorsFromRegistry() async throws -> [MobileConnectorItem] {
        try await fetchConnectorRegistry().map { entry in
            let oauthCapable = SATInAppOAuthConnectors.contains(entry.id)
            return MobileConnectorItem(
                id: entry.id,
                title: entry.title,
                authKind: entry.authKind,
                oauthProvider: entry.oauthProvider,
                actionCount: entry.actions?.count,
                oauthCapable: oauthCapable,
                providerReady: nil,
                connected: nil,
                mobileConnectSupported: oauthCapable,
                setupKind: oauthCapable ? "oauth" : "web",
                setupFields: nil
            )
        }
    }

    func startMobileConnectorOAuth(connectorId: String, instance: String = "default") async throws -> MobileConnectorOAuthStartResponse {
        struct Body: Encodable { let instance: String }
        return try await client.request(
            "/api/mobile/v1/connectors/\(SATPathEncoding.encodePathComponent(connectorId))/oauth/start",
            method: "POST",
            body: Body(instance: instance)
        )
    }

    func saveMobileConnectorManualSetup(
        connectorId: String,
        values: [String: String],
        instance: String = "default"
    ) async throws -> MobileConnectorManualSaveResponse {
        struct Body: Encodable {
            let instance: String
            let values: [String: String]
        }
        return try await client.request(
            "/api/mobile/v1/connectors/\(SATPathEncoding.encodePathComponent(connectorId))/manual/save",
            method: "POST",
            body: Body(instance: instance, values: values)
        )
    }

    func testMobileConnectorConnection(
        connectorId: String,
        instance: String = "default",
        timeoutMs: Int = 8_000
    ) async throws -> MobileConnectorTestResponse {
        struct Body: Encodable {
            let connectorId: String
            let instanceId: String
            let timeoutMs: Int
        }
        return try await client.request(
            "/api/admin/connectors/test",
            method: "POST",
            body: Body(connectorId: connectorId, instanceId: instance, timeoutMs: timeoutMs)
        )
    }

    func fetchTeamAgentsMdDetail() async throws -> TeamAgentsMdDetailResponse {
        try await client.request("/api/team/agents-md")
    }

    func saveCustomOperatingInstructions(_ content: String) async throws -> CustomOperatingInstructionsSaveResponse {
        struct Body: Encodable { let content: String }
        let resp: CustomOperatingInstructionsSaveResponse = try await client.request(
            "/api/team/custom-operating-instructions",
            method: "PUT",
            body: Body(content: content)
        )
        if resp.ok != true {
            throw APIError.http(status: 500, message: resp.error ?? "Failed to save custom instructions", code: nil)
        }
        return resp
    }

    func fetchDriveDocs() async throws -> [DriveDocItem] {
        let resp: DriveDocsListResponse = try await client.request("/api/docs")
        return resp.docs ?? []
    }

    func listWorkspaceDirectory(path: String = "") async throws -> [FSEntry] {
        let browsePath = SATWorkspaceFileRules.snapshotRequestPath(forBrowsePath: path)
        let encodedPath = browsePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? browsePath
        let query = "op=list&p=\(encodedPath)"
        let resp: FSListResponse = try await client.request("/api/fs/__snapshot__?\(query)")
        return (resp.entries ?? []).map { entry in
            FSEntry(
                name: entry.name,
                path: SATWorkspaceFileRules.normalizeBrowsePath(entry.path),
                kind: entry.kind,
                bytes: entry.bytes,
                updatedAt: entry.updatedAt
            )
        }
    }

    func readWorkspaceFile(path: String) async throws -> FSReadResponse {
        let browsePath = SATWorkspaceFileRules.snapshotRequestPath(forBrowsePath: path)
        let encoded = browsePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? browsePath
        return try await client.request("/api/fs/__snapshot__?op=read&p=\(encoded)")
    }

    func fetchWorkspaceInfrastructure() async throws -> WorkspaceInfrastructureState {
        let resp: WorkspaceInfrastructureResponse = try await client.request("/api/workspace-infrastructure")
        return resp.infrastructure ?? WorkspaceInfrastructureState(headline: nil, subheadline: nil, capabilities: [])
    }

    func fetchHealthFull() async throws -> HealthFullResponse {
        try await client.request("/api/health/full")
    }

    func fetchAgentRuntimeSettings() async throws -> AgentRuntimeSettingsResponse {
        try await client.request("/api/settings/agent-runtime")
    }

    func fetchSettingsTimezone() async throws -> SettingsTimezoneResponse {
        try await client.request("/api/settings/timezone")
    }

    func fetchArtifacts(includeArchived: Bool = false, limit: Int = 300) async throws -> [ArtifactItem] {
        let archived = includeArchived ? "true" : "false"
        let resp: ArtifactsListResponse = try await client.request(
            "/api/artifacts?includeArchived=\(archived)&limit=\(limit)"
        )
        return resp.artifacts
    }

    func fetchOnboardingWorkstream() async throws -> OnboardingWorkstreamState {
        let resp: OnboardingWorkstreamResponse = try await client.request("/api/workspace/onboarding-workstream")
        return resp.workstream
    }

    func fetchCommandCenterSummary() async throws -> CommandCenterSummary {
        let resp: CommandCenterSummaryResponse = try await client.request("/api/command-center/summary")
        return resp.summary ?? CommandCenterSummary()
    }

    func fetchDashboardAiWidget(id: String) async throws -> DashboardAiWidgetRuntime {
        let encoded = SATPathEncoding.encodePathComponent(id)
        let resp: DashboardAiWidgetResponse = try await client.request("/api/home/dashboard-ai-widgets/\(encoded)")
        guard let widget = resp.widget else {
            throw APIError.http(status: 404, message: "Widget not found", code: nil)
        }
        return widget
    }

    func fetchRunningPulses() async throws -> [RunningPulseEntry] {
        let resp: RunningPulsesResponse = try await client.request("/api/pulses/running")
        return resp.running ?? []
    }

    func fetchOfficeArchetypes() async throws -> OfficeArchetypesResponse {
        try await client.request("/api/office/archetypes")
    }

    func fetchAnalyticsSummary(range: String = "7d") async throws -> AnalyticsSummaryResponse {
        let encoded = range.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? range
        return try await client.request("/api/analytics/summary?range=\(encoded)")
    }

    func fetchHomeDashboards(dashboardId: String? = nil) async throws -> HomeDashboardsResponse {
        var path = "/api/home/dashboards"
        if let dashboardId, !dashboardId.isEmpty {
            let encoded = dashboardId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? dashboardId
            path += "?dashboardId=\(encoded)"
        }
        return try await client.request(path)
    }

    func fetchHomeLayout(dashboardId: String? = nil) async throws -> HomeLayoutResponse {
        var path = "/api/home/layout"
        if let dashboardId, !dashboardId.isEmpty {
            let encoded = dashboardId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? dashboardId
            path += "?dashboardId=\(encoded)"
        }
        return try await client.request(path)
    }

    func fetchNotificationsMeta(recipient: String = "human") async throws -> NotificationsMetaResponse {
        let encoded = recipient.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? recipient
        return try await client.request("/api/notifications/meta?to=\(encoded)")
    }

    /// Inbox for the human operator — matches web `to=human` (not the user's email).
    func fetchNotifications(recipient: String = "human", unreadOnly: Bool = true) async throws -> [SATNotification] {
        let encoded = recipient.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? recipient
        let unread = unreadOnly ? "unread=1&" : ""
        let resp: NotificationsResponse = try await client.request("/api/notifications?\(unread)to=\(encoded)")
        return resp.notifications
    }

    func markNotificationsRead(ids: [String]) async throws {
        struct Body: Encodable {
            let op: String
            let ids: [String]
        }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/notifications",
            method: "POST",
            body: Body(op: "mark_read", ids: ids)
        )
    }

    struct PushStatusResponse: Decodable {
        let ok: Bool
        let enabled: Bool?
        let registrationAvailable: Bool?
    }

    struct RegisterPushDeviceResponse: Decodable {
        let ok: Bool
        let deviceId: String?
    }

    func fetchPushStatus() async throws -> PushStatusResponse {
        try await client.request("/api/mobile/v1/push/status")
    }

    func registerPushDevice(
        apnsToken: String,
        bundleId: String,
        environment: String,
        deviceName: String?
    ) async throws -> String {
        struct Body: Encodable {
            let apnsToken: String
            let bundleId: String
            let environment: String
            let deviceName: String?
        }
        let resp: RegisterPushDeviceResponse = try await client.request(
            "/api/mobile/v1/devices",
            method: "POST",
            body: Body(
                apnsToken: apnsToken,
                bundleId: bundleId,
                environment: environment,
                deviceName: deviceName
            )
        )
        guard let deviceId = resp.deviceId, !deviceId.isEmpty else {
            throw APIError.decode
        }
        return deviceId
    }

    func revokePushDevice(deviceId: String) async throws {
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await client.request(
            "/api/mobile/v1/devices/\(SATPathEncoding.encodePathComponent(deviceId))",
            method: "DELETE"
        )
    }
}

private struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void

    init<T: Encodable>(_ value: T) {
        encodeValue = value.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}

struct SATDailyReport: Decodable {
    let series: [AnalyticsSeriesDay]
    let timezone: String
    let end: String
}

extension TenantAPI {
    func dashboardUsage(days: String) async throws -> SATDailyReport? {
        struct Response: Decodable { let ok: Bool; let dailyTokens: SATDailyReport? }
        let response: Response = try await client.request("/api/workspace/bootstrap?tokenDays=\(days)")
        return response.ok ? response.dailyTokens : nil
    }
}
