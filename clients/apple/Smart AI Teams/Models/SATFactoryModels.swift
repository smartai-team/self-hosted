import Foundation
import Observation

enum SATFactoryCadence: String, Codable, CaseIterable, Identifiable {
    case paused, hourly, daily

    var id: Self { self }
    var title: String {
        switch self {
        case .paused: "Paused"
        case .hourly: "Hourly"
        case .daily: "Daily at 09:00 UTC"
        }
    }
}

enum SATFactoryApproval: String, Codable, CaseIterable, Identifiable {
    case l1, l2, l3

    var id: Self { self }
    var title: String {
        switch self {
        case .l1: "L1 · Human review"
        case .l2: "L2 · Agent review"
        case .l3: "L3 · Auto-complete"
        }
    }
}

enum SATFactoryStepContext: String, Codable, CaseIterable, Identifiable {
    case fresh, shared

    var id: Self { self }
    var title: String {
        switch self {
        case .fresh: "Start a fresh session"
        case .shared: "Reuse this agent’s session"
        }
    }
}

struct SATFactoryStep: Codable, Hashable, Identifiable {
    static let ingest = "89c935bd-ef77-4a0f-98e0-236a9e3915b4"
    static let evaluate = "6ecc2752-a0c5-4284-bdec-07c4327d3145"
    static let review = "1cdb120e-544b-4d25-bc56-36254c3da1d4"
    static let done = "deaf1385-8583-4d87-a2bf-79fe5a975b3c"

    let id: String
    var name: String
    var instructions: String
    var agentId: String?
    var context: SATFactoryStepContext?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(instructions, forKey: .instructions)
        try container.encode(agentId, forKey: .agentId)
        try container.encodeIfPresent(context, forKey: .context)
    }

    private enum CodingKeys: String, CodingKey { case id, name, instructions, agentId, context }

    var isRequired: Bool { [Self.ingest, Self.evaluate, Self.review, Self.done].contains(id) }

    static let reviewStep = Self(id: review, name: "L2 Review", instructions: "Independently review the deliverable against the ticket and recorded evidence.", agentId: nil)
    static let doneStep = Self(id: done, name: "Done", instructions: "Summarize the completed work and note any remaining follow-up.", agentId: nil)
}

struct SATFactorySettings: Encodable {
    var name = ""
    var objective = ""
    var approvalLevel: SATFactoryApproval = .l1
    static let defaultAgentID = "main"
    var context: SATFactoryStepContext = .fresh
    var overseerAgentId = Self.defaultAgentID
    var agentMode = "dedicated"
    var agentId: String?
    var steps: [SATFactoryStep] = [
        .init(id: SATFactoryStep.ingest, name: "Ingest", instructions: "Read the ticket and identify the inputs and acceptance criteria.", agentId: nil),
        .init(id: UUID().uuidString.lowercased(), name: "Plan", instructions: "Plan the work against the ticket’s acceptance criteria.", agentId: nil),
        .init(id: UUID().uuidString.lowercased(), name: "Execute", instructions: "Do the work described in the ticket and record the deliverable.", agentId: nil),
        .init(id: SATFactoryStep.evaluate, name: "Evaluate", instructions: "Check the deliverable against the ticket’s acceptance criteria.", agentId: nil),
        .doneStep,
    ]

    var orderedSteps: [SATFactoryStep] {
        var ordered = steps.filter { $0.id != SATFactoryStep.review && $0.id != SATFactoryStep.done }
        if approvalLevel == .l2 {
            ordered.append(steps.first { $0.id == SATFactoryStep.review } ?? .reviewStep)
        }
        ordered.append(steps.first { $0.id == SATFactoryStep.done } ?? .doneStep)
        return ordered
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(objective, forKey: .objective)
        try container.encode(approvalLevel, forKey: .approvalLevel)
        try container.encode(context, forKey: .context)
        try container.encode(overseerAgentId, forKey: .overseerAgentId)
        try container.encode(agentMode, forKey: .agentMode)
        try container.encode(agentId, forKey: .agentId)
        try container.encode(orderedSteps, forKey: .steps)
    }

    private enum CodingKeys: String, CodingKey {
        case name, objective, approvalLevel, context, overseerAgentId, agentMode, agentId, steps
    }
}

struct SATFactory: Decodable, Identifiable {
    let id: String
    let name: String
    let objective: String
    let steps: [SATFactoryStep]
    let approvalLevel: SATFactoryApproval?
    let context: SATFactoryStepContext?
    let overseerAgentId: String?
    let agentMode: String
    let agentId: String?
    let cadence: SATFactoryCadence
    let scheduleState: String
    let revision: Int
    var updatedAt: String? = nil

    var approval: SATFactoryApproval { approvalLevel ?? .l1 }
    var overseer: String { overseerAgentId ?? SATFactorySettings.defaultAgentID }

    var scheduleLabel: String {
        switch scheduleState {
        case "syncing": "Syncing schedule"
        case "error": "Schedule needs attention"
        default: cadence.title
        }
    }

    func canRetrySchedule(at now: Date = .now) -> Bool {
        if scheduleState == "error" { return true }
        guard scheduleState == "syncing", let updated = SATDateFormat.parseISO(updatedAt) else { return false }
        // Match the server lease. Its revision and clock remain authoritative.
        return now.timeIntervalSince(updated) >= 10 * 60
    }

    var settings: SATFactorySettings {
        SATFactorySettings(name: name, objective: objective, approvalLevel: approval, context: context ?? .fresh,
                           overseerAgentId: overseer, agentMode: agentMode, agentId: agentId, steps: steps)
    }

    func agent(for step: SATFactoryStep) -> String? {
        if step.id == SATFactoryStep.ingest { return overseer }
        if step.id == SATFactoryStep.done { return step.agentId }
        let assignment = step.id != SATFactoryStep.review && agentMode == "single" ? agentId : step.agentId
        return assignment ?? SATFactorySettings.defaultAgentID
    }

    func roles(for agentID: String) -> [String] {
        let steps = settings.orderedSteps.filter { agent(for: $0) == agentID }
        return (overseer == agentID ? ["Oversee"] : []) + steps.map(\.name)
    }

    func agentLabel(for step: SATFactoryStep) -> String {
        agent(for: step).map { "@\($0)" } ?? "Automatic"
    }
}

struct SATFactoryTicket: Decodable, Identifiable {
    struct Run: Decodable {
        let factoryId: String
        let state: String
        let cursor: Int
        let completion: String?
    }

    let id: String
    let title: String
    let status: String
    let storyPoints: Double?
    let factoryIds: [String]
    let factoryRun: Run?

    var isComplete: Bool { status == "done" }
    func run(in factoryID: String) -> Run? {
        factoryRun?.factoryId == factoryID ? factoryRun : nil
    }

    func label(in factoryID: String) -> String {
        switch (status, run(in: factoryID)?.state) {
        case ("done", _): "Done"
        case (_, "running"): "Running"
        case (_, "needs_attention"): "Needs attention"
        case ("needs_approval", _): "Needs approval"
        case ("review", _): "In review"
        case ("blocked", _): "Blocked"
        default:
            if let factoryRun, factoryRun.factoryId != factoryID { "Previous Factory run" }
            else { storyPoints == nil ? "Needs story points" : "Queued" }
        }
    }
}

struct SATFactoryWorkspace: Decodable {
    var factories: [SATFactory]
    let agentIds: [String]
    let tickets: [SATFactoryTicket]
}

struct SATFactoryEvidence: Decodable {
    struct Result: Decodable, Identifiable {
        let claimId: String
        let name: String
        let agentId: String
        let output: String
        var id: String { claimId }
    }

    let results: [Result]
}

struct SATFactoryResponse: Decodable { let factory: SATFactory }
/// Only an authorized read started after the last refusal may restore Factory content.
struct SATFactoryReadAccess {
    private var latestGrant = 0
    private(set) var deniedThrough = 0
    var allowed: Bool { latestGrant > deniedThrough }

    mutating func record(allowed: Bool, read: Int) -> Bool {
        guard read > deniedThrough else { return false }
        if allowed {
            latestGrant = max(latestGrant, read)
        } else {
            guard read >= latestGrant else { return false }
            deniedThrough = read
        }
        return true
    }
}

struct SATFactoryAccess: Decodable {
    let ok: Bool
    static func readFailureMessage(_ error: Error) -> String {
        switch (error as? APIError)?.code {
        case "AGENTS_WAKING", "AGENTS_STARTUP_DELAYED", "RUNTIME_STARTING", "WORKSPACE_SYNCING":
            return "Factories will be available when the workspace reconnects."
        default:
            return "Couldn’t load Factories. \(UserFacingError.message(for: error))"
        }
    }
    static func isDenied(_ error: Error) -> Bool {
        guard let code = (error as? APIError)?.statusCode else { return false }
        return [401, 403, 404].contains(code)
    }
}
struct SATFactorySave: Encodable {
    let settings: SATFactorySettings
    let revision: Int?

    static func creationUnconfirmed(after error: Error) -> Bool {
        guard let error = error as? APIError else { return true }
        switch error {
        case .transport, .decode: return true
        case .http(let status, _, _): return status == 408 || status >= 500
        case .invalidURL: return false
        }
    }
}
struct SATFactoryScheduleSave: Encodable { let cadence: SATFactoryCadence; let revision: Int }


struct SATFactorySessionScope: Hashable {
    let workspace: SATWorkspaceScope
    let generation: UUID

    init(session: AppSession) {
        workspace = SATWorkspaceScope(session: session)
        generation = session.tenantSessionIdentity
    }

    func matchesIdentity(in session: AppSession) -> Bool {
        self == Self(session: session)
    }

    func isCurrent(in session: AppSession) -> Bool {
        session.phase == .active && !session.isBiometricLocked && matchesIdentity(in: session)
    }
}


// Keep pending schedule work in its workspace session when a floor is closed and reopened.
@Observable
final class SATFactoryFloorState {
    // Value-only teardown avoids the toolchain’s implicit isolated-deinit trap.
    deinit {}

    var factory: SATFactory
    var tickets: [SATFactoryTicket]
    var pendingCadence: SATFactoryCadence?
    var scheduleGeneration = 0
    private(set) var lastReadSequence: Int
    var needsRefresh = false
    var error: String?

    init(factory: SATFactory, tickets: [SATFactoryTicket], readSequence: Int = 0) {
        lastReadSequence = readSequence
        self.factory = factory
        self.tickets = tickets
    }

    func acceptRead(_ latest: SATFactory, tickets: [SATFactoryTicket], generation: Int, sequence: Int) -> Bool {
        guard sequence > lastReadSequence, generation == scheduleGeneration,
              latest.id == factory.id, latest.revision >= factory.revision else { return false }
        lastReadSequence = sequence
        factory = latest
        self.tickets = tickets
        needsRefresh = false
        return true
    }
}
