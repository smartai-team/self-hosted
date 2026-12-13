import Foundation

enum PreviewData {
    private static var dueTomorrow: String {
        let d = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return SATDateFormat.encodeISO(d)
    }

    static let projects: [ProjectItem] = [
        ProjectItem(id: "mobile-app", name: "Mobile app", color: "#6366f1", prompt: "Native iOS for Mission Control.", description: nil, teamIds: [], updatedAt: nil),
        ProjectItem(id: "launch", name: "Launch", color: "#10b981", prompt: "TestFlight and production readiness.", description: nil, teamIds: [], updatedAt: nil),
    ]

    static let tasks: [TaskItem] = [
        TaskItem(id: "t1", title: "Ship onboarding pulse", status: "in_progress", priority: "p1", assigneeIds: ["main"], description: "Wire mobile auth + workspace launch.", projectId: "mobile-app", dueAt: dueTomorrow, createdAt: nil, updatedAt: nil),
        TaskItem(id: "t2", title: "Review agent outputs", status: "inbox", priority: "p2", assigneeIds: ["research"], description: nil, projectId: "launch", dueAt: nil, createdAt: nil, updatedAt: nil),
        TaskItem(id: "t3", title: "Approve launch checklist", status: "review", priority: "p1", assigneeIds: ["ops"], description: nil, projectId: "launch", dueAt: dueTomorrow, createdAt: nil, updatedAt: nil),
    ]

    static let sessions: [ChatSession] = [
        ChatSession(
            id: "s-dm-main",
            agentId: "main",
            title: "@main",
            sessionKey: "agent:main:main",
            channelId: nil,
            channelName: nil,
            mode: "agent_main",
            lastMessageAt: nil,
            lastSnippet: "Weekly planning recap",
            updatedAt: nil,
            createdAt: nil,
            isPinned: nil,
            isUnread: nil
        ),
        ChatSession(
            id: "s-sub-research",
            agentId: "research",
            title: "Competitive scan",
            sessionKey: "chat:s-sub-research",
            channelId: nil,
            channelName: nil,
            mode: "custom",
            lastMessageAt: nil,
            lastSnippet: "Drafting comparison table",
            updatedAt: nil,
            createdAt: nil,
            isPinned: nil,
            isUnread: nil
        ),
        ChatSession(
            id: "s-ch-launch",
            agentId: "main",
            title: "#launch",
            sessionKey: "channel:channel-launch:agent:main",
            channelId: "channel-launch",
            channelName: "launch",
            mode: "custom",
            lastMessageAt: nil,
            lastSnippet: "Ship checklist for TestFlight",
            updatedAt: nil,
            createdAt: nil,
            isPinned: nil,
            isUnread: nil
        ),
    ]

    static let meetings: [MeetingItem] = [
        MeetingItem(
            id: "mtg_preview",
            teamId: "_adhoc",
            title: "Launch sync",
            scheduledAt: nil,
            status: "in_progress",
            type: "text",
            participantIds: ["main", "ops"],
            messages: [
                MeetingMessage(from: "human", content: "What is blocking TestFlight?", createdAt: nil),
                MeetingMessage(from: "main", content: "Signing and backend deploy are the two gates.", createdAt: nil)
            ],
            createdAt: nil,
            updatedAt: nil
        ),
    ]

    static let agents: [AgentSummary] = [
        AgentSummary(id: "main", name: "Main", emoji: "🎯", role: "Coordinator", disabled: false, connected: true, sessionsCount: 4, iconId: "bean--65a8f3", iconColorId: "pearl"),
        AgentSummary(id: "research", name: "Research", emoji: "🔎", role: "Analyst", disabled: false, connected: true, sessionsCount: 2, iconId: "cat--ff984d", iconColorId: "#edf1f7"),
        AgentSummary(id: "ops", name: "Ops", emoji: "⚙️", role: "Operator", disabled: false, connected: true, sessionsCount: 1, iconId: "sprout--62c995", iconColorId: "charcoal"),
    ]

    static let completedTasks: [TaskItem] = [
        TaskItem(id: "t-done-1", title: "Publish onboarding landing page", status: "done", priority: "p1", assigneeIds: ["main"], description: nil, projectId: "launch", dueAt: nil, createdAt: nil, updatedAt: nil),
        TaskItem(id: "t-done-2", title: "Research market context", status: "done", priority: "p2", assigneeIds: ["research"], description: nil, projectId: "launch", dueAt: nil, createdAt: nil, updatedAt: nil),
    ]

    static let analytics = AnalyticsSummaryResponse(
        ok: true,
        totals: AnalyticsTotals(apiRequests: 128, tasksCreated: 6, tasksCompleted: 4, comments: 12, tokens: 8420),
        series: [
            AnalyticsSeriesDay(day: "2026-06-01", apiRequests: 12, tasksCreated: 1, tasksCompleted: 0, comments: 2, tokens: 800),
            AnalyticsSeriesDay(day: "2026-06-02", apiRequests: 18, tasksCreated: 2, tasksCompleted: 1, comments: 3, tokens: 1200),
            AnalyticsSeriesDay(day: "2026-06-03", apiRequests: 22, tasksCreated: 1, tasksCompleted: 2, comments: 1, tokens: 900),
            AnalyticsSeriesDay(day: "2026-06-04", apiRequests: 16, tasksCreated: 0, tasksCompleted: 0, comments: 2, tokens: 1100),
            AnalyticsSeriesDay(day: "2026-06-05", apiRequests: 28, tasksCreated: 1, tasksCompleted: 1, comments: 2, tokens: 1400),
            AnalyticsSeriesDay(day: "2026-06-06", apiRequests: 20, tasksCreated: 1, tasksCompleted: 0, comments: 1, tokens: 1520),
            AnalyticsSeriesDay(day: "2026-06-07", apiRequests: 12, tasksCreated: 0, tasksCompleted: 0, comments: 1, tokens: 500),
        ],
        topAgentsByRequests: [
            AnalyticsTopAgent(agentId: "main", requests: 64, lastSeenAt: nil),
            AnalyticsTopAgent(agentId: "research", requests: 41, lastSeenAt: nil),
        ]
    )

    static let commandCenter = CommandCenterSummary(
        revenue: CommandCenterRevenue(amount: 128.50, currency: "USD", stripeConnected: false),
        tasks: CommandCenterTasks(open: 3, done: 2, needsApproval: 1),
        publicPresence: CommandCenterPublicPresence(
            publicArtifacts: 1,
            liveApps: 0,
            recentArtifacts: [
                CommandCenterRecentArtifact(
                    id: "artifacts-power-demo",
                    title: "Artifacts Power Demo",
                    kind: "site",
                    url: "/api/fs/main/preview/artifacts/artifacts-power-demo/",
                    path: "artifacts/artifacts-power-demo/index.html",
                    agentId: "main",
                    mimeType: "text/html",
                    visibility: "public",
                    status: "active"
                ),
            ]
        ),
        sales: CommandCenterSales(
            stripeConnected: false, accountName: nil, accountId: nil, status: "not_connected",
            products: 0, prices: nil, checkoutLinks: 0, activeSubscriptions: nil, revenueUsd: 0,
            setupSteps: ["Connect Stripe", "Choose account", "Import products", "Approve checkout link"], error: nil
        ),
        growth: CommandCenterGrowth(adAccounts: 0, campaigns: 0, spendUsd: 0, pendingApprovals: 1),
        outreach: CommandCenterOutreach(provider: nil, domain: nil, status: "not_configured", sent: 0, queued: 0),
        team: CommandCenterTeam(taskCount: 5, artifactCount: 2, dbTables: 0),
        brief: "Demo workspace with active agents and shipped landing work."
    )

    static let onboardingWorkstream = OnboardingWorkstreamState(
        status: "running",
        startedAt: SATDateFormat.encodeISO(Date()),
        completedAt: nil,
        steps: [
            OnboardingWorkstreamStep(id: "prepare_workspace", title: "Prepare workspace", detail: "Setting up your team files and mission context.", status: "done", taskId: nil, artifactId: nil, agentId: "main", startedAt: nil, completedAt: nil),
            OnboardingWorkstreamStep(id: "research_context", title: "Research context", detail: "Scanning your domain and market signals.", status: "running", taskId: nil, artifactId: nil, agentId: "researcher", startedAt: nil, completedAt: nil),
            OnboardingWorkstreamStep(id: "publish_landing_page", title: "Publish landing page", detail: "Assembling your first public artifact.", status: "pending", taskId: nil, artifactId: nil, agentId: "operator", startedAt: nil, completedAt: nil),
        ],
        artifactId: "onboarding-landing-page",
        artifactUrl: "/api/fs/main/preview/onboarding/landing-page/",
        summary: "Welcome plan in progress.",
        error: nil
    )

    static let artifacts: [ArtifactItem] = [
        ArtifactItem(
            id: "artifacts-power-demo",
            agentId: "main",
            title: "Artifacts Power Demo",
            kind: "site",
            description: "Interactive demo page agents can publish to the workspace.",
            url: nil,
            path: "artifacts/artifacts-power-demo/index.html",
            mimeType: "text/html",
            tags: ["demo"],
            projectId: "mobile-app",
            status: "active",
            visibility: "public",
            publicSlug: "artifacts-power-demo",
            publicUrl: nil,
            createdAt: nil,
            updatedAt: nil
        ),
        ArtifactItem(
            id: "launch-brief",
            agentId: "ops",
            title: "Launch brief",
            kind: "doc",
            description: "Checklist and narrative for TestFlight.",
            url: nil,
            path: nil,
            mimeType: nil,
            tags: nil,
            projectId: "launch",
            status: "active",
            visibility: "private",
            publicSlug: nil,
            publicUrl: nil,
            createdAt: nil,
            updatedAt: nil
        ),
    ]

    static let notifications: [SATNotification] = [
        SATNotification(
            id: "n1",
            to: "human",
            from: "main",
            text: "@human Can you confirm TestFlight signing before we ship the mobile build?",
            taskId: "t1",
            commentId: "c_preview",
            createdAt: nil,
            readAt: nil
        ),
    ]

    static let teams: [TeamItem] = [
        TeamItem(id: "core", name: "Core team", members: ["main", "ops"], lead: "main", createdAt: nil, updatedAt: nil),
        TeamItem(id: "research", name: "Research", members: ["research"], lead: "research", createdAt: nil, updatedAt: nil),
    ]

    static let agentsMdOrgOverlay = """
    <!-- MC_ORG_CHART_START -->
    ```json
    {
      "version": 1,
      "updatedAt": "2026-06-01T12:00:00.000Z",
      "nodes": {
        "human": { "parent": null },
        "main": { "parent": "human" },
        "research": { "parent": "main" },
        "ops": { "parent": "main" }
      }
    }
    ```
    <!-- MC_ORG_CHART_END -->
    """

    static let cronJobs: [CronJobItem] = [
        CronJobItem(
            jobId: "pulse-main",
            name: "Pulse · Main",
            enabled: true,
            schedule: CronSchedule(expr: "0 */4 * * *", tz: "America/Los_Angeles", kind: nil),
            payload: CronPayload(kind: "agentTurn", agentId: "main", message: "Review the task board and nudge stalled work.")
        ),
        CronJobItem(
            jobId: "daily-ops",
            name: "Daily ops sweep",
            enabled: true,
            schedule: CronSchedule(expr: "0 9 * * *", tz: "America/Los_Angeles", kind: nil),
            payload: CronPayload(kind: "agentTurn", agentId: "ops", message: "Summarize overnight activity.")
        ),
    ]

    static let pulseRuns: [PulseRunRecord] = makePreviewPulseRuns()

    static let automationHeartbeats: [String: AutomationHeartbeat] = {
        let latestMain = pulseRuns.first { $0.jobId == "pulse-main" && $0.outcome == "ok" }
        let latestOps = pulseRuns.first { $0.jobId == "daily-ops" }
        return [
            "pulse-main": AutomationHeartbeat(
                running: true,
                queued: false,
                lastOutcome: "ok",
                lastFinishedAt: latestMain?.finishedAt,
                lastSummary: latestMain?.summary
            ),
            "daily-ops": AutomationHeartbeat(
                running: false,
                lastOutcome: "ok",
                lastFinishedAt: latestOps?.finishedAt,
                lastSummary: latestOps?.summary
            ),
        ]
    }()

    private static func makePreviewPulseRuns() -> [PulseRunRecord] {
        let calendar = Calendar.current
        let now = Date()
        var runs: [PulseRunRecord] = []
        for day in 0..<14 {
            guard let base = calendar.date(byAdding: .day, value: -day, to: now) else { continue }
            let morning = calendar.date(bySettingHour: 8, minute: 5, second: 0, of: base) ?? base
            let failed = day == 2 || day == 9
            runs.append(
                previewRun(
                    id: "run_preview_main_\(day)",
                    jobId: "pulse-main",
                    name: "Pulse · Main",
                    agentId: "main",
                    at: morning,
                    outcome: failed ? "error" : "ok",
                    summary: failed
                        ? "Board check stopped on a blocked task."
                        : "Task board is healthy. One item in review needs your approval.",
                    error: failed ? "Blocked task needs a decision." : nil
                )
            )
            if day % 2 == 0 {
                let opsAt = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: base) ?? base
                runs.append(
                    previewRun(
                        id: "run_preview_ops_\(day)",
                        jobId: "daily-ops",
                        name: "Daily ops sweep",
                        agentId: "ops",
                        at: opsAt,
                        outcome: "ok",
                        summary: "Overnight activity is summarized.",
                        error: nil
                    )
                )
            }
        }
        return runs.sorted { ($0.finishedAt ?? "") > ($1.finishedAt ?? "") }
    }

    private static func previewRun(
        id: String,
        jobId: String,
        name: String,
        agentId: String,
        at: Date,
        outcome: String,
        summary: String,
        error: String?
    ) -> PulseRunRecord {
        let started = at.addingTimeInterval(-240)
        let stamp = SATDateFormat.encodeISO(at)
        return PulseRunRecord(
            id: id,
            jobId: jobId,
            name: name,
            agentId: agentId,
            startedAt: SATDateFormat.encodeISO(started),
            finishedAt: stamp,
            outcome: outcome,
            summary: summary,
            error: error,
            createdAt: stamp
        )
    }
}
