import Foundation
import Observation

struct SATAgentIdentity: Equatable {
    var name: String?
    var iconId: String?
    var iconColorId: String?
    var authoritative: Bool = false
}

/// Shared agent profile icons, including custom `#rrggbb` colors from the web picker.
@MainActor
@Observable
final class SATAgentIdentityDirectory {
    static let shared = SATAgentIdentityDirectory()

    private(set) var revision = 0
    private var byId: [String: SATAgentIdentity] = [:]
    private(set) var scope: String?
    private var hydratedAt: [String: TimeInterval] = [:]
    private var inFlight: Set<String> = []
    private var generation = 0
    private var writes: [String: Int] = [:]
    private var reads: [String: Int] = [:]
    private var hasSelectedScope = false

    struct ReadToken {
        let scope: String
        let generation: Int
        let agent: String
        let writes: Int
        let reads: Int
    }

    func activate(scope next: String?) {
        hasSelectedScope = true
        guard scope != next else { return }
        scope = next
        byId = [:]
        hydratedAt = [:]
        inFlight = []
        writes = [:]
        reads = [:]
        generation += 1
        revision += 1
    }

    func prepare(scope next: String) {
        if !hasSelectedScope { activate(scope: next) }
    }

    func readToken(id: String, scope expected: String) -> ReadToken? {
        guard scope == expected else { return nil }
        let id = Self.key(id)
        reads[id, default: 0] += 1
        return writeToken(id: id, scope: expected)
    }

    /// Starting a write must not cancel reads: an unsuccessful write leaves
    /// existing hydration free to finish and release its reservation.
    func writeToken(id: String, scope expected: String) -> ReadToken? {
        guard scope == expected else { return nil }
        let id = Self.key(id)
        return ReadToken(scope: expected, generation: generation, agent: id, writes: writes[id] ?? 0, reads: reads[id] ?? 0)
    }

    func isCurrent(_ token: ReadToken) -> Bool {
        scope == token.scope && generation == token.generation && (writes[token.agent] ?? 0) == token.writes && (reads[token.agent] ?? 0) == token.reads
    }

    func acceptSaved(id: String, name: String?, iconId: String?, iconColorId: String?, token: ReadToken) {
        // A read begun while Save is in flight must not prevent the confirmed
        // write from being adopted. Saves invalidate every older read instead.
        guard scope == token.scope, generation == token.generation, (writes[token.agent] ?? 0) == token.writes else { return }
        writes[Self.key(id), default: 0] += 1
        reads["__roster__", default: 0] += 1
        remember(id: id, name: name, iconId: iconId, iconColorId: iconColorId, authoritative: true, scope: token.scope)
        completeBackfill(id: id, scope: token.scope, success: true)
    }

    /// User-driven list reads refresh details at most once per 30 seconds.
    /// Failed and newly added profiles remain eligible on the next list read.
    func beginBackfill(_ agents: [AgentSummary], scope expected: String, force: Bool = false, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [AgentSummary] {
        guard scope == expected else { return [] }
        return agents.filter { agent in
            let id = Self.key(agent.id)
            guard !inFlight.contains(id), force || now - (hydratedAt[id] ?? -.infinity) >= 30 else { return false }
            inFlight.insert(id)
            return true
        }
    }

    func completeBackfill(id: String, scope expected: String, success: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard scope == expected else { return }
        let id = Self.key(id)
        inFlight.remove(id)
        if success { hydratedAt[id] = now }
        else { hydratedAt.removeValue(forKey: id) }
    }

    func record(for agentId: String) -> SATAgentIdentity? {
        byId[Self.key(agentId)]
    }

    func ingest(_ agents: [AgentSummary], scope expected: String? = nil) {
        if let expected, scope != expected { return }
        for agent in agents {
            remember(
                id: agent.id,
                name: agent.name,
                iconId: agent.iconId,
                iconColorId: agent.iconColorId,
                authoritative: false
            )
        }
    }

    /// `authoritative` is the agent detail payload, which reads IDENTITY.md.
    /// A later agents-list preset must not cover a custom hex learned from that payload.
    func remember(id: String, name: String?, iconId: String?, iconColorId: String?, authoritative: Bool, scope expected: String? = nil) {
        if let expected, scope != expected { return }
        let key = Self.key(id)
        guard !key.isEmpty else { return }
        let prev = byId[key]
        let keepSaved = prev?.authoritative == true && !authoritative
        let next = SATAgentIdentity(
            name: keepSaved ? (prev?.name ?? nonempty(name)) : (nonempty(name) ?? prev?.name),
            iconId: keepSaved ? prev?.iconId : (nonempty(iconId) ?? prev?.iconId),
            iconColorId: keepSaved
                ? prev?.iconColorId
                : (SATProfileIcon.normalizedHex(iconColorId) ?? nonempty(iconColorId) ?? prev?.iconColorId),
            authoritative: authoritative || prev?.authoritative == true
        )
        guard next != prev else { return }
        byId[key] = next
        revision += 1
    }

    func resolve(
        agentId: String,
        iconId: String?,
        iconColorId: String?,
        displayName: String?
    ) -> (iconId: String?, colorId: String?, name: String?) {
        _ = revision
        let cached = record(for: agentId)
        let resolvedIcon: String?
        let colorId: String?
        if cached?.authoritative == true || nonempty(cached?.iconId) != nil || nonempty(cached?.iconColorId) != nil {
            resolvedIcon = nonempty(cached?.iconId) ?? nonempty(iconId)
            colorId = nonempty(cached?.iconColorId) ?? nonempty(iconColorId)
        } else {
            resolvedIcon = nonempty(iconId)
            colorId = nonempty(iconColorId)
        }
        let explicitName = nonempty(displayName)
        let name: String?
        if cached?.authoritative == true, let cachedName = nonempty(cached?.name) {
            name = cachedName
        } else if let explicitName, explicitName.caseInsensitiveCompare(Self.key(agentId)) != .orderedSame {
            name = explicitName
        } else {
            name = nonempty(cached?.name) ?? explicitName
        }
        return (resolvedIcon, colorId, name)
    }

    private static func key(_ agentId: String) -> String {
        agentId
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func nonempty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
