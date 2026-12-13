import AppIntents

struct AgentEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Agent")
    static var defaultQuery = AgentEntityQuery()

    let id: String
    let title: String
    let subtitle: String?

    var displayRepresentation: DisplayRepresentation {
        if let subtitle, !subtitle.isEmpty {
            return DisplayRepresentation(title: "\(title)", subtitle: "@\(id) · \(subtitle)")
        }
        return DisplayRepresentation(title: "\(title)", subtitle: "@\(id)")
    }
}

struct AgentEntityQuery: EntityQuery {
    func entities(for identifiers: [AgentEntity.ID]) async throws -> [AgentEntity] {
        let all = try await SATShortcutsRuntime.fetchAgentEntities()
        if identifiers.isEmpty { return all }
        return all.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [AgentEntity] {
        try await SATShortcutsRuntime.fetchAgentEntities()
    }
}
