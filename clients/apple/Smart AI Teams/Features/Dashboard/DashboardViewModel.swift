import Foundation
import SwiftUI

@Observable
@MainActor
final class DashboardViewModel {
    var tasks: [TaskItem] = []
    var agents: [AgentSummary] = []
    var dailyReport: SATDailyReport?
    var tokenDays: [AnalyticsSeriesDay]?
    var chatScores: [String: Double] = [:]
    private var usageRequest = UUID()
    var analytics: AnalyticsSummaryResponse?
    var commandCenter: CommandCenterSummary?
    var workstream: OnboardingWorkstreamState?
    var layoutItems: [HomeLayoutItem] = DashboardDefaultLayout.items
    var dashboards: [HomeDashboardSummary] = []
    var activeDashboard: HomeDashboardSummary?
    var newNotificationCount = 0
    var dateRange: DashboardDateRange = .d7
    var loadingTasks = true
    var loadingAgents = true
    var loadingAnalytics = true
    var loadingCommandCenter = true
    var loadingWorkstream = true
    var loadingLayout = true
    var loadingNotifMeta = true
    var error: String?
    var pingNote: String?
    var pingingAgentIds: Set<String> = []
    var justCompletedTaskIds: Set<String> = []

    private var streamTask: Task<Void, Never>?
    private var previousDoneTaskIds: Set<String>?
    private var tasksSnapshotReady = false
    private var justCompletedTimers: [String: Task<Void, Never>] = [:]
    private var boundWorkspaceId: String?
    private var selectedDashboardId: String?
    private weak var sessionRef: AppSession?

    private static let justCompletedAnimationSeconds: TimeInterval = 4.2

    var openCount: Int { DashboardLogic.openTaskCount(tasks) }
    var completedCount: Int { DashboardLogic.completedTaskCount(tasks) }
    var approvalCount: Int { DashboardLogic.approvalTaskCount(tasks) }
    var activeCount: Int { DashboardLogic.activeAgentCount(agents) }

    var topAgents: [AgentSummary] {
        DashboardLogic.topAgents(agents: agents, analytics: analytics)
    }

    var dashboardArtifacts: [DashboardBriefArtifact] {
        DashboardLogic.selectDashboardArtifacts(commandCenter: commandCenter, workstream: workstream)
    }

    func activate(session: AppSession) async {
        sessionRef = session
        let workspaceId = session.activeWorkspace?.id
        let workspaceChanged = boundWorkspaceId != workspaceId
        boundWorkspaceId = workspaceId

        if workspaceChanged {
            usageRequest = UUID()
            tokenDays = nil
            dailyReport = nil
            chatScores = [:]
        }
        if let api = session.makeTenantAPI(), !session.usePreviewData {
            let now = Date()
            var scores: [String: Double] = [:]
            for row in api.cachedChatSessions() ?? [] where row.channelId == nil {
                guard let id = row.agentId, let raw = row.lastMessageAt, let date = SATDateFormat.parseISO(raw) else { continue }
                scores[id, default: 0] += pow(0.5, max(0, now.timeIntervalSince(date)) / 1209600)
            }
            chatScores = scores
        }
        if session.usePreviewData {
            stopStream()
            loadPreview()
            return
        }

        if workspaceChanged {
            selectedDashboardId = nil
            resetTaskCompletionTracking()
        }

        if workspaceChanged || tasks.isEmpty {
            await load(session: session, restartStream: true)
        } else {
            await loadLayout(session: session, dashboardId: selectedDashboardId)
            reconcileStream(session: session)
        }
    }

    func selectDashboard(_ dashboardId: String, session: AppSession) async {
        selectedDashboardId = dashboardId
        await loadLayout(session: session, dashboardId: dashboardId)
    }

    func reloadAnalytics(session: AppSession) async {
        sessionRef = session
        guard !session.usePreviewData, let api = session.makeTenantAPI() else { return }
        await fetchAnalytics(api: api)
    }

    func load(session: AppSession, restartStream: Bool = true) async {
        sessionRef = session
        if session.usePreviewData {
            stopStream()
            loadPreview()
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace session unavailable."
            clearLoading()
            return
        }

        if restartStream { stopStream() }

        error = nil
        loadingTasks = true
        loadingAgents = true
        loadingAnalytics = true
        loadingCommandCenter = true
        loadingWorkstream = true
        loadingLayout = true
        loadingNotifMeta = true

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.fetchTasks(api: api) }
            group.addTask { await self.fetchAgents(api: api) }
            group.addTask { await self.fetchAnalytics(api: api) }
            group.addTask { await self.fetchCommandCenter(api: api) }
            group.addTask { await self.fetchWorkstream(api: api) }
            group.addTask { await self.fetchNotificationsMeta(api: api) }
            group.addTask { await self.loadLayout(session: session, dashboardId: self.selectedDashboardId) }
        }

        reconcileStream(session: session)
    }

    func loadLayout(session: AppSession, dashboardId: String?) async {
        if session.usePreviewData {
            layoutItems = DashboardDefaultLayout.items
            dashboards = [HomeDashboardSummary(id: "demo", name: "Overview", ownerEmail: nil, memberEmails: nil, canManage: true)]
            activeDashboard = dashboards.first
            loadingLayout = false
            return
        }
        guard let api = session.makeTenantAPI() else {
            applyFallbackLayout()
            return
        }

        loadingLayout = true
        defer { loadingLayout = false }

        do {
            let dashboardsResp = try await api.fetchHomeDashboards(dashboardId: dashboardId)
            let list = dashboardsResp.dashboards ?? []
            dashboards = list
            let resolvedId = dashboardId
                ?? selectedDashboardId
                ?? dashboardsResp.defaultDashboardId
                ?? list.first?.id
            selectedDashboardId = resolvedId

            let layoutResp = try await api.fetchHomeLayout(dashboardId: resolvedId)
            activeDashboard = layoutResp.dashboard ?? list.first(where: { $0.id == resolvedId }) ?? list.first
            let raw = layoutResp.layout ?? []
            layoutItems = DashboardLayoutLogic.resolveLayout(raw, layoutVersion: layoutResp.layoutVersion)
        } catch {
            applyFallbackLayout()
        }
    }

    func silentRefresh(session: AppSession) async {
        sessionRef = session
        if session.usePreviewData { return }
        guard let api = session.makeTenantAPI() else { return }

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.fetchTasks(api: api, showLoading: false) }
            group.addTask { await self.fetchAgents(api: api, showLoading: false) }
            group.addTask { await self.fetchCommandCenter(api: api, showLoading: false) }
            group.addTask { await self.fetchWorkstream(api: api, showLoading: false) }
            group.addTask { await self.fetchNotificationsMeta(api: api, showLoading: false) }
        }
        reconcileStream(session: session)
    }

    func refresh(session: AppSession) async {
        await load(session: session, restartStream: false)
    }

    func stopStream() {
        streamTask?.cancel()
        streamTask = nil
    }

    func teardown() {
        stopStream()
        for timer in justCompletedTimers.values { timer.cancel() }
        justCompletedTimers.removeAll()
        sessionRef = nil
    }

    func isTaskPulsing(_ task: TaskItem) -> Bool {
        let assignees = Set(task.assigneeIds ?? [])
        return !assignees.isDisjoint(with: pingingAgentIds)
    }

    func pingAgent(_ agentId: String, session: AppSession) async {
        guard !pingingAgentIds.contains(agentId) else { return }
        if session.usePreviewData {
            pingNote = "Pulse sent to \(agentId)"
            try? await Task.sleep(for: .seconds(1.6))
            pingNote = nil
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        pingingAgentIds.insert(agentId)
        defer { pingingAgentIds.remove(agentId) }
        do {
            try await api.pingAgent(id: agentId)
            pingNote = "Pulse sent to \(agentId)"
            SATHaptics.success()
            try? await Task.sleep(for: .seconds(1.8))
            pingNote = nil
            await silentRefresh(session: session)
        } catch {
            pingNote = UserFacingError.message(for: error)
            try? await Task.sleep(for: .seconds(2.2))
            pingNote = nil
        }
    }

    // MARK: - Private

    private func applyFallbackLayout() {
        layoutItems = DashboardDefaultLayout.items
        if activeDashboard == nil {
            activeDashboard = HomeDashboardSummary(
                id: "home", name: "Overview", ownerEmail: nil, memberEmails: nil, canManage: true
            )
        }
        if dashboards.isEmpty, let activeDashboard {
            dashboards = [activeDashboard]
        }
    }

    private func loadPreview() {
        tasks = PreviewData.tasks + PreviewData.completedTasks
        agents = PreviewData.agents
        analytics = PreviewData.analytics
        commandCenter = PreviewData.commandCenter
        workstream = PreviewData.onboardingWorkstream
        layoutItems = DashboardDefaultLayout.items
        dashboards = [HomeDashboardSummary(id: "demo", name: "Overview", ownerEmail: nil, memberEmails: nil, canManage: true)]
        activeDashboard = dashboards.first
        loadingLayout = false
        loadingNotifMeta = false
        clearLoading()
        error = nil
        resetTaskCompletionTracking()
        trackJustCompletedTasks()
    }

    private func clearLoading() {
        loadingTasks = false
        loadingAgents = false
        loadingAnalytics = false
        loadingCommandCenter = false
        loadingWorkstream = false
        loadingLayout = false
        loadingNotifMeta = false
    }

    private func fetchTasks(api: TenantAPI, showLoading: Bool = true) async {
        if showLoading { loadingTasks = true }
        defer { if showLoading { loadingTasks = false } }
        do {
            tasks = try await api.fetchTasks()
            trackJustCompletedTasks()
        } catch {
            if showLoading {
                self.error = self.error ?? UserFacingError.message(for: error)
            }
        }
    }

    private func fetchAgents(api: TenantAPI, showLoading: Bool = true) async {
        if showLoading { loadingAgents = true }
        defer { if showLoading { loadingAgents = false } }
        do {
            agents = try await api.fetchAgents()
        } catch {
            if showLoading {
                self.error = self.error ?? UserFacingError.message(for: error)
            }
        }
    }

    private func fetchAnalytics(api: TenantAPI, showLoading: Bool = true) async {
        if showLoading { loadingAnalytics = true }
        defer { if showLoading { loadingAnalytics = false } }
        let request = UUID()
        usageRequest = request
        let range = dateRange.rawValue
        tokenDays = nil
        dailyReport = nil
        let report = try? await api.dashboardUsage(days: String(range.dropLast()))
        guard usageRequest == request, range == dateRange.rawValue, !Task.isCancelled else { return }
        dailyReport = report
        tokenDays = report?.series
        let access = report == nil ? try? await api.fetchPlatformMe(usageDetail: false) : nil
        let summary = try? await api.fetchAnalyticsSummary(range: range)
        guard usageRequest == request, range == dateRange.rawValue, !Task.isCancelled else { return }
        analytics = summary
        if report == nil, access?.ok == true, access?.featureAccess?.insights == true {
            tokenDays = summary?.series
        }
    }

    private func fetchNotificationsMeta(api: TenantAPI, showLoading: Bool = true) async {
        if showLoading { loadingNotifMeta = true }
        defer { if showLoading { loadingNotifMeta = false } }
        do {
            let meta = try await api.fetchNotificationsMeta()
            newNotificationCount = meta.newSince ?? meta.unread ?? 0
        } catch {
            // Optional.
        }
    }

    private func fetchCommandCenter(api: TenantAPI, showLoading: Bool = true) async {
        if showLoading { loadingCommandCenter = true }
        defer { if showLoading { loadingCommandCenter = false } }
        do {
            commandCenter = try await api.fetchCommandCenterSummary()
        } catch {
            // Optional for launch brief.
        }
    }

    private func fetchWorkstream(api: TenantAPI, showLoading: Bool = true) async {
        if showLoading { loadingWorkstream = true }
        defer { if showLoading { loadingWorkstream = false } }
        do {
            workstream = try await api.fetchOnboardingWorkstream()
        } catch {
            // Workstream may not exist on older tenants.
        }
    }

    private func reconcileStream(session: AppSession) {
        guard !session.usePreviewData, !session.isShowingCachedWorkspace else {
            stopStream()
            return
        }
        if shouldKeepStreamAlive() {
            if streamTask == nil {
                startWorkstreamStream(session: session)
            }
        } else {
            stopStream()
        }
    }

    private func shouldKeepStreamAlive() -> Bool {
        guard let workstream else { return true }
        if workstream.isRunning { return true }
        return DashboardLogic.workstreamNeedsFinish(workstream)
    }

    private func startWorkstreamStream(session: AppSession) {
        guard streamTask == nil,
              !session.usePreviewData,
              !session.isShowingCachedWorkspace,
              let baseURL = session.tenantBaseURL,
              let token = session.tenantToken
        else { return }

        sessionRef = session
        let identity = session.voiceSessionIdentity
        let refresh: @MainActor () async throws -> String? = { [weak session] in
            guard let session, !session.isShowingCachedWorkspace, session.voiceSessionIdentity == identity else { return nil }
            return await session.refreshTenantAccessToken(silent: true)
        }

        streamTask = Task { [weak self] in
            await OnboardingWorkstreamStream.listen(
                baseURL: baseURL,
                bearerToken: token,
                refreshBearer: refresh
            ) { [weak self] state in
                guard let self, let session = self.sessionRef, !session.isShowingCachedWorkspace,
                      session.voiceSessionIdentity == identity else { return }
                self.workstream = state
                self.loadingWorkstream = false
                if let session = self.sessionRef {
                    Task { await self.silentRefresh(session: session) }
                }
            }
        }
    }

    private func resetTaskCompletionTracking() {
        previousDoneTaskIds = nil
        tasksSnapshotReady = false
        justCompletedTaskIds = []
        for timer in justCompletedTimers.values { timer.cancel() }
        justCompletedTimers.removeAll()
    }

    private func trackJustCompletedTasks() {
        let doneIds = Set(
            tasks
                .filter { String($0.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == "done" }
                .map(\.id)
        )

        if !tasksSnapshotReady {
            previousDoneTaskIds = doneIds
            tasksSnapshotReady = true
            return
        }

        let previous = previousDoneTaskIds ?? []
        previousDoneTaskIds = doneIds
        let newlyDone = doneIds.subtracting(previous)
        guard !newlyDone.isEmpty else { return }

        for id in newlyDone {
            justCompletedTaskIds.insert(id)
            justCompletedTimers[id]?.cancel()
            justCompletedTimers[id] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.justCompletedAnimationSeconds))
                guard !Task.isCancelled else { return }
                self?.justCompletedTaskIds.remove(id)
                self?.justCompletedTimers.removeValue(forKey: id)
            }
        }
        SATHaptics.success()
    }
}
