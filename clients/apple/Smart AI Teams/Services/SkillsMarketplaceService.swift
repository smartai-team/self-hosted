import Foundation

@MainActor
enum SkillsMarketplaceService {
    static func reloadBundle(api: TenantAPI) async throws -> SkillsWorkspaceBundle {
        async let state = api.fetchSkillsMarketplaceState()
        async let entries = api.fetchWorkspaceSkillEntries()
        async let teams = api.fetchTeams()
        async let agents = api.fetchAgents()
        async let repositories = api.fetchSkillRepositories()
        async let staleness = api.fetchSkillsStaleness()

        return SkillsWorkspaceBundle(
            marketplaceState: try await state,
            workspaceEntries: try await entries,
            teams: try await teams,
            agents: try await agents,
            repositories: try await repositories,
            staleness: try await staleness
        )
    }

    static func discoverAll(api: TenantAPI, repositories: [SkillRepositoryItem]) async throws -> [SkillDiscoverCandidate] {
        var merged: [String: SkillDiscoverCandidate] = [:]
        for repo in repositories {
            let resp = try await api.discoverSkills(repoUrl: repo.url)
            guard resp.ok else { continue }
            let source = resp.sourceRepo ?? repo.url
            for var skill in resp.skills ?? [] {
                skill.sourceRepo = source
                merged[skill.id] = skill
            }
        }
        return merged.values.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    static func installCandidate(
        api: TenantAPI,
        candidate: SkillDiscoverCandidate,
        state: inout SkillsMarketplaceState
    ) async throws -> SkillSyncResponse? {
        let content = try await api.downloadSkillContent(rawUrl: candidate.rawUrl)
        let install = try await api.installSkillContent(skillId: candidate.id, content: content)
        guard install.ok else {
            throw APIError.http(status: 500, message: install.error ?? "Install failed", code: nil)
        }

        let record = InstalledMarketplaceSkill(
            id: candidate.id,
            name: candidate.displayName,
            path: candidate.path,
            sourceRepo: candidate.sourceRepo ?? state.sourceRepo,
            rawUrl: candidate.rawUrl,
            installedAt: ISO8601DateFormatter().string(from: Date())
        )
        var installed = state.installed.filter { $0.id != candidate.id }
        installed.append(record)
        installed.sort { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }

        state = SkillsMarketplaceState(
            sourceRepo: candidate.sourceRepo ?? state.sourceRepo,
            installed: installed,
            assignments: state.assignments
        )
        try await api.writeSkillsMarketplaceState(state)
        return install.sync
    }

    static func importDraft(
        api: TenantAPI,
        draft: SATSkillImportDraft,
        state: inout SkillsMarketplaceState
    ) async throws -> SkillSyncResponse? {
        let install = try await api.installSkillContent(skillId: draft.suggestedSkillId, content: draft.content)
        guard install.ok else {
            throw APIError.http(status: 500, message: install.error ?? "Import failed", code: nil)
        }
        let record = InstalledMarketplaceSkill(
            id: draft.suggestedSkillId,
            name: draft.suggestedName,
            path: draft.suggestedSkillId,
            sourceRepo: "",
            rawUrl: "",
            installedAt: ISO8601DateFormatter().string(from: Date())
        )
        var installed = state.installed.filter { $0.id != draft.suggestedSkillId }
        installed.append(record)
        installed.sort { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
        state = SkillsMarketplaceState(
            sourceRepo: state.sourceRepo,
            installed: installed,
            assignments: state.assignments
        )
        try await api.writeSkillsMarketplaceState(state)
        return install.sync
    }

    static func registerSkill(api: TenantAPI, skillId: String, state: inout SkillsMarketplaceState) async throws -> SkillSyncResponse? {
        let resp = try await api.registerTeamSkill(skillId: skillId)
        guard resp.ok else {
            throw APIError.http(status: 500, message: resp.error ?? "Register failed", code: nil)
        }
        state = try await api.fetchSkillsMarketplaceState()
        return resp.sync
    }

    static func setScope(
        api: TenantAPI,
        skillId: String,
        scope: SkillAssignmentScope,
        targetId: String?,
        state: inout SkillsMarketplaceState
    ) async throws -> SkillSyncResponse {
        let trimmedTarget = targetId?.trimmingCharacters(in: .whitespacesAndNewlines)
        if scope == .team || scope == .agent, trimmedTarget?.isEmpty != false {
            throw APIError.http(status: 400, message: "Choose a team or agent.", code: nil)
        }

        var assignments = state.assignments.filter { $0.skillId != skillId }
        if scope != .none {
            assignments.append(
                SkillAssignment(
                    skillId: skillId,
                    scope: scope.apiValue,
                    targetId: scope == .missionControl ? nil : trimmedTarget,
                    assignedAt: ISO8601DateFormatter().string(from: Date())
                )
            )
        }
        assignments.sort {
            $0.skillId.localizedCaseInsensitiveCompare($1.skillId) == .orderedAscending
        }

        state = SkillsMarketplaceState(
            sourceRepo: state.sourceRepo,
            installed: state.installed,
            assignments: assignments
        )
        try await api.writeSkillsMarketplaceState(state)
        let sync = try await api.syncSkillAssignments()
        guard sync.ok == true else {
            throw APIError.http(status: 500, message: sync.error ?? "Sync failed", code: nil)
        }
        return sync
    }

    static func repairSync(api: TenantAPI) async throws -> SkillSyncResponse {
        let sync = try await api.syncSkillAssignments()
        guard sync.ok == true else {
            throw APIError.http(status: 500, message: sync.error ?? "Repair failed", code: nil)
        }
        return sync
    }

    static func promoteStale(
        api: TenantAPI,
        entry: SkillStaleEntry,
        state: inout SkillsMarketplaceState
    ) async throws -> SkillSyncResponse? {
        let resp = try await api.promoteAgentSkill(agentId: entry.agentId, skillId: entry.skillId)
        guard resp.ok else {
            throw APIError.http(status: 500, message: resp.error ?? "Promote failed", code: nil)
        }
        state = try await api.fetchSkillsMarketplaceState()
        return resp.sync
    }

    static func uninstall(
        api: TenantAPI,
        skillId: String,
        state: inout SkillsMarketplaceState
    ) async throws -> SkillSyncResponse? {
        let resp = try await api.uninstallSkill(skillId: skillId)
        guard resp.ok else {
            throw APIError.http(status: 500, message: resp.error ?? "Uninstall failed", code: nil)
        }
        state = try await api.fetchSkillsMarketplaceState()
        return resp.sync
    }

    static func currentAssignment(for skillId: String, in state: SkillsMarketplaceState) -> SkillAssignment? {
        state.assignments.first { $0.skillId == skillId }
    }

    static func resolveScope(for skillId: String, state: SkillsMarketplaceState, teams: [TeamItem]) -> (scope: SkillAssignmentScope, targetId: String?) {
        guard let assignment = currentAssignment(for: skillId, in: state) else {
            return (.none, nil)
        }
        let scope = SkillAssignmentScope.from(apiScope: assignment.scope)
        return (scope, assignment.targetId)
    }
}

struct SkillsWorkspaceBundle {
    let marketplaceState: SkillsMarketplaceState
    let workspaceEntries: [WorkspaceSkillEntry]
    let teams: [TeamItem]
    let agents: [AgentSummary]
    let repositories: [SkillRepositoryItem]
    let staleness: SkillsStalenessResponse
}
