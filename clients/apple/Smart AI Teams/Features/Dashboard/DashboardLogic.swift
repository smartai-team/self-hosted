import Foundation

enum DashboardLogic {
    private static let pulseWindowMs: TimeInterval = 24 * 60 * 60

    static func greeting(for date: Date = Date(), workspaceName: String? = nil) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let base: String
        if hour < 12 { base = "Good morning" }
        else if hour < 17 { base = "Good afternoon" }
        else { base = "Good evening" }
        let name = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return base }
        return "\(base), \(name)"
    }

    static func formatCompactValue(_ value: Int?) -> String {
        guard let value else { return "—" }
        let n = Double(value)
        if abs(n) >= 1_000_000_000 { return String(format: "%.1fB", n / 1_000_000_000) }
        if abs(n) >= 1_000_000 { return String(format: "%.1fM", n / 1_000_000) }
        if abs(n) >= 1_000 { return String(format: "%.1fK", n / 1_000) }
        return "\(value)"
    }

    static func openTaskCount(_ tasks: [TaskItem]) -> Int {
        tasks.filter { task in
            let status = String(task.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !status.isEmpty && status != "done" && status != "cancelled"
        }.count
    }

    static func completedTaskCount(_ tasks: [TaskItem]) -> Int {
        tasks.filter { String($0.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == "done" }.count
    }

    static func approvalTaskCount(_ tasks: [TaskItem]) -> Int {
        tasks.filter { String($0.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == "needs_approval" }.count
    }

    static func activeAgentCount(_ agents: [AgentSummary]) -> Int {
        agents.filter { !($0.disabled == true) && $0.connected == true }.count
    }

    static func recentOpenTasks(_ tasks: [TaskItem], limit: Int = 5) -> [TaskItem] {
        tasks
            .filter { isOpenBoardTask($0) }
            .sorted { taskRecencyMs($0) > taskRecencyMs($1) }
            .prefix(limit)
            .map { $0 }
    }

    static func recentDoneTasks(_ tasks: [TaskItem], limit: Int = 5) -> [TaskItem] {
        tasks
            .filter { String($0.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == "done" }
            .sorted { taskRecencyMs($0) > taskRecencyMs($1) }
            .prefix(limit)
            .map { $0 }
    }

    static func workstreamProgress(_ workstream: OnboardingWorkstreamState?) -> Int {
        guard let workstream else { return 8 }
        let finished = workstream.steps?.filter { $0.status == "done" }.count ?? 0
        let total = workstream.steps?.count ?? 0
        if total > 0 {
            return max(8, min(100, Int((Double(finished) / Double(total) * 100).rounded())))
        }
        return workstream.isDone ? 100 : 8
    }

    static func workstreamNeedsFinish(_ workstream: OnboardingWorkstreamState?) -> Bool {
        guard let steps = workstream?.steps, !steps.isEmpty else { return false }
        return steps.contains { $0.status != "done" }
    }

    static func workstreamFullyDone(_ workstream: OnboardingWorkstreamState?) -> Bool {
        guard let steps = workstream?.steps, !steps.isEmpty else { return false }
        return steps.allSatisfy { $0.status == "done" }
    }

    static func setupInProgress(_ workstream: OnboardingWorkstreamState?) -> Bool {
        guard let workstream else { return false }
        return workstream.isRunning || workstreamNeedsFinish(workstream)
    }

    static func welcomePlanComplete(_ workstream: OnboardingWorkstreamState?) -> Bool {
        guard let workstream else { return false }
        return workstreamFullyDone(workstream)
            || (workstream.isDone && (workstream.steps?.isEmpty == false) && !workstreamNeedsFinish(workstream))
    }

    static func activeWorkstreamStep(_ workstream: OnboardingWorkstreamState?) -> OnboardingWorkstreamStep? {
        workstream?.steps?.first { $0.status == "running" }
    }

    static func onboardingAgentForStep(_ stepId: String) -> String {
        switch stepId {
        case "research_context": "researcher"
        case "publish_artifact", "publish_landing_page": "operator"
        case "connect_goals": "strategist"
        default: "main"
        }
    }

    static func agentDisplayName(for agentId: String, in agents: [AgentSummary]) -> String {
        agents.first(where: { $0.id == agentId })?.displayName ?? agentId
    }

    static func theaterAgents(
        liveAgents: [AgentSummary],
        workstream: OnboardingWorkstreamState?,
        activeAgentId: String
    ) -> [DashboardTheaterAgent] {
        let enabled = liveAgents.filter { !($0.disabled == true) }
        if !enabled.isEmpty {
            return enabled.enumerated().map { index, agent in
                let active = workstream?.isRunning == true && (agent.id == activeAgentId || index == 0)
                return DashboardTheaterAgent(id: agent.id, role: agent.displayName, active: active)
            }
        }
        return []
    }

    static func weeklyCompletions(_ tasks: [TaskItem], now: Date = Date()) -> (current: Int, previous: Int, estimated: Int, missing: Int) {
        var counts = (current: 0, previous: 0, estimated: 0, missing: 0)
        for task in tasks where task.status == "done" {
            let event = task.history?.last { event in
                event.changes.contains { $0.field == "status" && $0.to.contains("done") }
            }
            guard let date = parseISO(event?.createdAt ?? task.updatedAt), date <= now else {
                counts.missing += 1
                continue
            }
            let age = now.timeIntervalSince(date)
            guard age < 14 * 86400 else { continue }
            if event == nil { counts.estimated += 1 }
            if age < 7 * 86400 { counts.current += 1 } else { counts.previous += 1 }
        }
        return counts
    }

    static func topAgents(
        agents: [AgentSummary],
        analytics: AnalyticsSummaryResponse?
    ) -> [AgentSummary] {
        let enabled = agents.filter { !($0.disabled == true) }
        let order = analytics?.topAgentsByRequests?.map(\.agentId) ?? enabled.map(\.id)
        let byId = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, $0) })
        return order.compactMap { byId[$0] }.prefix(8).map { $0 }
    }

    static func enrichedTopAgents(
        agents: [AgentSummary],
        analytics: AnalyticsSummaryResponse?,
        limit: Int = 5
    ) -> [DashboardEnrichedAgent] {
        let top = topAgents(agents: agents, analytics: analytics)
        let statsById = Dictionary(
            uniqueKeysWithValues: (analytics?.topAgentsByRequests ?? []).map { ($0.agentId, $0) }
        )
        return top.prefix(limit).map { agent in
            let stats = statsById[agent.id]
            return DashboardEnrichedAgent(
                agent: agent,
                requests: stats?.requests,
                lastSeenAt: stats?.lastSeenAt
            )
        }
    }

    static func recentTasksForWidget(_ tasks: [TaskItem], limit: Int = 5) -> [TaskItem] {
        tasks
            .filter { !$0.id.isEmpty }
            .sorted { lhs, rhs in
                let delta = taskRecencyMs(rhs) - taskRecencyMs(lhs)
                if delta != 0 { return delta > 0 }
                return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
            }
            .prefix(limit)
            .map { $0 }
    }

    static func assigneeSummary(for task: TaskItem) -> String {
        let ids = (task.assigneeIds ?? []).filter { !$0.isEmpty }
        if ids.isEmpty { return "Unassigned" }
        if ids.count > 2 {
            return ids.prefix(2).map { "@\($0)" }.joined(separator: ", ") + " +\(ids.count - 2)"
        }
        return ids.map { "@\($0)" }.joined(separator: ", ")
    }

    static func selectDashboardArtifacts(
        commandCenter: CommandCenterSummary?,
        workstream: OnboardingWorkstreamState?,
        limit: Int = 5
    ) -> [DashboardBriefArtifact] {
        var items: [DashboardBriefArtifact] = []
        var seen = Set<String>()
        let landingUrl = workstream?.artifactUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let candidates = commandCenter?.publicPresence?.recentArtifacts?
            .filter { !$0.id.isEmpty && ($0.status ?? "active") != "archived" } ?? []

        for artifact in candidates {
            let key = artifactDedupeKey(id: artifact.id, url: artifact.url, path: artifact.path)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            items.append(
                DashboardBriefArtifact(
                    id: artifact.id,
                    title: (artifact.title ?? "Untitled artifact").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "Untitled artifact"
                        : (artifact.title ?? "Untitled artifact"),
                    kind: artifact.kind,
                    url: artifact.url,
                    path: artifact.path,
                    agentId: artifact.agentId ?? "main",
                    mimeType: artifact.mimeType,
                    visibility: artifact.visibility
                )
            )
            if items.count >= limit { break }
        }

        if !landingUrl.isEmpty, items.count < limit {
            let hasLanding = items.contains { artifactUrlsMatch($0.url, landingUrl) }
            if !hasLanding {
                let key = artifactDedupeKey(id: "onboarding-landing", url: landingUrl, path: nil)
                if !seen.contains(key) {
                    items.append(
                        DashboardBriefArtifact(
                            id: "onboarding-landing",
                            title: "Landing page",
                            kind: "landing_page",
                            url: landingUrl,
                            path: nil,
                            agentId: "main",
                            mimeType: "text/html",
                            visibility: "public"
                        )
                    )
                }
            }
        }

        return Array(items.prefix(limit))
    }

    static func buildPulseSubtitle(
        tasks: [TaskItem],
        openCount: Int,
        activeCount: Int,
        approvalCount: Int,
        analytics: AnalyticsSummaryResponse?,
        publicArtifactCount: Int,
        hostedAppCount: Int
    ) -> String {
        let completed24h = countTasksCompletedInPast24h(tasks)
        if completed24h > 0 {
            return "\(completed24h) task\(completed24h == 1 ? "" : "s") completed in the past 24 hours."
        }

        let recent = recentAnalyticsTotals(analytics)
        let created24h = max(countTasksCreatedInPast24h(tasks), recent.tasksCreated)
        if created24h > 0 {
            return "\(created24h) task\(created24h == 1 ? "" : "s") created in the past 24 hours."
        }

        let updated24h = countTasksUpdatedInPast24h(tasks)
        if updated24h > 0 {
            return "\(updated24h) task\(updated24h == 1 ? "" : "s") updated in the past 24 hours."
        }

        if recent.tokens > 0 {
            return "\(formatCompactValue(recent.tokens)) token\(recent.tokens == 1 ? "" : "s") used in the past 24 hours."
        }

        if openCount > 0 {
            return "\(openCount) open task\(openCount == 1 ? "" : "s") in the queue."
        }

        if approvalCount > 0 {
            return "\(approvalCount) task\(approvalCount == 1 ? "" : "s") waiting for approval."
        }

        if activeCount > 0 {
            return "\(activeCount) agent\(activeCount == 1 ? "" : "s") online and ready."
        }

        if recent.apiRequests > 0 {
            return "\(formatCompactValue(recent.apiRequests)) API request\(recent.apiRequests == 1 ? "" : "s") in the past 24 hours."
        }

        if publicArtifactCount > 0 || hostedAppCount > 0 {
            var parts: [String] = []
            if publicArtifactCount > 0 {
                parts.append("\(publicArtifactCount) public artifact\(publicArtifactCount == 1 ? "" : "s")")
            }
            if hostedAppCount > 0 {
                parts.append("\(hostedAppCount) hosted app\(hostedAppCount == 1 ? "" : "s")")
            }
            return "\(parts.joined(separator: " and ")) live — open shipped work or chat with your main agent."
        }

        return "Your AI team is ready. Chat with your main agent or create a task to get started."
    }

    static func briefArtifactAsItem(_ artifact: DashboardBriefArtifact) -> ArtifactItem {
        ArtifactItem(
            id: artifact.id,
            agentId: artifact.agentId,
            title: artifact.title,
            kind: artifact.kind,
            description: nil,
            url: artifact.url,
            path: artifact.path,
            mimeType: artifact.mimeType,
            tags: nil,
            projectId: nil,
            status: "active",
            visibility: artifact.visibility,
            publicSlug: nil,
            publicUrl: nil,
            createdAt: nil,
            updatedAt: nil
        )
    }

    // MARK: - Private

    private static func isOpenBoardTask(_ task: TaskItem) -> Bool {
        let status = String(task.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !task.id.isEmpty && status != "done" && status != "cancelled"
    }

    private static func taskRecencyMs(_ task: TaskItem) -> TimeInterval {
        if let updated = parseISO(task.updatedAt) { return updated.timeIntervalSince1970 }
        if let created = parseISO(task.createdAt) { return created.timeIntervalSince1970 }
        return 0
    }

    private static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return SATDateFormat.parseISO(raw)
    }

    private static func countTasksCompletedInPast24h(_ tasks: [TaskItem]) -> Int {
        let cutoff = Date().addingTimeInterval(-pulseWindowMs)
        return tasks.filter { task in
            guard String(task.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == "done" else { return false }
            let stamp = parseISO(task.updatedAt) ?? parseISO(task.createdAt)
            return stamp.map { $0 >= cutoff } ?? false
        }.count
    }

    private static func countTasksCreatedInPast24h(_ tasks: [TaskItem]) -> Int {
        let cutoff = Date().addingTimeInterval(-pulseWindowMs)
        return tasks.filter { task in
            guard let stamp = parseISO(task.createdAt) else { return false }
            return stamp >= cutoff
        }.count
    }

    private static func countTasksUpdatedInPast24h(_ tasks: [TaskItem]) -> Int {
        let cutoff = Date().addingTimeInterval(-pulseWindowMs)
        return tasks.filter { task in
            guard let stamp = parseISO(task.updatedAt) else { return false }
            return stamp >= cutoff
        }.count
    }

    private struct RecentAnalyticsTotals {
        var tasksCompleted = 0
        var tasksCreated = 0
        var tokens = 0
        var apiRequests = 0
    }

    private static func recentAnalyticsTotals(_ analytics: AnalyticsSummaryResponse?) -> RecentAnalyticsTotals {
        guard let series = analytics?.series, !series.isEmpty else {
            return RecentAnalyticsTotals()
        }
        let cutoff = Date().addingTimeInterval(-pulseWindowMs)
        var acc = RecentAnalyticsTotals()
        for day in series {
            guard let dayRaw = day.day, let dayDate = parseISO(dayRaw), dayDate >= cutoff else { continue }
            acc.tasksCompleted += day.tasksCompleted ?? 0
            acc.tasksCreated += day.tasksCreated ?? 0
            acc.tokens += day.tokens ?? 0
            acc.apiRequests += day.apiRequests ?? 0
        }
        return acc
    }

    private static func artifactDedupeKey(id: String, url: String?, path: String?) -> String {
        let u = url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !u.isEmpty { return "url:\(u.lowercased())" }
        let p = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !p.isEmpty { return "path:\(p.lowercased())" }
        return "id:\(id.lowercased())"
    }

    private static func artifactUrlsMatch(_ left: String?, _ right: String) -> Bool {
        let l = left?.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        let r = right.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return l == r
    }
}
