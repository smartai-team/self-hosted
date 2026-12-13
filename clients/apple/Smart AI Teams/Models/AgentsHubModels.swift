import Foundation

enum AgentsAreaMode: String, CaseIterable, Identifiable {
    case agents, automations, orgChart, teams, reports

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: "Agents"
        case .teams: "Teams"
        case .orgChart: "Org chart"
        case .automations: "Automations"
        case .reports: "Reports"
        }
    }

    var icon: String {
        switch self {
        case .agents: "person.3.fill"
        case .teams: "person.2.fill"
        case .orgChart: "point.3.connected.trianglepath.dotted"
        case .automations: "bolt.circle.fill"
        case .reports: "chart.bar.doc.horizontal"
        }
    }

    static var pillOptions: [SATSegmentOption<AgentsAreaMode>] {
        allCases
            .filter { $0 != .automations }
            .map { SATSegmentOption($0, title: $0.title, systemImage: $0.icon) }
    }
}

struct TeamItem: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String?
    let members: [String]
    let lead: String?
    let createdAt: String?
    let updatedAt: String?

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? id : trimmed
    }
}

struct TeamsListResponse: Decodable {
    let ok: Bool
    let teams: [TeamItem]
}

struct AgentsMdResponse: Decodable {
    let ok: Bool
    let content: String?
    let path: String?
}

struct CronSchedule: Codable, Equatable {
    let expr: String?
    let tz: String?
    let kind: String?
}

struct CronPayload: Codable, Equatable {
    let kind: String?
    let agentId: String?
    let message: String?
    var deliver: Bool? = nil
    var timeoutSeconds: Int? = nil
    var model: String? = nil
}

struct CronJobItem: Codable, Identifiable, Equatable {
    let jobId: String
    let name: String?
    let enabled: Bool?
    let schedule: CronSchedule?
    let payload: CronPayload?

    var id: String { jobId }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? jobId : trimmed
    }

    var isPulse: Bool {
        let loweredID = jobId.lowercased()
        let loweredName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let payloadKind = payload?.kind ?? ""
        return payloadKind == "agentTurn" && (loweredID.hasPrefix("pulse-") || loweredName.hasPrefix("pulse"))
    }

    var agentId: String {
        let raw = payload?.agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "main" : raw
    }

    var scheduleLabel: String {
        guard let expr = schedule?.expr?.trimmingCharacters(in: .whitespacesAndNewlines), !expr.isEmpty else {
            return "Manual"
        }
        if expr == "@manual" || schedule?.kind == "manual" { return "Manual" }
        return expr
    }
}

struct CronListResponse: Decodable {
    let ok: Bool
    let jobs: [CronJobItem]
    let paidPlanAutomation: Bool?
}

struct PulseRunRecord: Codable, Identifiable, Equatable {
    let id: String
    let jobId: String?
    let name: String?
    let agentId: String?
    let startedAt: String?
    let finishedAt: String?
    let outcome: String?
    let summary: String?
    let error: String?
    let createdAt: String?

    var succeeded: Bool { outcome == "ok" }
}

struct PulseRunsResponse: Decodable {
    let ok: Bool
    let runs: [PulseRunRecord]
    let agents: [String]?
}

struct PulseStatusResponse: Decodable {
    let ok: Bool
    let jobId: String?
    let running: Bool?
    let queued: Bool?
    let queuePosition: Int?
    let runningSince: String?
    let lastFinishedAt: String?
    let lastOutcome: String?
    let lastRunAt: String?
    let lastStartedAt: String?
}

struct AutomationHeartbeat: Equatable {
    var running: Bool = false
    var queued: Bool = false
    var lastOutcome: String?
    var lastFinishedAt: String?
    var lastSummary: String?

    var statusLabel: String {
        if running { return "Running" }
        if queued { return "Queued" }
        if lastOutcome == "ok" { return "Last run OK" }
        if lastOutcome == "error" { return "Last run failed" }
        return "Idle"
    }

    var statusTone: SATLabelPill.Tone {
        if running || queued { return .accent }
        if lastOutcome == "ok" { return .success }
        if lastOutcome == "error" { return .danger }
        return .neutral
    }
}

struct CreateCronJobResponse: Decodable {
    let ok: Bool
    let job: CronJobItem?
    let error: String?
}

struct SaveAgentsMdResponse: Decodable {
    let ok: Bool
    let error: String?
}

struct CronRunResponse: Decodable {
    let ok: Bool
    let started: Bool?
    let error: String?
}
