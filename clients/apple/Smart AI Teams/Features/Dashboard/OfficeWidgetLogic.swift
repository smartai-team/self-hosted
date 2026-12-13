import Foundation

enum OfficeWidgetArchetype: String, CaseIterable {
    case wizard, engineer, analyst, `operator`, creator, guardian
}

enum OfficeWidgetZone: String, CaseIterable, Identifiable {
    case focus, planning, review, help, lounge, terminal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .focus: "Focus"
        case .planning: "Planning"
        case .review: "Review"
        case .help: "Help"
        case .lounge: "Lounge"
        case .terminal: "Terminal"
        }
    }

    var center: CGPoint {
        switch self {
        case .focus: CGPoint(x: 0.16, y: 0.34)
        case .planning: CGPoint(x: 0.50, y: 0.56)
        case .review: CGPoint(x: 0.82, y: 0.34)
        case .help: CGPoint(x: 0.82, y: 0.72)
        case .lounge: CGPoint(x: 0.20, y: 0.80)
        case .terminal: CGPoint(x: 0.50, y: 0.16)
        }
    }

    var spots: [CGPoint] {
        switch self {
        case .focus:
            [CGPoint(x: 0.12, y: 0.28), CGPoint(x: 0.22, y: 0.28), CGPoint(x: 0.16, y: 0.44)]
        case .planning:
            [CGPoint(x: 0.50, y: 0.42), CGPoint(x: 0.43, y: 0.56), CGPoint(x: 0.57, y: 0.56), CGPoint(x: 0.50, y: 0.66)]
        case .review:
            [CGPoint(x: 0.77, y: 0.28), CGPoint(x: 0.87, y: 0.28), CGPoint(x: 0.82, y: 0.44)]
        case .help:
            [CGPoint(x: 0.80, y: 0.72), CGPoint(x: 0.90, y: 0.72), CGPoint(x: 0.72, y: 0.72)]
        case .lounge:
            [CGPoint(x: 0.12, y: 0.78), CGPoint(x: 0.22, y: 0.86), CGPoint(x: 0.32, y: 0.78)]
        case .terminal:
            [CGPoint(x: 0.50, y: 0.16), CGPoint(x: 0.42, y: 0.16), CGPoint(x: 0.58, y: 0.16)]
        }
    }
}

struct OfficeWidgetPresence: Identifiable, Equatable {
    let id: String
    var x: CGFloat
    var y: CGFloat
    let zone: OfficeWidgetZone
    let archetype: OfficeWidgetArchetype
    let connected: Bool
    let runningPulse: Bool
    let taskTitle: String?
    var dimmed = false
    var linedUp = false
}

enum OfficeWidgetLogic {
    static func hashId(_ value: String) -> Int {
        var hash = 0
        for scalar in value.unicodeScalars {
            hash = (hash &* 33 &+ Int(scalar.value)) & 0x7fff_ffff
        }
        return hash
    }

    static func zone(from status: String?, runningPulse: Bool) -> OfficeWidgetZone {
        if runningPulse { return .terminal }
        switch String(status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) {
        case "in_progress": return .focus
        case "review", "needs_approval": return .review
        case "blocked": return .help
        case "done": return .lounge
        case "assigned", "inbox": return .planning
        default: return .planning
        }
    }

    static func archetype(for agentId: String, overrides: [String: String]) -> OfficeWidgetArchetype {
        if let raw = overrides[agentId]?.lowercased(),
           let match = OfficeWidgetArchetype(rawValue: raw) {
            return match
        }
        let order = OfficeWidgetArchetype.allCases
        return order[hashId(agentId) % order.count]
    }

    static func accentColors(for agentId: String, archetype: OfficeWidgetArchetype) -> (accent: String, shade: String) {
        switch archetype {
        case .wizard: ("#a78bfa", "#6d28d9")
        case .engineer: ("#60a5fa", "#1d4ed8")
        case .analyst: ("#67e8f9", "#0e7490")
        case .operator: ("#34d399", "#047857")
        case .creator: ("#f472b6", "#be185d")
        case .guardian: ("#f59e0b", "#b45309")
        }
    }

    static func buildPresence(
        agents: [AgentSummary],
        tasks: [TaskItem],
        runningAgentIds: Set<String>,
        archetypeOverrides: [String: String]
    ) -> [OfficeWidgetPresence] {
        let enabled = agents.filter { !($0.disabled == true) }
        var tasksByAgent: [String: [TaskItem]] = [:]
        for task in tasks {
            for rawId in task.assigneeIds ?? [] {
                let id = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                tasksByAgent[id, default: []].append(task)
            }
        }

        var zoneBuckets = Dictionary(uniqueKeysWithValues: OfficeWidgetZone.allCases.map { ($0, [OfficeWidgetPresence]()) })

        for agent in enabled {
            let sortedTasks = (tasksByAgent[agent.id] ?? []).sorted { lhs, rhs in
                priority(lhs.status) < priority(rhs.status)
            }
            let running = runningAgentIds.contains(agent.id)
            let zone = zone(from: sortedTasks.first?.status, runningPulse: running)
            let archetype = archetype(for: agent.id, overrides: archetypeOverrides)
            zoneBuckets[zone, default: []].append(
                OfficeWidgetPresence(
                    id: agent.id,
                    x: 0.5,
                    y: 0.5,
                    zone: zone,
                    archetype: archetype,
                    connected: agent.connected == true,
                    runningPulse: running,
                    taskTitle: sortedTasks.first?.title
                )
            )
        }

        var output: [OfficeWidgetPresence] = []
        for zone in OfficeWidgetZone.allCases {
            let spots = zone.spots
            let rows = (zoneBuckets[zone] ?? []).sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
            for (index, row) in rows.enumerated() {
                let spot = spots[index % spots.count]
                let overflow = index / spots.count
                output.append(
                    OfficeWidgetPresence(
                        id: row.id,
                        x: min(0.95, spot.x + CGFloat(overflow % 3) * 0.02),
                        y: min(0.94, spot.y + CGFloat(overflow / 3) * 0.02),
                        zone: row.zone,
                        archetype: row.archetype,
                        connected: row.connected,
                        runningPulse: row.runningPulse,
                        taskTitle: row.taskTitle
                    )
                )
            }
        }
        return output
    }

    static func applyZoneFocus(_ presence: [OfficeWidgetPresence], selectedZone: OfficeWidgetZone?) -> [OfficeWidgetPresence] {
        guard let selectedZone else { return presence }
        let scoped = presence.filter { $0.zone == selectedZone }.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
        let center = selectedZone.center
        let spacing: CGFloat = scoped.count > 6 ? 0.06 : 0.08
        let startX = center.x - (CGFloat(scoped.count - 1) * spacing) / 2
        let lineY = min(0.86, max(0.24, center.y + 0.14))
        var linePositions: [String: CGPoint] = [:]
        for (index, row) in scoped.enumerated() {
            linePositions[row.id] = CGPoint(x: min(0.92, max(0.08, startX + CGFloat(index) * spacing)), y: lineY)
        }
        return presence.map { row in
            var copy = row
            if row.zone != selectedZone {
                copy.dimmed = true
                copy.linedUp = false
                return copy
            }
            if let pos = linePositions[row.id] {
                copy.x = pos.x
                copy.y = pos.y
            }
            copy.linedUp = true
            copy.dimmed = false
            return copy
        }
    }

    static func zoneCounts(_ presence: [OfficeWidgetPresence]) -> [OfficeWidgetZone: Int] {
        var counts = Dictionary(uniqueKeysWithValues: OfficeWidgetZone.allCases.map { ($0, 0) })
        for row in presence { counts[row.zone, default: 0] += 1 }
        return counts
    }

    private static func priority(_ status: String?) -> Int {
        switch String(status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) {
        case "in_progress": return 0
        case "review", "needs_approval": return 1
        default: return 2
        }
    }
}
