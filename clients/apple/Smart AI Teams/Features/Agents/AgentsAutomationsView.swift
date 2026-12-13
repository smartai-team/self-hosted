import SwiftUI

struct AgentsAutomationsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let agents: [AgentSummary]
    let scope: SATAutomationWorkspaceScope
    var section: SATAutomationSection?
    let onOpenAgent: (String) -> Void
    var onRequestCreateAutomation: () -> Void = {}

    @State private var jobs: [CronJobItem]
    @State private var pulseRuns: [PulseRunRecord]
    @State private var heartbeats: [String: AutomationHeartbeat]
    @State private var loading: Bool
    @State private var error: String?
    @State private var runningJobID: String?
    @State private var toast: AutomationToast?
    @State private var heartbeatRequest = UUID()
    @State private var listRequest = UUID()
    @State private var deletion = SATCronDeletion()
    @State private var selectedForDeletion: CronJobItem?
    @State private var showDeleteConfirmation = false
    @State private var previewDeletedIDs = Set<String>()

    private struct AutomationToast: Equatable {
        let title: String
        let detail: String?
        let success: Bool
    }

    init(
        agents: [AgentSummary],
        scope: SATAutomationWorkspaceScope,
        section: SATAutomationSection? = nil,
        onOpenAgent: @escaping (String) -> Void,
        onRequestCreateAutomation: @escaping () -> Void = {}
    ) {
        self.agents = agents
        self.scope = scope
        self.section = section
        self.onOpenAgent = onOpenAgent
        self.onRequestCreateAutomation = onRequestCreateAutomation
        let cached = SATAutomationsMemory.snapshot(for: scope)
        _jobs = State(initialValue: cached?.jobs ?? [])
        _pulseRuns = State(initialValue: cached?.pulseRuns ?? [])
        _heartbeats = State(initialValue: cached?.heartbeats ?? [:])
        _loading = State(initialValue: cached == nil)
    }

    private var agentByID: [String: AgentSummary] {
        Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0) })
    }

    private var sortedJobs: [CronJobItem] {
        jobs.filter { section?.includes($0) ?? true }.sorted { lhs, rhs in
            if lhs.isPulse != rhs.isPulse { return lhs.isPulse && !rhs.isPulse }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private var historySamples: [SATAutomationHistorySample] {
        let pulses = sortedJobs.filter(\.isPulse)
        let live = pulses.compactMap { job -> String? in
            let beat = heartbeats[job.jobId] ?? AutomationHeartbeat()
            return (beat.running || beat.queued) ? job.jobId : nil
        }
        let runs = SATAutomationSection.pulses.runs(pulseRuns, jobs: pulses)
        return SATAutomationHistory.samples(runs: runs, liveJobIds: live)
            + SATAutomationSection.scheduledHistory(jobs: sortedJobs, heartbeats: heartbeats)
    }

    private var historyBuckets: [SATAutomationDayBucket] {
        SATAutomationHistory.buckets(samples: historySamples)
    }

    var body: some View {
        VStack(spacing: 0) {
            if loading {
                SATShimmerStack(rows: 4).padding(.top, 4)
            } else if let error {
                SATEmptyState(
                    icon: "bolt.circle.fill",
                    title: "Autopilot is taking a breath",
                    message: error,
                    actionTitle: "Retry",
                    action: { Task { await load() } }
                )
            } else if sortedJobs.isEmpty {
                SATEmptyState(
                    icon: "bolt.circle.fill",
                    title: section == .pulses ? "No pulses yet" : section == .scheduledJobs ? "No scheduled jobs yet" : "Light up autopilot",
                    message: section == .pulses ? "Give an agent a heartbeat to keep work moving." : "Schedule repeatable work for your agents.",
                    actionTitle: section?.createTitle ?? "Create a spark",
                    action: onRequestCreateAutomation
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if deletion.requiresRefresh {
                            Button("Refresh jobs before another action") { Task { await load() } }
                                .font(.satCaption).foregroundStyle(theme.palette.danger)
                        }
                        runHistoryPanel
                            .satStaggeredAppear(index: 0)
                        automationTable
                            .satStaggeredAppear(index: 1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .satFloatingTabBarContentInset(extra: 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let toast {
                automationToast(toast)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .satPopupAlert(isPresented: $showDeleteConfirmation, title: "Delete this job?",
            message: selectedForDeletion?.displayName, actions: [
                .init(title: "Cancel", role: .cancel, handler: { selectedForDeletion = nil }),
                .init(title: "Delete", role: .destructive, handler: {
                    guard let selected = selectedForDeletion else { return }
                    selectedForDeletion = nil
                    Task { await deleteJob(selected) }
                })
            ])
        .task { await load() }
        .task(id: section) { await heartbeatLoop() }
        .onChange(of: section) { _, _ in
            guard !session.usePreviewData, let api = session.makeTenantAPI() else { return }
            Task { await refreshHeartbeats(api: api) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .satAgentsAreaRefresh)) { note in
            guard note.userInfo?["area"] as? String == AgentsAreaMode.automations.rawValue else { return }
            Task { await load() }
        }
    }

    @ViewBuilder
    private func automationToast(_ toast: AutomationToast) -> some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 4) {
            Text(toast.title).font(.satCaption.weight(.semibold)).foregroundStyle(p.text)
            if let detail = toast.detail, !detail.isEmpty {
                Text(detail).font(.satSubheadline).foregroundStyle(p.textMuted).lineLimit(3)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke((toast.success ? p.success : p.danger).opacity(0.35), lineWidth: 1)
        )
    }

    private var runHistoryPanel: some View {
        let p = theme.palette
        let totals = SATAutomationHistory.totals(historyBuckets)
        return SATCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Run history")
                            .font(.satHeadline)
                            .foregroundStyle(p.text)
                        Text(section == .scheduledJobs ? "Latest run per job · Last 30 days" : "Last 30 days")
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 6) {
                        historyLegend(count: totals.succeeded, label: "Succeeded", color: p.success)
                        historyLegend(count: totals.failed, label: "Failed", color: p.danger)
                        if totals.running > 0 {
                            historyLegend(count: totals.running, label: "Running", color: Color(hex: "#0891b2"))
                        }
                    }
                }
                SATAutomationRunChart(buckets: historyBuckets)
            }
        }
    }

    private func historyLegend(count: Int, label: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text("\(count)")
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(theme.palette.text)
            Text(label)
                .font(.satSubheadline)
                .foregroundStyle(theme.palette.textMuted)
        }
        .accessibilityElement(children: .combine)
    }

    private var automationTable: some View {
        let p = theme.palette
        return SATCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(section?.title ?? "Automation")
                    Spacer()
                    Text("Status")
                }
                .font(.satSubheadline)
                .foregroundStyle(p.textMuted)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 4)

                ForEach(Array(sortedJobs.enumerated()), id: \.element.id) { index, job in
                    if index > 0 {
                        Rectangle()
                            .fill(p.border.opacity(0.55))
                            .frame(height: 1)
                            .padding(.leading, 16)
                    }
                    automationRow(job)
                }
            }
            .padding(.bottom, 6)
            .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
        }
    }

    @ViewBuilder
    private func automationRow(_ job: CronJobItem) -> some View {
        let p = theme.palette
        let agent = agentByID[job.agentId]
        let beat = heartbeats[job.jobId] ?? AutomationHeartbeat()
        let isLive = beat.running || beat.queued
        let status = rowStatus(job: job, beat: beat)
        Button {
            Task { await runJob(job) }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                if let agent {
                    SATAgentAvatar(agent: agent, size: .small, content: .emojiOrInitial)
                } else {
                    SATAgentAvatar(agentId: job.agentId, size: .small)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.displayName)
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Text(SATAutomationCatalog.humanScheduleLabel(job: job))
                        .font(.satSubheadline)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                    Text(lastRunLine(job, beat: beat))
                        .font(.satSubheadline)
                        .foregroundStyle(isLive ? Color(hex: "#0891b2") : p.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(status.title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(status.color)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isLive ? Color(hex: "#22d3ee").opacity(0.10) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(runningJobID != nil || beat.running || deletion.isWorking || deletion.requiresRefresh)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(job.displayName), \(SATAutomationCatalog.humanScheduleLabel(job: job)), \(lastRunLine(job, beat: beat)), \(status.title)")
        .accessibilityHint(beat.running ? "Currently running" : "Runs this automation")
        .contextMenu {
            if !beat.running, runningJobID == nil {
                Button {
                    Task { await runJob(job) }
                } label: {
                    Label("Run now", systemImage: "play.fill")
                }
            }
            Button {
                onOpenAgent(job.agentId)
            } label: {
                Label("Open agent", systemImage: "person.crop.circle")
            }
            Button(role: .destructive) {
                selectedForDeletion = job; showDeleteConfirmation = true
            } label: { Label("Delete", systemImage: "trash") }
                .disabled(deletion.isWorking || deletion.requiresRefresh)
        }
    }

    private func rowStatus(job: CronJobItem, beat: AutomationHeartbeat) -> (title: String, color: Color) {
        if beat.running || beat.queued {
            return ("Running", Color(hex: "#0891b2"))
        }
        if job.enabled == false {
            return ("Paused", theme.palette.textMuted)
        }
        return ("On", theme.palette.success)
    }

    private func lastRunLine(_ job: CronJobItem, beat: AutomationHeartbeat) -> String {
        if beat.running { return "Running now" }
        if beat.queued { return "Queued" }
        if let raw = beat.lastFinishedAt, let date = SATDateFormat.parseISO(raw) {
            return "Last run \(SATDateFormat.mediumDateTime(date))"
        }
        if let date = latestRunDate(jobId: job.jobId) {
            return "Last run \(SATDateFormat.mediumDateTime(date))"
        }
        return "No runs yet"
    }

    private func latestRunDate(jobId: String) -> Date? {
        pulseRuns.compactMap { run -> Date? in
            guard run.jobId == jobId else { return nil }
            return SATDateFormat.parseISO(run.finishedAt ?? run.createdAt ?? run.startedAt)
        }.max()
    }

    @MainActor
    private func load() async {
        guard scope == SATAutomationWorkspaceScope(session: session) else { return }
        let fetchRequest = UUID(); listRequest = fetchRequest
        let refreshToken = deletion.beginRefresh()
        alignCacheToWorkspace()
        let showSpinner = jobs.isEmpty && pulseRuns.isEmpty
        if showSpinner { loading = true }
        error = nil
        defer {
            if listRequest == fetchRequest {
                loading = false
                storeCache()
            }
        }
        if session.usePreviewData {
            guard deletion.didRefresh(refreshToken) else { return }
            jobs = PreviewData.cronJobs.filter { !previewDeletedIDs.contains($0.jobId) }
            pulseRuns = PreviewData.pulseRuns
            heartbeats = PreviewData.automationHeartbeats
            return
        }
        guard let api = session.makeTenantAPI() else {
            if jobs.isEmpty { error = "Workspace not connected" }
            return
        }
        do {
            async let jobsResponse = api.fetchCronJobs()
            async let runsResponse = api.fetchPulseRuns(limit: 200)
            let response = try await jobsResponse
            guard response.ok else { throw APIError.decode }
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session), listRequest == fetchRequest else { return }
            guard deletion.didRefresh(refreshToken) else { return }
            jobs = response.jobs
            loading = false
            storeCache()
            let loadedRuns = try? await runsResponse
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session), listRequest == fetchRequest else { return }
            pulseRuns = loadedRuns ?? pulseRuns
            await refreshHeartbeats(api: api)
        } catch let err {
            guard scope == SATAutomationWorkspaceScope(session: session), listRequest == fetchRequest else { return }
            if jobs.isEmpty {
                error = UserFacingError.message(for: err)
            }
        }
    }

    @MainActor
    private func deleteJob(_ job: CronJobItem) async {
        guard scope == SATAutomationWorkspaceScope(session: session), !deletion.isWorking, !deletion.requiresRefresh else { return }
        listRequest = UUID() // Invalidate reads begun before this mutation.
        if session.usePreviewData {
            previewDeletedIDs.insert(job.jobId); jobs.removeAll { $0.jobId == job.jobId }; storeCache(); return
        }
        guard let api = session.makeTenantAPI() else { return }
        do {
            guard try await deletion.delete(jobID: job.jobId, api: api, current: { scope == SATAutomationWorkspaceScope(session: session) }) else { return }
            guard scope == SATAutomationWorkspaceScope(session: session) else { return }
            jobs.removeAll { $0.jobId == job.jobId }; storeCache()
            showToast(title: "Job deleted", detail: nil, success: true)
        } catch {
            guard scope == SATAutomationWorkspaceScope(session: session) else { return }
            showToast(title: "Deletion not confirmed", detail: UserFacingError.message(for: error), success: false)
        }
        // Acknowledged, partial and unknown outcomes all need an authoritative refresh.
        guard scope == SATAutomationWorkspaceScope(session: session) else { return }
        await load()
    }

    private func alignCacheToWorkspace() {
        guard let snap = SATAutomationsMemory.snapshot(for: scope) else { return }
        if jobs.isEmpty {
            jobs = snap.jobs
            pulseRuns = snap.pulseRuns
            heartbeats = snap.heartbeats
        }
    }

    private func storeCache() {
        guard error == nil, scope == SATAutomationWorkspaceScope(session: session), !Task.isCancelled else { return }
        SATAutomationsMemory.store(
            SATAutomationsMemory.Snapshot(jobs: jobs, pulseRuns: pulseRuns, heartbeats: heartbeats),
            for: scope
        )
    }

    @MainActor
    private func heartbeatLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
            guard !loading, error == nil, !jobs.isEmpty else { continue }
            if session.usePreviewData { continue }
            guard let api = session.makeTenantAPI() else { continue }
            await refreshHeartbeats(api: api)
        }
    }

    @MainActor
    private func refreshHeartbeats(api: TenantAPI) async {
        guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
        let request = UUID()
        heartbeatRequest = request
        let visible = sortedJobs
        var next = heartbeats
        for job in visible {
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
            do {
                let status = try await (job.isPulse ? api.fetchPulseStatus(jobId: job.jobId) : api.fetchCronStatus(jobId: job.jobId))
                guard status.ok else { continue }
                var beat = next[job.jobId] ?? AutomationHeartbeat()
                beat.running = status.running == true
                beat.queued = status.queued == true
                beat.lastOutcome = status.lastOutcome
                beat.lastFinishedAt = status.lastFinishedAt ?? status.lastRunAt
                if job.isPulse, beat.lastSummary == nil, beat.lastOutcome == "ok" {
                    beat.lastSummary = try? await latestSummary(api: api, jobId: job.jobId)
                }
                next[job.jobId] = beat
            } catch {
                continue
            }
        }
        guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
        guard heartbeatRequest == request else { return }
        heartbeats = next
    }

    private func latestSummary(api: TenantAPI, jobId: String) async throws -> String? {
        let runs = try await api.fetchPulseRuns(limit: 5, agentId: nil)
        return runs.first(where: { $0.jobId == jobId })?.summary
    }

    @MainActor
    private func runJob(_ job: CronJobItem) async {
        guard runningJobID == nil, !deletion.isWorking, !deletion.requiresRefresh,
              !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
        runningJobID = job.jobId
        showToast(title: "Starting \(job.displayName)…", detail: nil, success: true)
        defer { runningJobID = nil }

        if session.usePreviewData {
            heartbeats[job.jobId] = AutomationHeartbeat(
                running: true,
                lastOutcome: nil,
                lastSummary: "Demo automation running…"
            )
            try? await Task.sleep(for: .seconds(2))
            let finished = SATDateFormat.encodeISO(Date())
            heartbeats[job.jobId] = AutomationHeartbeat(
                running: false,
                lastOutcome: "ok",
                lastFinishedAt: finished,
                lastSummary: "Reviewed task board and nudged one stalled item."
            )
            pulseRuns.insert(
                PulseRunRecord(
                    id: "run_preview_\(job.jobId)_\(finished)",
                    jobId: job.jobId,
                    name: job.displayName,
                    agentId: job.agentId,
                    startedAt: finished,
                    finishedAt: finished,
                    outcome: "ok",
                    summary: heartbeats[job.jobId]?.lastSummary,
                    error: nil,
                    createdAt: finished
                ),
                at: 0
            )
            showToast(title: "Automation finished", detail: heartbeats[job.jobId]?.lastSummary, success: true)
            SATHaptics.success()
            return
        }

        guard let api = session.makeTenantAPI() else { return }
        do {
            if job.isPulse { try await api.runPulse(jobId: job.jobId) }
            else { try await api.runCronJob(jobId: job.jobId) }
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
            heartbeats[job.jobId] = AutomationHeartbeat(running: true, queued: false)
            SATHaptics.success()
            if job.isPulse {
                await waitForPulseCompletion(api: api, jobId: job.jobId, name: job.displayName)
            } else {
                showToast(title: "Run started", detail: job.displayName, success: true)
            }
            await refreshHeartbeats(api: api)
            if let runs = try? await api.fetchPulseRuns(limit: 200),
               !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) {
                pulseRuns = runs
            }
            storeCache()
        } catch let err {
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
            showToast(title: "Run failed", detail: UserFacingError.message(for: err), success: false)
            session.showBanner(UserFacingError.message(for: err), isError: true)
        }
    }

    @MainActor
    private func waitForPulseCompletion(api: TenantAPI, jobId: String, name: String) async {
        for _ in 0..<36 {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
            guard let status = try? await api.fetchPulseStatus(jobId: jobId), status.ok else { continue }
            guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
            let running = status.running == true || status.queued == true
            heartbeats[jobId] = AutomationHeartbeat(
                running: status.running == true,
                queued: status.queued == true,
                lastOutcome: status.lastOutcome,
                lastFinishedAt: status.lastFinishedAt
            )
            if !running {
                let summary = try? await latestSummary(api: api, jobId: jobId)
                guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
                heartbeats[jobId]?.lastSummary = summary
                showToast(
                    title: status.lastOutcome == "ok" ? "\(name) finished" : "\(name) ended",
                    detail: summary,
                    success: status.lastOutcome == "ok"
                )
                SATHaptics.success()
                return
            }
        }
        guard !Task.isCancelled, scope == SATAutomationWorkspaceScope(session: session) else { return }
        showToast(title: "Completion not confirmed", detail: "Check Reports for \(name)’s latest status.", success: false)
    }

    @MainActor
    private func showToast(title: String, detail: String?, success: Bool) {
        withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
            toast = AutomationToast(title: title, detail: detail, success: success)
        }
        Task {
            try? await Task.sleep(for: .seconds(success ? 3.5 : 4))
            withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) { toast = nil }
        }
    }
}

/// Last automations payload, so leaving the tab does not bring the shimmer back.
enum SATAutomationsMemory {
    struct Snapshot {
        var jobs: [CronJobItem]
        var pulseRuns: [PulseRunRecord]
        var heartbeats: [String: AutomationHeartbeat]
    }

    private struct Entry {
        var snapshot: Snapshot
        var storedAt: Date
    }

    private static var snapshots: [SATAutomationWorkspaceScope: Entry] = [:]

    static func snapshot(for key: SATAutomationWorkspaceScope) -> Snapshot? {
        snapshots[key]?.snapshot
    }

    static func store(_ snapshot: Snapshot, for key: SATAutomationWorkspaceScope) {
        snapshots[key] = Entry(snapshot: snapshot, storedAt: Date())
        while snapshots.count > 4, let oldest = snapshots.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
            snapshots.removeValue(forKey: oldest)
        }
    }
}
