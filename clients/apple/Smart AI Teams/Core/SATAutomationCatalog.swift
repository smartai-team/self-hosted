import Foundation

struct SATPulseIntervalOption: Identifiable, Equatable {
    let id: String
    let label: String
    let expr: String
    var weekendExpr: String? = nil
}

struct SATCronSchedulePreset: Identifiable, Equatable {
    let id: String
    let label: String
    let expr: String
}

enum SATAutomationCatalog {
    static let manualIntervalID = "manual"
    static let customScheduleID = "custom"

    static let pulseIntervals: [SATPulseIntervalOption] = [
        .init(id: manualIntervalID, label: "Manual (only when pinging)", expr: ""),
        .init(id: "5m", label: "Every 5 min", expr: "*/5 * * * *"),
        .init(id: "10m", label: "Every 10 min", expr: "*/10 * * * *"),
        .init(id: "15m", label: "Every 15 min", expr: "*/15 * * * *"),
        .init(id: "15m_office", label: "Every 15m 9–5 M–F", expr: "*/15 9-17 * * 1-5"),
        .init(id: "15m_workday_plus_3h_weekend", label: "Every 15m 9am–9pm M–F + Every 3h Sat/Sun", expr: "*/15 9-21 * * 1-5", weekendExpr: "0 */3 * * 0,6"),
        .init(id: "15m_workday", label: "Every 15m 9am–9pm M–F", expr: "*/15 9-21 * * 1-5"),
        .init(id: "30m", label: "Every 30 min", expr: "*/30 * * * *"),
        .init(id: "30m_office", label: "Every 30m 9–5 M–F", expr: "*/30 9-17 * * 1-5"),
        .init(id: "30m_office_plus_4h_weekend", label: "Every 30m 9–5 M–F + Every 4h Sat/Sun", expr: "*/30 9-17 * * 1-5", weekendExpr: "0 */4 * * 0,6"),
        .init(id: "1h_office", label: "Every hour 9–5 M–F", expr: "0 9-17 * * 1-5"),
        .init(id: "weekday_9", label: "Weekdays at 9:00", expr: "0 9 * * 1-5"),
        .init(id: "mon_9", label: "Mondays at 9:00", expr: "0 9 * * 1"),
        .init(id: "1h", label: "Every hour", expr: "0 * * * *"),
        .init(id: "3h", label: "Every 3 hours", expr: "0 */3 * * *"),
        .init(id: "6h", label: "Every 6 hours", expr: "0 */6 * * *"),
        .init(id: "12h", label: "Every 12 hours", expr: "0 */12 * * *"),
        .init(id: "24h", label: "Every 24 hours", expr: "0 0 * * *"),
    ]

    static let cronPresets: [SATCronSchedulePreset] = [
        .init(id: "hourly", label: "Every hour", expr: "0 * * * *"),
        .init(id: "3h", label: "Every 3 hours", expr: "0 */3 * * *"),
        .init(id: "6h", label: "Every 6 hours", expr: "0 */6 * * *"),
        .init(id: "daily-9", label: "Every day at 9:00", expr: "0 9 * * *"),
        .init(id: "weekday-9", label: "Weekdays at 9:00", expr: "0 9 * * 1-5"),
        .init(id: "weekly-mon-9", label: "Mondays at 9:00", expr: "0 9 * * 1"),
        .init(id: customScheduleID, label: "Custom schedule…", expr: ""),
    ]

    static func pulseIntervals(forPaidPlan paid: Bool) -> [SATPulseIntervalOption] {
        paid ? pulseIntervals : pulseIntervals.filter { $0.id == manualIntervalID }
    }

    static func defaultPulseJobId(agentId: String) -> String {
        let slug = slugToken(agentId.isEmpty ? "main" : agentId)
        return "pulse-\(slug)"
    }

    static func isValidAgentID(_ id: String) -> Bool {
        id.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil
    }

    static func nextPulseIdentity(agentID: String, existing: [CronJobItem], reserveWeekend: Bool = false) -> (name: String, jobID: String) {
        let base = defaultPulseJobId(agentId: agentID)
        let ids = Set(existing.map { $0.jobId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let names = Set(existing.filter { job in
            let explicit = job.payload?.agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let belongs = explicit.isEmpty ? (job.jobId == base || job.jobId.hasPrefix(base + "-")) : explicit == agentID
            return belongs && !job.jobId.lowercased().hasSuffix("-weekend") && !(job.name ?? "").lowercased().hasSuffix("(weekend)")
        }.map { ($0.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let indexPattern = try? NSRegularExpression(pattern: "^pulse:\\s*@" + NSRegularExpression.escapedPattern(for: agentID) + "(?:\\s*\\((\\d+)\\))?$", options: .caseInsensitive)
        let usedIndexes = Set(names.compactMap { name -> Int? in
            let range = NSRange(name.startIndex..., in: name)
            guard let match = indexPattern?.firstMatch(in: name, range: range) else { return nil }
            if match.range(at: 1).location == NSNotFound { return 1 }
            guard let digits = Range(match.range(at: 1), in: name) else { return nil }
            return Int(name[digits])
        })
        var index = 1
        while true {
            let name = "Pulse: @" + agentID + (index == 1 ? "" : " (\(index))")
            let id = base + (index == 1 ? "" : "-\(index)")
            if !ids.contains(id.lowercased()), !names.contains(name.lowercased()), !usedIndexes.contains(index), (!reserveWeekend || !ids.contains((id + "-weekend").lowercased())) {
                return (name, id)
            }
            index += 1
        }
    }

    static func availableCronID(agentID: String, name: String, existing: [CronJobItem]) -> String {
        let base = defaultCronJobId(agentId: agentID, nameSeed: name)
        let ids = Set(existing.map { $0.jobId.lowercased() })
        var id = base; var index = 2
        while ids.contains(id.lowercased()) { id = base + "-\(index)"; index += 1 }
        return id
    }

    static func defaultCronJobId(agentId: String, nameSeed: String) -> String {
        let agent = slugToken(agentId.isEmpty ? "main" : agentId)
        let seed = slugToken(nameSeed.isEmpty ? "schedule-\(agent)" : nameSeed)
        return "cron-\(agent)-\(seed)"
    }

    static func defaultPulseMessage(agentId: String) -> String {
        let id = agentId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "main" : agentId
        return """
        Work the Smart AI Team task board as a long-running session until you're truly done.

        Scope:
        - Focus tasks assigned to your agentId that are not done.
        - Also handle tasks where you were mentioned (e.g. @\(id)) even if the task is done.
        - Keep going until there are no remaining tasks for you.

        Rules:
        - Leave concise comments as you make progress.
        - If you get stuck, move the task to blocked and state exactly what you need.
        - When you need input from the human, mention @human in a comment.
        - When you finish a task, mark it done.
        - End your response with a short summary of what you did.
        """
    }

    static func boardPulseName(agentDisplayName: String) -> String {
        "Pulse: @" + agentDisplayName
    }

    static func humanScheduleLabel(job: CronJobItem) -> String {
        if job.schedule?.kind == "manual" || job.scheduleLabel == "Manual" {
            return "Only when you start it"
        }
        guard let expr = job.schedule?.expr?.trimmingCharacters(in: .whitespacesAndNewlines), !expr.isEmpty else {
            return "On a schedule"
        }
        if let hit = pulseIntervals.first(where: { !$0.expr.isEmpty && $0.expr == expr }) {
            return hit.label
        }
        if let hit = cronPresets.first(where: { !$0.expr.isEmpty && $0.expr == expr }) {
            return hit.label
        }
        return "Repeats: \(expr)"
    }

    static func automationKindTitle(isPulse: Bool) -> String {
        isPulse ? "Board heartbeat" : "Scheduled task"
    }

    private static func slugToken(_ raw: String) -> String {
        var slug = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9-]+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "main" }
        if slug.first?.isNumber == true { slug = "agent-\(slug)" }
        if slug.first?.isLetter != true { slug = "job-\(slug)" }
        return slug
    }
}
