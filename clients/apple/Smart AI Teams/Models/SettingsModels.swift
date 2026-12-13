import Foundation

enum SkillCardVariant: Equatable {
    case registered, `private`, unregistered

    var label: String {
        switch self {
        case .registered: "Marketplace"
        case .private: "Private"
        case .unregistered: "Not registered"
        }
    }
}

struct WorkspaceSkillItem: Codable, Identifiable, Equatable {
    let id: String
    let name: String
}

struct WorkspaceSkillEntry: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let source: String
    let agentId: String?

    var isTeamSource: Bool { source == "team" }
    var isAgentSource: Bool { source == "agent" }
}

struct WorkspaceSkillsResponse: Decodable {
    let ok: Bool
    let skills: [WorkspaceSkillItem]?
    let entries: [WorkspaceSkillEntry]?
}

struct InstalledMarketplaceSkill: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let path: String?
    let sourceRepo: String?
    let rawUrl: String?
    let installedAt: String?
}

struct SkillAssignment: Codable, Equatable {
    let skillId: String
    let scope: String
    let targetId: String?
    let assignedAt: String?
}

struct SkillsMarketplaceState: Codable, Equatable {
    let sourceRepo: String?
    let installed: [InstalledMarketplaceSkill]
    let assignments: [SkillAssignment]

    static let empty = SkillsMarketplaceState(sourceRepo: nil, installed: [], assignments: [])
}

struct SkillRepositoryItem: Codable, Identifiable, Equatable {
    let id: String
    let url: String
    let builtin: Bool?
    let addedAt: String?
}

struct SkillRepositoriesResponse: Decodable {
    let ok: Bool
    let repositories: [SkillRepositoryItem]?
}

struct SkillStaleEntry: Codable, Equatable {
    let agentId: String
    let skillId: String
    let reason: String?
}

struct SkillsStalenessResponse: Decodable {
    let ok: Bool
    let checkedAt: String?
    let totalAssignedLinks: Int?
    let stale: [SkillStaleEntry]?
    let missingCanonicalSkillIds: [String]?
    let error: String?
}

struct SkillDiscoverCandidate: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let rawUrl: String
    var sourceRepo: String?

    var displayName: String { name.isEmpty ? id : name }
}

struct SkillsDiscoverResponse: Decodable {
    let ok: Bool
    let sourceRepo: String?
    let branch: String?
    let skills: [SkillDiscoverCandidate]?
    let cached: Bool?
    let error: String?
}

struct SkillDownloadResponse: Decodable {
    let ok: Bool
    let content: String?
    let error: String?
}

struct SkillInstallResponse: Decodable {
    let ok: Bool
    let skillId: String?
    let sync: SkillSyncResponse?
    let error: String?
}

struct SkillSyncResponse: Decodable {
    let ok: Bool?
    let written: Int?
    let deleted: Int?
    let staleBefore: Int?
    let staleAfter: Int?
    let missingCanonicalSkillIds: [String]?
    let error: String?

    var summaryLine: String {
        var parts: [String] = []
        let w = written ?? 0
        let d = deleted ?? 0
        if w > 0 { parts.append("copied \(w) skill\(w == 1 ? "" : "s") to agents") }
        if d > 0 { parts.append("removed \(d) stale cop\(d == 1 ? "y" : "ies")") }
        let change = parts.isEmpty ? "No assignment file changes" : parts.joined(separator: "; ")
        return "\(change). Stale links: \(staleBefore ?? 0) → \(staleAfter ?? 0)."
    }
}

struct SkillMutationResponse: Decodable {
    let ok: Bool
    let skillId: String?
    let alreadyRegistered: Bool?
    let sync: SkillSyncResponse?
    let error: String?
}

enum SkillAssignmentScope: String, CaseIterable, Identifiable {
    case none
    case missionControl
    case team
    case agent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Not assigned"
        case .missionControl: "Whole workspace"
        case .team: "Team"
        case .agent: "Single agent"
        }
    }

    var apiValue: String {
        switch self {
        case .none: "none"
        case .missionControl: "mission-control"
        case .team: "team"
        case .agent: "agent"
        }
    }

    static func from(apiScope: String?) -> SkillAssignmentScope {
        switch apiScope {
        case "mission-control": .missionControl
        case "team": .team
        case "agent": .agent
        default: .none
        }
    }
}

struct SkillDetailContext: Identifiable, Equatable {
    let id: String
    let skillId: String
    let name: String
    let variant: SkillCardVariant
    let agentId: String?
    let sourceRepo: String?

    init(
        skillId: String,
        name: String,
        variant: SkillCardVariant,
        agentId: String? = nil,
        sourceRepo: String? = nil
    ) {
        self.skillId = skillId
        self.name = name
        self.variant = variant
        self.agentId = agentId
        self.sourceRepo = sourceRepo
        self.id = "\(variant)-\(agentId ?? "")-\(skillId)"
    }
}

struct OAuthConnectorsStatusResponse: Decodable {
    let ok: Bool
    let providers: [String: OAuthProviderStatus]?
}

struct OAuthProviderStatus: Decodable {
    let configured: Bool?
    let connectors: [String]?
}

struct WorkspaceInfrastructureResponse: Decodable {
    let ok: Bool
    let infrastructure: WorkspaceInfrastructureState?
}

struct WorkspaceInfrastructureState: Decodable {
    let headline: String?
    let subheadline: String?
    let capabilities: [WorkspaceInfrastructureCapability]?
}

struct WorkspaceInfrastructureCapability: Codable, Identifiable, Equatable {
    let id: String
    let title: String?
    let label: String?
    let status: String?
    let summary: String?
    let agentUse: String?
    let endpoint: String?
    let owner: String?
    let updatedAt: String?
    let notes: String?
}

struct PlatformMeResponse: Decodable {
    let ok: Bool
    let featureAccess: PlatformFeatureAccess?
    let tenant: PlatformTenantInfo?
    let limits: PlatformPlanLimit?
    let usage: PlatformUsageBundle?
    let workspaceAccess: PlatformWorkspaceAccess?
    let seatBilling: PlatformSeatBilling?
}

struct PlatformFeatureAccess: Decodable, Equatable {
    #if targetEnvironment(macCatalyst)
    var insights: Bool? = nil
    #endif
    var workflows: Bool? = nil
    var imagine: Bool? = nil
    var build: Bool? = nil
}

struct PlatformTenantInfo: Decodable {
    let plan: String?
    let status: String?
    let tenantId: String?
}

struct PlatformPlanLimit: Decodable {
    let monthlyRequests: Double?
    let baseMonthlyRequests: Double?
    let storageBytes: Int64?
}

struct PlatformSeatBilling: Decodable {
    let purchased: PlatformSeatCounts?
    let assigned: PlatformSeatCounts?
}

struct PlatformSeatCounts: Decodable {
    let lite: Int?
    let core: Int?
    let pro: Int?

    var total: Int {
        max(0, lite ?? 0) + max(0, core ?? 0) + max(0, pro ?? 0)
    }
}

struct PlatformStorageResponse: Decodable {
    let ok: Bool
    let usedBytes: Int64?
    let limitBytes: Int64?
    let plan: String?
    let snapshotBytes: Int64?
    let snapshotUpdatedAt: String?
}

struct PlatformLaunchPricing: Decodable {
    let active: Bool?
    let discountPercent: Int?
}

struct PlatformPlansResponse: Decodable {
    let ok: Bool
    let launchPricing: PlatformLaunchPricing?
}

struct BillingCheckoutResponse: Decodable {
    let ok: Bool
    let url: String?
    let error: String?
}

struct PlatformUsageBundle: Decodable {
    let month: PlatformMonthUsage?
    let day: PlatformDayUsage?
}

struct PlatformMonthUsage: Decodable {
    let requests: Double?
    let platformBillableRequests: Double?
    let totalTokens: Int?
}

struct PlatformDayUsage: Decodable {
    let requests: Double?
    let platformBillableRequests: Double?
}

struct PlatformWorkspaceAccess: Decodable {
    let interactive: Bool?
    let seatTier: String?
    let role: String?
}

struct HealthFullResponse: Decodable {
    let ok: Bool?
    let at: String?
    let openclawVersion: String?
    let checks: HealthChecks?
}

struct HealthChecks: Decodable {
    let snapshot: HealthCheckItem?
    let disk: HealthDiskCheck?
    let openclaw: HealthOpenclawCheck?
}

struct HealthCheckItem: Decodable {
    let ok: Bool?
    let ms: Int?
    let error: String?
}

struct HealthDiskCheck: Decodable {
    let ok: Bool?
    let usedPct: Double?
    let configuredMemory: String?
    let error: String?
}

struct HealthOpenclawCheck: Decodable {
    let ws: HealthCheckItem?
    let version: String?
}

struct AgentRuntimeSettingsResponse: Decodable {
    let ok: Bool
    let settings: AgentRuntimeSettings?
    let source: String?
}

struct AgentRuntimeSettings: Decodable {
    let chatTurnTimeoutSeconds: Int?
    let runtimeTimeoutSeconds: Int?
    let modelIdleTimeoutSeconds: Int?
    let continuationEnabled: Bool?
    let externalContentAutoAllowRisk: String?
}

struct SettingsTimezoneResponse: Decodable {
    let ok: Bool
    let timezone: String?
}
