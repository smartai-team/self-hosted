import SwiftUI
import UIKit
import WebKit

private let systemDefaultToken = SATChatModels.systemDefaultToken
private let voiceDefaultToken = "__voice_default__"

private enum AgentDetailTab: String, CaseIterable, Identifiable {
    case chat, overview, automations, workspace

    var id: String { rawValue }

    var label: String {
        switch self {
        case .chat: "Chat"
        case .overview: "Overview"
        case .automations: "Automations"
        case .workspace: "Agent Workspace"
        }
    }
}

struct AgentDetailView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State var agent: AgentSummary
    var onChange: (AgentSummary?) -> Void

    @State private var detail: AgentDetailResponse?
    @State private var tab: AgentDetailTab = .chat
    @State private var showAdvancedSettings = false
    @State private var showProfileEditor = false
    @State private var showCreatePulse = false
    @State private var directChat: ChatSession?
    @State private var chatError: String?
    @State private var agentJobs: [CronJobItem] = []
    @State private var agentPulseRuns: [PulseRunRecord] = []
    @State private var loadingAutomations = false
    @State private var automationsError: String?
    @State private var loadingDetail = true
    @State private var working = false
    @State private var error: String?
    @State private var note: String?

    @State private var modelCatalog: [String] = []
    @State private var modelDraft = systemDefaultToken
    @State private var fallbackDraft = systemDefaultToken

    @State private var voiceEnabled = false
    @State private var voiceOptions: [VoiceOption] = []
    @State private var voiceDraft = voiceDefaultToken
    @State private var overviewTasks: [TaskItem] = []
    @State private var overviewProjects: [ProjectItem] = []
    @State private var overviewSkills: [String] = []
    @State private var overviewAgents: [AgentSummary] = []
    @State private var overviewTeams: [TeamItem] = []
    @State private var overviewOrgTree: SATOrgChart.Tree?
    @State private var overviewPulseRuns: [PulseRunRecord] = []
    @State private var overviewSessions: [ChatSession] = []
    @State private var loadingOverview = false
    @State private var overviewError: String?

    @State private var soulDraft = ""
    @State private var soulBaseline = ""
    @State private var showSoulEditor = false
    @State private var savingSoul = false
    @State private var soulSaveError: String?
    @State private var soulSaveSuccess: String?
    @State private var identityDraft = ""
    @State private var identityBaseline = ""
    @State private var showIdentityEditor = false
    @State private var savingIdentity = false
    @State private var identitySaveError: String?
    @State private var identitySaveSuccess: String?
    @State private var fileSearchQuery = ""
    @State private var filePathStack: [String] = [""]
    @State private var fileEntries: [FSEntry] = []
    @State private var fileError: String?
    @State private var loadingFiles = false
    @State private var fileSearchResults: [WorkspaceSearchEntry] = []
    @State private var searchingFiles = false
    @State private var selectedFile: FSEntry?
    @State private var selectedFileContent = ""
    @State private var selectedFileCanWrite = false
    @State private var selectedFileLoading = false
    @State private var showDeleteConfirm = false
    @State private var confirmDeleteId = ""

    private var currentFilePath: String { filePathStack.last ?? "" }

    private var displayedOverviewSkills: [String] {
        overviewSkills.filter { !Self.sharedSkillCommandsForOverview.contains(normalizedSkillCommand($0)) }
    }

    private static let sharedSkillCommandsForOverview: Set<String> = [
        "create-skill",
        "goal",
        "remember",
    ]

    private var soulEditorConfig: SATDocumentEditorConfiguration {
        SATDocumentEditorConfiguration(
            title: "SOUL.md",
            pathLabel: "@\(agent.id)/SOUL.md",
            intro: "Edit this agent's deeper operating principles, long-lived preferences, and self-description.",
            placeholder: "# \(agent.displayName)\n\nDescribe how this agent should think, decide, communicate, and improve over time.",
            monospace: true,
            supportsMarkdownPreview: true
        )
    }

    private var identityEditorConfig: SATDocumentEditorConfiguration {
        SATDocumentEditorConfiguration(
            title: "IDENTITY.md",
            pathLabel: "@\(agent.id)/IDENTITY.md",
            intro: "Describe who this agent is, how it should show up, and the durable identity notes it should keep in mind.",
            placeholder: "# \(agent.displayName)\n\nDescribe this agent's purpose, tone, strengths, and operating principles.",
            monospace: true,
            supportsMarkdownPreview: true
        )
    }

    private var tabOptions: [SATSegmentOption<AgentDetailTab>] {
        AgentDetailTab.allCases.map { SATSegmentOption($0, title: $0.label) }
    }

    var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            identityHeader(palette: p)
            if let note {
                Text(note)
                    .font(.satFootnote)
                    .foregroundStyle(p.success)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
            if let error {
                Text(error)
                    .font(.satFootnote)
                    .foregroundStyle(p.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
            SATPillTabStrip(options: tabOptions, selection: $tab)
                .padding(.top, 10)
                .padding(.bottom, 6)

            Group {
                switch tab {
                case .chat:
                    chatTab(palette: p)
                case .overview:
                    ScrollView {
                        overviewTab(palette: p)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .padding(.bottom, 32)
                    }
                case .automations:
                    ScrollView {
                        automationsTab(palette: p)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .padding(.bottom, 32)
                    }
                case .workspace:
                    ScrollView {
                        filesTab(palette: p)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .padding(.bottom, 32)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SATBackground())
        .navigationBarBackButtonHidden(true)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    SATHaptics.light()
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                        Text("Agents")
                            .font(.satSubheadline.weight(.semibold))
                    }
                }
                .accessibilityLabel("Back to agents")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showProfileEditor = true } label: {
                        Label("Edit agent", systemImage: "person.crop.circle.badge.pencil")
                    }
                    Button {
                        Task { await ping() }
                    } label: {
                        Label("Ping", systemImage: "bolt.fill")
                    }
                    Button {
                        SATHaptics.light()
                        showAdvancedSettings = true
                    } label: {
                        Label("Advanced Settings", systemImage: "slider.horizontal.3")
                    }
                    if agent.id != "main" {
                        Divider()
                        Button {
                            Task { await setEnabled(agent.disabled == true) }
                        } label: {
                            Label(agent.disabled == true ? "Enable" : "Disable", systemImage: agent.disabled == true ? "checkmark.circle" : "pause.circle")
                        }
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("Delete agent", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.satHeadline.weight(.semibold))
                        .foregroundStyle(theme.palette.text)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Agent actions")
            }
        }
        .toolbar(.visible, for: .navigationBar)
        .satInteractiveSwipeBack()
        .task { await loadAll() }
        .onAppear { openPendingWorkspaceFile() }
        .task(id: tab) {
            if tab == .chat { await ensureDirectChat() }
            if tab == .automations { await loadAgentAutomations() }
        }
        .sheet(isPresented: $showAdvancedSettings) {
            NavigationStack {
                ScrollView {
                    configTab(palette: theme.palette)
                        .padding(20)
                }
                .background(SATBackground())
                .navigationTitle("Advanced Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showAdvancedSettings = false }
                    }
                }
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(isPresented: $showCreatePulse) {
            NewAutomationSheet(agents: [agent], initialSection: .pulses, initialAgentID: agent.id) { job in
                agentJobs.append(job)
                if !session.usePreviewData { Task { await loadAgentAutomations() } }
                NotificationCenter.default.post(name: .satAgentsAreaRefresh, object: nil,
                    userInfo: ["area": AgentsAreaMode.automations.rawValue])
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(isPresented: $showProfileEditor) {
            SATAgentProfileEditor(agent: agent) { saved in
                agent = saved
                onChange(saved)
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .satPopupInput(
            isPresented: $showDeleteConfirm,
            title: "Delete agent?",
            message: "Type \(agent.id) to confirm. This removes workspace files for \(agent.displayName) and cannot be undone.",
            placeholder: agent.id,
            text: $confirmDeleteId,
            confirmTitle: "Delete",
            isConfirmEnabled: { $0 == agent.id },
            onConfirm: { Task { await deleteAgent() } }
        )
        .sheet(isPresented: $showSoulEditor) {
            SATDocumentEditorSheet(
                config: soulEditorConfig,
                text: $soulDraft,
                baseline: soulBaseline,
                isSaving: savingSoul,
                saveError: soulSaveError,
                saveSuccess: soulSaveSuccess,
                onSave: { Task { await saveSoul() } }
            )
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(isPresented: $showIdentityEditor) {
            SATDocumentEditorSheet(
                config: identityEditorConfig,
                text: $identityDraft,
                baseline: identityBaseline,
                isSaving: savingIdentity,
                saveError: identitySaveError,
                saveSuccess: identitySaveSuccess,
                onSave: { Task { await saveIdentity() } }
            )
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(item: $selectedFile) { entry in
            AgentFileEditorSheet(
                agentId: agent.id,
                entry: entry,
                content: selectedFileContent,
                canWrite: selectedFileCanWrite,
                loading: selectedFileLoading,
                onSaved: { Task { await loadAgentDirectory() } }
            )
            .satModalEnvironments(session: session, theme: theme)
        }
        .onChange(of: showDeleteConfirm) { _, open in
            if !open { confirmDeleteId = "" }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func identityHeader(palette p: SATThemePalette) -> some View {
        HStack(spacing: 12) {
            SATAgentAvatar(agent: agent, size: .large, content: .emojiOrInitial)
            VStack(alignment: .leading, spacing: 2) {
                Text("@\(agent.id)")
                    .font(.satTitle3)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                if agent.disabled == true {
                    Text("On vacation")
                        .font(.satSubheadline)
                        .foregroundStyle(p.danger)
                } else if agent.displayName.caseInsensitiveCompare(agent.id) != .orderedSame {
                    Text(agent.displayName)
                        .font(.satSubheadline)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(agent.disabled == true ? "@\(agent.id), on vacation" : "@\(agent.id)")
    }

    @ViewBuilder
    private func chatTab(palette p: SATThemePalette) -> some View {
        if let directChat {
            ChatThreadView(target: .session(directChat), embedsInParent: true)
        } else if let chatError {
            SATEmptyState(
                icon: "bubble.left.and.bubble.right",
                title: "Chat unavailable",
                message: chatError,
                actionTitle: "Retry",
                action: { Task { await ensureDirectChat(force: true) } }
            )
        } else {
            ProgressView()
                .tint(p.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var agentHistoryBuckets: [SATAutomationDayBucket] {
        SATAutomationHistory.buckets(
            samples: SATAutomationHistory.samples(runs: agentPulseRuns, liveJobIds: [])
        )
    }

    @ViewBuilder
    private func automationsTab(palette p: SATThemePalette) -> some View {
        let hasContent = !agentJobs.isEmpty || !agentPulseRuns.isEmpty
        VStack(alignment: .leading, spacing: 16) {
            Button { showCreatePulse = true } label: { Label("New pulse", systemImage: "plus.circle.fill") }
                .font(.satHeadline).disabled(agent.disabled == true)
            if loadingAutomations && !hasContent {
                SATShimmerStack(rows: 3)
            } else if let automationsError, !hasContent {
                SATEmptyState(
                    icon: "bolt.circle",
                    title: "Automations unavailable",
                    message: automationsError,
                    actionTitle: "Retry",
                    action: { Task { await loadAgentAutomations() } }
                )
            } else if !hasContent {
                SATEmptyState(
                    icon: "bolt.circle",
                    title: "No automations yet",
                    message: "Pulses and schedules for @\(agent.id) show up here."
                )
            } else {
                agentRunHistory(palette: p)
                if !agentJobs.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(agentJobs.enumerated()), id: \.element.id) { index, job in
                            if index > 0 {
                                Rectangle()
                                    .fill(p.border.opacity(0.35))
                                    .frame(height: 1)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(job.displayName)
                                    .font(.satSubheadline.weight(.semibold))
                                    .foregroundStyle(p.text)
                                Text(SATAutomationCatalog.humanScheduleLabel(job: job))
                                    .font(.satCaption)
                                    .foregroundStyle(p.textMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func agentRunHistory(palette p: SATThemePalette) -> some View {
        let totals = SATAutomationHistory.totals(agentHistoryBuckets)
        SATCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Run history")
                            .font(.satHeadline)
                            .foregroundStyle(p.text)
                        Text("Last 30 days")
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 6) {
                        agentHistoryLegend(count: totals.succeeded, label: "Succeeded", color: p.success)
                        agentHistoryLegend(count: totals.failed, label: "Failed", color: p.danger)
                        if totals.running > 0 {
                            agentHistoryLegend(count: totals.running, label: "Running", color: Color(hex: "#0891b2"))
                        }
                    }
                }
                SATAutomationRunChart(buckets: agentHistoryBuckets)
            }
        }
    }

    private func agentHistoryLegend(count: Int, label: String, color: Color) -> some View {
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

    @ViewBuilder
    private func overviewTab(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if loadingOverview {
                SATShimmerStack(rows: 3)
            } else if let overviewError {
                SATCard {
                    Text(overviewError)
                        .font(.satSubheadline)
                        .foregroundStyle(p.danger)
                }
            }

            SATFactoryView(agentID: agent.id)
            overviewTasksWidget(palette: p)
            overviewSkillsWidget(palette: p)
            overviewRelationshipsWidget(palette: p)
            overviewProjectsWidget(palette: p)
            overviewActivityWidget(palette: p)
            overviewRecentEventsWidget(palette: p)
        }
    }

    private var agentOverviewTasks: [TaskItem] {
        overviewTasks
            .filter { ($0.assigneeIds ?? []).contains(agent.id) }
            .sorted { lhs, rhs in
                let lDone = lhs.status == "done"
                let rDone = rhs.status == "done"
                if lDone != rDone { return !lDone && rDone }
                return (lhs.updatedAt ?? lhs.createdAt ?? "").localizedStandardCompare(rhs.updatedAt ?? rhs.createdAt ?? "") == .orderedDescending
            }
    }

    private var agentOverviewProjects: [ProjectItem] {
        let taskProjectIDs = Set(agentOverviewTasks.compactMap(\.projectId))
        let teamIDs = Set(overviewTeams.filter { $0.members.contains(agent.id) || $0.lead == agent.id }.map(\.id))
        let related = overviewProjects.filter { project in
            taskProjectIDs.contains(project.id) || !(Set(project.teamIds ?? []).isDisjoint(with: teamIDs))
        }
        return related.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var agentOverviewSessions: [ChatSession] {
        let matchingSessions: [ChatSession] = overviewSessions.filter(isAgentOverviewSession)
        return matchingSessions.sorted { lhs, rhs in
            overviewSessionTimestamp(lhs).localizedStandardCompare(overviewSessionTimestamp(rhs)) == .orderedDescending
        }
    }

    private func isAgentOverviewSession(_ session: ChatSession) -> Bool {
        if session.agentId == agent.id { return true }
        let key = session.sessionKey ?? ""
        return key.contains("agent:\(agent.id)") || key.contains("/\(agent.id)")
    }

    private func overviewSessionTimestamp(_ session: ChatSession) -> String {
        session.lastMessageAt ?? session.updatedAt ?? session.createdAt ?? ""
    }

    @ViewBuilder
    private func overviewWidget<Content: View>(title: String, systemImage: String, palette p: SATThemePalette, @ViewBuilder content: @escaping () -> Content) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: systemImage)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.primaryStrong)
                    Text(title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                    Spacer()
                }
                content()
            }
        }
    }

    @ViewBuilder
    private func overviewTasksWidget(palette p: SATThemePalette) -> some View {
        let tasks = agentOverviewTasks
        let open = tasks.filter { $0.status != "done" }.count
        let done = tasks.filter { $0.status == "done" }.count

        overviewWidget(title: "Tasks", systemImage: "checklist", palette: p) {
            if tasks.isEmpty {
                overviewEmpty("No tasks assigned yet.", palette: p)
            } else {
                HStack(spacing: 8) {
                    metricChip("Open", value: open, palette: p)
                    metricChip("Done", value: done, palette: p)
                    metricChip("Total", value: tasks.count, palette: p)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(tasks.prefix(5)), id: \.id) { task in
                        overviewTaskRow(task, palette: p)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewSkillsWidget(palette p: SATThemePalette) -> some View {
        let skills = displayedOverviewSkills

        overviewWidget(title: "Skills", systemImage: "wand.and.stars", palette: p) {
            if skills.isEmpty {
                overviewEmpty("No agent-specific skills assigned yet.", palette: p)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(skills.prefix(12), id: \.self) { skill in
                        Text(skill)
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(p.primaryStrong)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(p.surfaceMuted.opacity(0.7)))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewRelationshipsWidget(palette p: SATThemePalette) -> some View {
        let parent = overviewOrgTree?.parentBy[agent.id] ?? nil
        let peers = overviewOrgTree?.childrenBy[parent ?? ""]?.filter { $0 != agent.id } ?? []
        let reports = overviewOrgTree?.childrenBy[agent.id] ?? []
        let teams = overviewTeams.filter { $0.members.contains(agent.id) || $0.lead == agent.id }

        overviewWidget(title: "Relationships", systemImage: "point.3.connected.trianglepath.dotted", palette: p) {
            VStack(alignment: .leading, spacing: 8) {
                relationshipRow("Reports to", values: parent.map { [$0] } ?? [], empty: "Top level", palette: p)
                relationshipRow("Peers", values: peers, empty: "No peers in org chart", palette: p)
                relationshipRow("Direct reports", values: reports, empty: "No direct reports", palette: p)
                relationshipRow("Teams", values: teams.map(\.displayName), empty: "No team membership", palette: p)
            }
        }
    }

    @ViewBuilder
    private func overviewProjectsWidget(palette p: SATThemePalette) -> some View {
        overviewWidget(title: "Projects", systemImage: "folder", palette: p) {
            if agentOverviewProjects.isEmpty {
                overviewEmpty("No related projects yet.", palette: p)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(agentOverviewProjects.prefix(5), id: \.id) { project in
                        HStack(spacing: 8) {
                            SATProjectColorDot(color: project.color)
                            Text(project.name)
                                .font(.satSubheadline.weight(.medium))
                                .foregroundStyle(p.text)
                            Spacer()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewActivityWidget(palette p: SATThemePalette) -> some View {
        overviewWidget(title: "Activity", systemImage: "waveform.path.ecg", palette: p) {
            if overviewPulseRuns.isEmpty {
                overviewEmpty("No recent pulse activity yet.", palette: p)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(overviewPulseRuns.prefix(3), id: \.id) { run in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                SATLabelPill(text: run.succeeded ? "OK" : "Error", tone: run.succeeded ? .success : .danger)
                                Spacer()
                                Text(formatTimestamp(run.finishedAt ?? run.createdAt))
                                    .font(.satCaption2)
                                    .foregroundStyle(p.textMuted)
                            }
                            Text(run.name ?? run.jobId ?? "Pulse run")
                                .font(.satSubheadline.weight(.medium))
                                .foregroundStyle(p.text)
                            if let summary = run.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                                Text(summary)
                                    .font(.satCaption)
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(3)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewRecentEventsWidget(palette p: SATThemePalette) -> some View {
        let events = agentOverviewSessions

        overviewWidget(title: "Recent events", systemImage: "clock.arrow.circlepath", palette: p) {
            if events.isEmpty {
                overviewEmpty("No recent chat events yet.", palette: p)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(events.prefix(5), id: \.id) { session in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? session.title! : "Agent chat")
                                .font(.satSubheadline.weight(.medium))
                                .foregroundStyle(p.text)
                            if let snippet = session.lastSnippet?.trimmingCharacters(in: .whitespacesAndNewlines), !snippet.isEmpty {
                                Text(snippet)
                                    .font(.satCaption)
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewTaskRow(_ task: TaskItem, palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                SATStatusPill(column: SATDisplayColumn.column(forStatus: task.status))
                Spacer()
                if let priority = task.priority, !priority.isEmpty {
                    Text(priority.uppercased())
                        .font(.satCaption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                }
            }
            Text(task.title)
                .font(.satSubheadline.weight(.medium))
                .foregroundStyle(p.text)
                .lineLimit(2)
            if let projectID = task.projectId, let project = overviewProjects.first(where: { $0.id == projectID }) {
                HStack(spacing: 4) {
                    SATProjectColorDot(color: project.color)
                    Text(project.name)
                }
                .font(.satCaption2)
                .foregroundStyle(p.textMuted)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func metricChip(_ label: String, value: Int, palette p: SATThemePalette) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.satHeadline.weight(.semibold))
                .foregroundStyle(p.text)
            Text(label)
                .font(.satCaption2)
                .foregroundStyle(p.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.surfaceMuted.opacity(0.55)))
    }

    @ViewBuilder
    private func relationshipRow(_ label: String, values: [String], empty: String, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(p.textMuted)
                .frame(width: 92, alignment: .leading)
            Text(values.isEmpty ? empty : values.map(agentRelationshipLabel).joined(separator: ", "))
                .font(.satCaption)
                .foregroundStyle(values.isEmpty ? p.textMuted : p.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func agentRelationshipLabel(_ idOrName: String) -> String {
        if idOrName == SATOrgChart.humanID { return "You" }
        return overviewAgents.first(where: { $0.id == idOrName })?.displayName ?? idOrName
    }

    @ViewBuilder
    private func overviewEmpty(_ text: String, palette p: SATThemePalette) -> some View {
        Text(text)
            .font(.satSubheadline)
            .foregroundStyle(p.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }

    private func formatTimestamp(_ raw: String?) -> String {
        guard let raw, let date = SATDateFormat.parseISO(raw) else { return "—" }
        return SATDateFormat.mediumDateTime(date)
    }

    private func normalizedSkillCommand(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: " ", with: "-")
            .lowercased()
    }

    @ViewBuilder
    private func identityCard(palette p: SATThemePalette) -> some View {
        documentPreviewCard(
            title: "IDENTITY.md",
            text: detail?.identityMd ?? "",
            emptyText: "No identity notes yet. Add purpose, tone, and operating principles for @\(agent.id).",
            palette: p,
            onEdit: openIdentityEditor
        )
    }

    @ViewBuilder
    private func soulCard(palette p: SATThemePalette) -> some View {
        documentPreviewCard(
            title: "SOUL.md",
            text: detail?.soul ?? "",
            emptyText: "No soul notes yet. Add durable guidance for how @\(agent.id) should think, act, and improve.",
            palette: p,
            onEdit: openSoulEditor
        )
    }

    @ViewBuilder
    private func documentPreviewCard(title: String, text: String, emptyText: String, palette p: SATThemePalette, onEdit: @escaping () -> Void) -> some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        SATCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Text(title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                    Spacer()
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.satSubheadline.weight(.semibold))
                            .foregroundStyle(p.primaryStrong)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle()
                                    .fill(p.surfaceMuted.opacity(0.65))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(title)")
                }

                if trimmed.isEmpty {
                    Text(emptyText)
                        .font(.satSubheadline)
                        .foregroundStyle(p.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    SATChatMarkdownText(
                        markdown: firstLinesPreview(trimmed, maxLines: 5),
                        style: .assistant
                    )
                    .lineLimit(5)
                }
            }
        }
    }

    private func firstLinesPreview(_ content: String, maxLines: Int) -> String {
        content
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(maxLines)
            .joined(separator: "\n")
    }

    private func openIdentityEditor() {
        identityDraft = detail?.identityMd ?? ""
        identityBaseline = identityDraft
        identitySaveError = nil
        identitySaveSuccess = nil
        SATHaptics.light()
        showIdentityEditor = true
    }

    private func replacingDetail(identityMd: String) -> AgentDetailResponse {
        AgentDetailResponse(
            ok: true,
            id: agent.id,
            connected: detail?.connected,
            modelOverride: detail?.modelOverride,
            defaultModel: detail?.defaultModel,
            effectiveModel: detail?.effectiveModel,
            fallbackOverride: detail?.fallbackOverride,
            defaultFallback: detail?.defaultFallback,
            effectiveFallback: detail?.effectiveFallback,
            voiceId: detail?.voiceId,
            soul: detail?.soul,
            agentsMd: detail?.agentsMd,
            identityMd: identityMd,
            memoryFiles: detail?.memoryFiles,
            sessions: detail?.sessions
        )
    }

    @MainActor
    private func saveIdentity() async {
        savingIdentity = true
        identitySaveError = nil
        identitySaveSuccess = nil
        defer { savingIdentity = false }

        if session.usePreviewData {
            detail = replacingDetail(identityMd: identityDraft)
            identityBaseline = identityDraft
            identitySaveSuccess = "Saved (demo)."
            SATHaptics.success()
            showIdentityEditor = false
            return
        }

        guard let api = session.makeTenantAPI() else {
            identitySaveError = "Workspace not connected"
            return
        }

        do {
            try await api.writeAgentIdentity(agentId: agent.id, content: identityDraft)
            detail = replacingDetail(identityMd: identityDraft)
            identityBaseline = identityDraft
            identitySaveSuccess = "Saved."
            SATHaptics.success()
            note = "IDENTITY.md saved."
            showIdentityEditor = false
        } catch {
            identitySaveError = UserFacingError.message(for: error)
        }
    }

    @ViewBuilder
    private func configTab(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if detail?.connected != true {
                Text("Connect this agent in the workspace registry before applying model overrides.")
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
            }

            SATCard {
                VStack(alignment: .leading, spacing: 12) {
                    SATPopupSelectField(
                        label: "Model",
                        placeholder: SATChatModels.autoTitle,
                        items: modelMenuItems(options: modelPickerOptions),
                        selection: $modelDraft,
                        searchable: modelPickerOptions.count > 8,
                        searchPlaceholder: "Search models…"
                    )
                    SATPopupSelectField(
                        label: "Secondary override",
                        placeholder: SATChatModels.autoTitle,
                        items: modelMenuItems(options: modelPickerOptions),
                        selection: $fallbackDraft,
                        searchable: modelPickerOptions.count > 8,
                        searchPlaceholder: "Search models…"
                    )

                    Text("Auto follows workspace routing. Pin a model to lock this agent.")
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                    configRow("Effective", value: detail?.effectiveModel ?? detail?.defaultModel ?? "not configured", palette: p)
                    configRow("Effective secondary", value: detail?.effectiveFallback ?? detail?.defaultFallback ?? "system default", palette: p)

                    SATButton(title: "Save model settings", systemImage: "cpu", kind: .secondary, isLoading: working) {
                        Task { await saveModelSettings() }
                    }
                    .disabled(detail?.connected != true)
                }
            }

            if voiceEnabled {
                SATCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Voice (ElevenLabs)")
                            .font(.satSubheadline.weight(.semibold))
                            .foregroundStyle(p.text)
                        SATPopupSelectField(
                            label: "Voice",
                            placeholder: "System default",
                            items: voiceMenuItems,
                            selection: $voiceDraft,
                            searchable: voiceOptions.count > 8,
                            searchPlaceholder: "Search voices…"
                        )
                        SATButton(title: "Save voice", systemImage: "waveform", kind: .secondary, isLoading: working) {
                            Task { await saveVoice() }
                        }
                    }
                }
            }

            identityCard(palette: p)
            soulCard(palette: p)
        }
    }

    private var voiceMenuItems: [SATPopupMenuItem] {
        let defaultRow = SATPopupMenuItem(id: voiceDefaultToken, title: "System default", systemImage: "waveform")
        let rows = voiceOptions.map { voice in
            SATPopupMenuItem(id: voice.voiceId, title: voice.label, subtitle: voice.voiceId)
        }
        return [defaultRow] + rows
    }

    @ViewBuilder
    private func filesTab(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            agentFileSearchBar(palette: p)
            agentFileBreadcrumb(palette: p)

            if loadingFiles {
                SATShimmerStack(rows: 5).padding(.top, 8)
            } else if let fileError {
                SATEmptyState(
                    icon: "folder",
                    title: "Workspace unavailable",
                    message: fileError,
                    actionTitle: "Retry",
                    action: { Task { await loadAgentDirectory() } }
                )
            } else if !fileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                agentFileSearchResultsList(palette: p)
            } else if fileEntries.isEmpty {
                SATEmptyState(
                    icon: "folder",
                    title: currentFilePath.isEmpty ? "Workspace is empty" : "Empty folder",
                    message: currentFilePath.isEmpty ? "Workspace files will appear here." : "This folder has no visible files."
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(Array(fileEntries.enumerated()), id: \.element.id) { index, entry in
                        Button {
                            openAgentFileEntry(entry)
                        } label: {
                            agentFileBrowserRow(entry: entry, palette: p)
                        }
                        .buttonStyle(.plain)
                        .satStaggeredAppear(index: min(index, 8))
                    }
                }
            }
        }
        .task { await loadAgentDirectory() }
    }

    @ViewBuilder
    private func agentFileSearchBar(palette p: SATThemePalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(p.textMuted)
            TextField("Search workspace", text: $fileSearchQuery)
                .font(.satSubheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await runAgentFileSearch() } }
            if searchingFiles {
                ProgressView().controlSize(.small)
            } else if !fileSearchQuery.isEmpty {
                Button("Search") { Task { await runAgentFileSearch() } }
                    .font(.satCaption.weight(.semibold))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surfaceMuted)
        )
    }

    @ViewBuilder
    private func agentFileBreadcrumb(palette p: SATThemePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                breadcrumbButton("Workspace", path: "", palette: p)
                ForEach(agentFilePathComponents, id: \.path) { component in
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                    breadcrumbButton(component.name, path: component.path, palette: p)
                }
            }
            .padding(.bottom, 2)
        }
    }

    private var agentFilePathComponents: [(name: String, path: String)] {
        guard !currentFilePath.isEmpty else { return [] }
        let parts = currentFilePath.split(separator: "/").map(String.init)
        var built: [(String, String)] = []
        for (index, part) in parts.enumerated() {
            let path = parts[0...index].joined(separator: "/")
            built.append((part, path))
        }
        return built
    }

    @ViewBuilder
    private func breadcrumbButton(_ title: String, path: String, palette p: SATThemePalette) -> some View {
        Button {
            navigateAgentFiles(to: path)
        } label: {
            Text(title)
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(path == currentFilePath ? p.primaryStrong : p.textMuted)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func agentFileSearchResultsList(palette p: SATThemePalette) -> some View {
        if searchingFiles {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching files...")
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
            }
            .padding(.vertical, 10)
        } else if fileSearchResults.isEmpty {
            SATEmptyState(icon: "magnifyingglass", title: "No matching files", message: "Try a different file name or path.")
        } else {
            LazyVStack(spacing: 8) {
                ForEach(fileSearchResults) { result in
                    Button {
                        openAgentFileSearchResult(result)
                    } label: {
                        agentFileSearchRow(entry: result, palette: p)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func agentFileBrowserRow(entry: FSEntry, palette p: SATThemePalette) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.isDirectory ? "folder.fill" : fileIcon(for: entry.path))
                .font(.title3)
                .foregroundStyle(entry.isDirectory ? p.primaryStrong : p.textMuted)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let bytes = entry.bytes {
                        Text(formatBytes(bytes))
                    }
                    if let dateString = entry.updatedAt, let date = SATDateFormat.parseISO(dateString) {
                        if entry.bytes != nil { Text("•") }
                        Text(SATDateFormat.mediumDateTime(date))
                    }
                }
                .font(.satCaption2)
                .foregroundStyle(p.textMuted)
            }
            Spacer()
            if entry.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.textMuted.opacity(0.7))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surface.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(p.border.opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func agentFileSearchRow(entry: WorkspaceSearchEntry, palette p: SATThemePalette) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind == "dir" ? "folder.fill" : fileIcon(for: entry.path))
                .font(.title3)
                .foregroundStyle(entry.kind == "dir" ? p.primaryStrong : p.textMuted)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Text(entry.path)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let bytes = entry.bytes {
                        Text(formatBytes(bytes))
                    }
                    if let dateString = entry.updatedAt, let date = SATDateFormat.parseISO(dateString) {
                        if entry.bytes != nil { Text("•") }
                        Text(SATDateFormat.mediumDateTime(date))
                    }
                }
                .font(.satCaption2)
                .foregroundStyle(p.textMuted)
            }
            Spacer()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surface.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(p.border.opacity(0.28), lineWidth: 1)
        )
    }

    private func openPendingWorkspaceFile() {
        guard let path = SATAppNavigation.consumePendingAgentFile(for: agent.id) else { return }
        tab = .workspace
        let name = path.split(separator: "/").last.map(String.init) ?? path
        openAgentFileEntry(FSEntry(name: name, path: path, kind: "file", bytes: nil, updatedAt: nil))
    }

    private func openAgentFileEntry(_ entry: FSEntry) {
        if entry.isDirectory {
            navigateAgentFiles(to: entry.path)
            return
        }
        selectedFile = entry
        selectedFileContent = ""
        selectedFileCanWrite = false
        if AgentFilePreviewKind(path: entry.path) != nil {
            selectedFileLoading = false
            return
        }
        Task { await loadAgentFile(entry) }
    }

    private func openAgentFileSearchResult(_ entry: WorkspaceSearchEntry) {
        if entry.kind == "dir" {
            fileSearchQuery = ""
            fileSearchResults = []
            navigateAgentFiles(to: entry.path)
            return
        }
        let fileEntry = FSEntry(
            name: entry.name,
            path: entry.path,
            kind: "file",
            bytes: entry.bytes,
            updatedAt: entry.updatedAt
        )
        selectedFile = fileEntry
        selectedFileContent = ""
        selectedFileCanWrite = false
        if AgentFilePreviewKind(path: fileEntry.path) != nil {
            selectedFileLoading = false
            return
        }
        Task { await loadAgentFile(fileEntry) }
    }

    private func navigateAgentFiles(to path: String) {
        if path.isEmpty {
            filePathStack = [""]
        } else {
            let parts = path.split(separator: "/").map(String.init)
            var stack: [String] = [""]
            for index in parts.indices {
                stack.append(parts[0...index].joined(separator: "/"))
            }
            filePathStack = stack
        }
        fileSearchQuery = ""
        fileSearchResults = []
        Task { await loadAgentDirectory() }
    }

    @MainActor
    private func loadAgentDirectory() async {
        loadingFiles = true
        fileError = nil
        defer { loadingFiles = false }

        if session.usePreviewData {
            let all = (detail?.memoryFiles ?? []) + (detail?.sessions ?? [])
            let prefix = currentFilePath.isEmpty ? "" : "\(currentFilePath)/"
            fileEntries = all
                .filter { currentFilePath.isEmpty || $0.path.hasPrefix(prefix) }
                .map { meta in
                    let remainder = currentFilePath.isEmpty ? meta.path : String(meta.path.dropFirst(prefix.count))
                    let name = remainder.split(separator: "/").first.map(String.init) ?? meta.path
                    let isDir = remainder.contains("/")
                    return FSEntry(name: name, path: isDir ? "\(prefix)\(name)" : meta.path, kind: isDir ? "dir" : "file", bytes: isDir ? nil : meta.bytes, updatedAt: meta.modifiedAt)
                }
            fileEntries = Array(Dictionary(grouping: fileEntries, by: \.path).compactMap { $0.value.first })
                .sorted { ($0.isDirectory == $1.isDirectory) ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : $0.isDirectory }
            return
        }

        guard let api = session.makeTenantAPI() else {
            fileError = "Workspace not connected"
            return
        }

        do {
            fileEntries = try await api.listAgentDirectory(agentId: agent.id, path: currentFilePath)
        } catch let err {
            fileError = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func runAgentFileSearch() async {
        let query = fileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            fileSearchResults = []
            return
        }
        searchingFiles = true
        defer { searchingFiles = false }

        if session.usePreviewData {
            fileSearchResults = ((detail?.memoryFiles ?? []) + (detail?.sessions ?? []))
                .filter { $0.path.localizedCaseInsensitiveContains(query) }
                .map { WorkspaceSearchEntry(path: $0.path, name: fileName(for: $0.path), kind: "file", bytes: $0.bytes, updatedAt: $0.modifiedAt) }
            return
        }

        guard let api = session.makeTenantAPI() else { return }
        do {
            fileSearchResults = try await api.searchAgentFiles(agentId: agent.id, query: query)
        } catch {
            fileSearchResults = []
        }
    }

    @MainActor
    private func loadAgentFile(_ entry: FSEntry) async {
        selectedFileLoading = true
        defer { selectedFileLoading = false }

        if session.usePreviewData {
            selectedFileContent = entry.path.hasSuffix(".md") ? "# \(entry.name)\n\nPreview agent file content." : "Preview agent file content."
            selectedFileCanWrite = SATWorkspaceFileRules.isEditableTextPath(entry.path)
            return
        }

        guard let api = session.makeTenantAPI() else { return }
        do {
            let resp = try await api.readAgentFile(agentId: agent.id, path: entry.path)
            selectedFileContent = resp.content ?? "(Binary or unreadable file)"
            selectedFileCanWrite = resp.canWrite == true
        } catch let err {
            selectedFileContent = UserFacingError.message(for: err)
            selectedFileCanWrite = false
        }
    }

    private func fileIcon(for path: String) -> String {
        let lowered = path.lowercased()
        if lowered.hasSuffix(".md") { return "doc.text.fill" }
        if lowered.hasSuffix(".json") { return "doc.plaintext.fill" }
        if lowered.contains("session") { return "bubble.left.and.bubble.right.fill" }
        return "doc.text"
    }

    private func fileName(for path: String) -> String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    private func formatBytes(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private func modelMenuItems(options: [String]) -> [SATPopupMenuItem] {
        SATChatModels.menuItems(modelIDs: options, leading: [SATChatModels.agentAutoItem])
    }

    private func openSoulEditor() {
        soulDraft = detail?.soul ?? ""
        soulBaseline = soulDraft
        soulSaveError = nil
        soulSaveSuccess = nil
        SATHaptics.light()
        showSoulEditor = true
    }

    @ViewBuilder
    private func configRow(_ label: String, value: String, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
            Spacer()
            Text(value)
                .font(.satCaption.weight(.medium))
                .foregroundStyle(p.text)
                .multilineTextAlignment(.trailing)
        }
    }

    private var modelPickerOptions: [String] {
        SATChatModels.pickerModelIDs(
            catalog: modelCatalog,
            extras: [
                detail?.defaultModel,
                detail?.effectiveModel,
                detail?.defaultFallback,
                detail?.effectiveFallback,
                detail?.modelOverride,
                detail?.fallbackOverride,
            ].compactMap { $0 }
        )
    }

    // MARK: - Actions

    @MainActor
    private func loadAll() async {
        loadingDetail = true
        error = nil
        defer { loadingDetail = false }

        if session.usePreviewData {
            detail = AgentDetailResponse(
                ok: true,
                id: agent.id,
                connected: true,
                modelOverride: nil,
                defaultModel: "gpt-4.1",
                effectiveModel: "gpt-4.1",
                fallbackOverride: nil,
                defaultFallback: nil,
                effectiveFallback: nil,
                voiceId: nil,
                soul: "# Demo agent soul\n\nYou are helpful.",
                agentsMd: nil,
                identityMd: "# Identity\n\nDemo agent.",
                memoryFiles: [
                    AgentFileMeta(path: "IDENTITY.md", bytes: 1024, modifiedAt: "2026-06-20T10:00:00Z"),
                    AgentFileMeta(path: "SOUL.md", bytes: 2048, modifiedAt: "2026-06-20T11:00:00Z"),
                    AgentFileMeta(path: "MEMORY.md", bytes: 4096, modifiedAt: "2026-06-20T12:00:00Z")
                ],
                sessions: [
                    AgentFileMeta(path: "sessions/chat-123.json", bytes: 512, modifiedAt: "2026-06-20T13:00:00Z"),
                    AgentFileMeta(path: "sessions/task-456.json", bytes: 890, modifiedAt: "2026-06-20T14:00:00Z")
                ]
            )
            applyDetailToDrafts()
            loadPreviewOverviewData()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            async let detailR = api.fetchAgent(id: agent.id)
            let modelsR = api.fetchSupportedModelCatalog()
            async let voiceR = api.fetchVoiceCatalog()
            detail = try await detailR
            adoptIdentity(from: detail)
            modelCatalog = modelsR.models ?? []
            let voice = try await voiceR
            voiceEnabled = voice.enabled
            voiceOptions = voice.voices
            applyDetailToDrafts()
            await loadOverviewData(api: api)
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func adoptIdentity(from detail: AgentDetailResponse?) {
        guard let detail else { return }
        let saved = detail.savedProfile
        let next = agent.applyingProfile(
            name: detail.name,
            iconId: saved.iconId ?? detail.iconId,
            iconColorId: saved.colorId ?? detail.iconColorId
        )
        guard next != agent else { return }
        agent = next
        onChange(next)
    }

    @MainActor
    private func loadPreviewOverviewData() {
        overviewTasks = PreviewData.tasks + PreviewData.completedTasks
        overviewProjects = PreviewData.projects
        overviewSkills = ["browser", "research", "writing"]
        overviewAgents = PreviewData.agents
        overviewTeams = PreviewData.teams
        overviewPulseRuns = PreviewData.pulseRuns.filter { ($0.agentId ?? "main") == agent.id }
        overviewSessions = PreviewData.sessions
        let ids = SATOrgChart.agentIDsForOrgChart(agents: PreviewData.agents)
        let parsed = SATOrgChart.parseDocument(raw: PreviewData.agentsMdOrgOverlay, agentIDs: ids)
        overviewOrgTree = SATOrgChart.buildTree(doc: parsed.doc, agentIDs: ids)
        loadingOverview = false
        overviewError = nil
    }

    @MainActor
    private func loadOverviewData(api: TenantAPI) async {
        loadingOverview = true
        overviewError = nil
        defer { loadingOverview = false }

        do {
            let tasks = try await api.fetchTasks()
            let projects = try await api.fetchProjects()
            let skills = try await api.fetchAgentSkillCommandNames(agentId: agent.id)
            let agents = try await api.fetchAgents()
            let teams = try await api.fetchTeams()
            let agentsMd = try await api.fetchAgentsMd()
            let pulses = try await api.fetchPulseRuns(limit: 6, agentId: agent.id)
            let sessions = try await api.fetchChatSessions()

            overviewTasks = tasks
            overviewProjects = projects
            overviewSkills = skills
            overviewAgents = agents
            overviewTeams = teams
            overviewPulseRuns = pulses
            overviewSessions = sessions

            let ids = SATOrgChart.agentIDsForOrgChart(agents: agents)
            let parsed = SATOrgChart.parseDocument(raw: agentsMd, agentIDs: ids)
            overviewOrgTree = SATOrgChart.buildTree(doc: parsed.doc, agentIDs: ids)
        } catch let err {
            overviewError = UserFacingError.message(for: err)
        }
    }

    private func applyDetailToDrafts() {
        if let override = detail?.modelOverride, !override.isEmpty {
            modelDraft = override
        } else {
            modelDraft = systemDefaultToken
        }
        if let fb = detail?.fallbackOverride, !fb.isEmpty {
            fallbackDraft = fb
        } else {
            fallbackDraft = systemDefaultToken
        }
        soulDraft = detail?.soul ?? ""
        soulBaseline = soulDraft
        identityDraft = detail?.identityMd ?? ""
        identityBaseline = identityDraft
        if let vid = detail?.voiceId, !vid.isEmpty {
            voiceDraft = vid
        } else {
            voiceDraft = voiceDefaultToken
        }
    }

    @MainActor
    private func ensureDirectChat(force: Bool = false) async {
        if directChat != nil, !force { return }
        if force { directChat = nil }
        chatError = nil
        if session.usePreviewData {
            directChat = PreviewData.sessions.first { $0.agentId == agent.id } ?? PreviewData.sessions.first
            return
        }
        guard let api = session.makeTenantAPI() else {
            chatError = "Workspace not connected"
            return
        }
        do {
            directChat = try await api.createChatSession(agentId: agent.id, mode: "agent_main")
        } catch let err {
            chatError = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func loadAgentAutomations() async {
        if session.usePreviewData {
            agentJobs = PreviewData.cronJobs.filter(jobTargetsAgent)
            agentPulseRuns = PreviewData.pulseRuns.filter { ($0.agentId ?? "main") == agent.id }
            return
        }
        guard let api = session.makeTenantAPI() else {
            if agentJobs.isEmpty && agentPulseRuns.isEmpty { automationsError = "Workspace not connected" }
            return
        }
        if agentJobs.isEmpty && agentPulseRuns.isEmpty { loadingAutomations = true }
        automationsError = nil
        defer { loadingAutomations = false }
        do {
            async let jobsResponse = api.fetchCronJobs()
            async let runsResponse = api.fetchPulseRuns(limit: 200, agentId: agent.id)
            let jobs = try await jobsResponse.jobs
            agentJobs = jobs.filter(jobTargetsAgent)
            agentPulseRuns = (try? await runsResponse) ?? agentPulseRuns
        } catch let err {
            if agentJobs.isEmpty && agentPulseRuns.isEmpty {
                automationsError = UserFacingError.message(for: err)
            }
        }
    }

    private func jobTargetsAgent(_ job: CronJobItem) -> Bool {
        let assigned = job.payload?.agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !assigned.isEmpty { return assigned == agent.id }
        return job.jobId == "pulse-\(agent.id)"
    }

    @MainActor
    private func ping() async {
        if session.usePreviewData {
            SATHaptics.success()
            note = "Pulse sent (demo)."
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            try await api.pingAgent(id: agent.id)
            SATHaptics.success()
            note = "Pulse sent to @\(agent.id)."
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func saveModelSettings() async {
        if session.usePreviewData {
            note = "Model saved (demo)."
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        error = nil
        note = nil
        defer { working = false }
        let model = modelDraft == systemDefaultToken ? nil : modelDraft
        let fallback = fallbackDraft == systemDefaultToken ? nil : fallbackDraft
        do {
            let resp = try await api.patchAgentModel(id: agent.id, model: model, fallback: fallback)
            detail = AgentDetailResponse(
                ok: true,
                id: agent.id,
                connected: detail?.connected,
                modelOverride: resp.modelOverride,
                defaultModel: detail?.defaultModel,
                effectiveModel: resp.effectiveModel,
                fallbackOverride: resp.fallbackOverride,
                defaultFallback: detail?.defaultFallback,
                effectiveFallback: resp.effectiveFallback,
                voiceId: detail?.voiceId,
                soul: detail?.soul,
                agentsMd: detail?.agentsMd,
                identityMd: detail?.identityMd,
                memoryFiles: detail?.memoryFiles,
                sessions: detail?.sessions
            )
            SATHaptics.success()
            note = "Model settings saved."
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func saveVoice() async {
        if session.usePreviewData {
            note = "Voice saved (demo)."
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        error = nil
        note = nil
        defer { working = false }
        let voiceId = voiceDraft == voiceDefaultToken ? nil : voiceDraft
        do {
            try await api.patchAgentVoice(id: agent.id, voiceId: voiceId)
            detail = AgentDetailResponse(
                ok: true,
                id: agent.id,
                connected: detail?.connected,
                modelOverride: detail?.modelOverride,
                defaultModel: detail?.defaultModel,
                effectiveModel: detail?.effectiveModel,
                fallbackOverride: detail?.fallbackOverride,
                defaultFallback: detail?.defaultFallback,
                effectiveFallback: detail?.effectiveFallback,
                voiceId: voiceId,
                soul: detail?.soul,
                agentsMd: detail?.agentsMd,
                identityMd: detail?.identityMd,
                memoryFiles: detail?.memoryFiles,
                sessions: detail?.sessions
            )
            SATHaptics.success()
            note = "Voice saved."
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func saveSoul() async {
        if session.usePreviewData {
            detail = AgentDetailResponse(
                ok: true,
                id: agent.id,
                connected: detail?.connected,
                modelOverride: detail?.modelOverride,
                defaultModel: detail?.defaultModel,
                effectiveModel: detail?.effectiveModel,
                fallbackOverride: detail?.fallbackOverride,
                defaultFallback: detail?.defaultFallback,
                effectiveFallback: detail?.effectiveFallback,
                voiceId: detail?.voiceId,
                soul: soulDraft,
                agentsMd: detail?.agentsMd,
                identityMd: detail?.identityMd,
                memoryFiles: detail?.memoryFiles,
                sessions: detail?.sessions
            )
            soulBaseline = soulDraft
            soulSaveSuccess = "Saved (demo)."
            note = "SOUL saved (demo)."
            showSoulEditor = false
            return
        }
        guard let api = session.makeTenantAPI() else {
            soulSaveError = "Workspace not connected"
            return
        }
        savingSoul = true
        soulSaveError = nil
        soulSaveSuccess = nil
        note = nil
        defer { savingSoul = false }
        do {
            try await api.writeAgentSoul(agentId: agent.id, content: soulDraft)
            detail = AgentDetailResponse(
                ok: true,
                id: agent.id,
                connected: detail?.connected,
                modelOverride: detail?.modelOverride,
                defaultModel: detail?.defaultModel,
                effectiveModel: detail?.effectiveModel,
                fallbackOverride: detail?.fallbackOverride,
                defaultFallback: detail?.defaultFallback,
                effectiveFallback: detail?.effectiveFallback,
                voiceId: detail?.voiceId,
                soul: soulDraft,
                agentsMd: detail?.agentsMd,
                identityMd: detail?.identityMd,
                memoryFiles: detail?.memoryFiles,
                sessions: detail?.sessions
            )
            soulBaseline = soulDraft
            soulSaveSuccess = "Saved."
            SATHaptics.success()
            note = "SOUL.md saved. Runtime may restart to apply changes."
            showSoulEditor = false
        } catch let err {
            soulSaveError = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func setEnabled(_ enabled: Bool) async {
        if session.usePreviewData {
            agent = agent.replacing(disabled: !enabled)
            onChange(agent)
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            try await api.setAgentDisabled(id: agent.id, disabled: !enabled)
            agent = agent.replacing(disabled: !enabled)
            onChange(agent)
            SATHaptics.success()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func deleteAgent() async {
        if session.usePreviewData {
            onChange(nil)
            dismiss()
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        working = true
        defer { working = false }
        do {
            try await api.deleteAgent(id: agent.id)
            SATHaptics.success()
            onChange(nil)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var frames: [CGRect] = []

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: y + rowHeight), frames)
    }
}

private enum AgentFilePreviewKind {
    case rasterImage
    case svg
    case browser

    init?(path: String) {
        let lowered = path.lowercased()
        if [".png", ".jpg", ".jpeg", ".webp", ".gif"].contains(where: { lowered.hasSuffix($0) }) {
            self = .rasterImage
            return
        }
        if lowered.hasSuffix(".svg") {
            self = .svg
            return
        }
        if lowered.hasSuffix(".pdf") {
            self = .browser
            return
        }
        return nil
    }
}

private struct AgentRawImagePreview: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    let agentId: String
    let entry: FSEntry

    @State private var image: UIImage?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        let p = theme.palette
        Group {
            if loading {
                ProgressView("Loading image...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                SATEmptyState(icon: "photo", title: "Image unavailable", message: error)
            } else if let image {
                SATZoomableImageView(image: image)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                            .fill(p.surface.opacity(0.92))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                            .stroke(p.border.opacity(0.35), lineWidth: 1)
                    )
            } else {
                SATEmptyState(icon: "photo", title: "Image unavailable", message: "This image could not be decoded on device.")
            }
        }
        .task(id: entry.path) {
            await load()
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        image = nil
        defer { loading = false }

        if session.usePreviewData {
            image = UIImage(systemName: "photo")
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let data = try await api.fetchAgentRawFile(agentId: agentId, path: entry.path)
            guard let decoded = UIImage(data: data) else {
                error = "This image format is not supported by the device preview."
                return
            }
            image = decoded
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

private struct SATZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 6
        scrollView.bouncesZoom = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.backgroundColor = .clear

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        context.coordinator.scrollView = scrollView

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        guard let imageView = context.coordinator.imageView else { return }
        if imageView.image !== image {
            imageView.image = image
        }
        DispatchQueue.main.async {
            context.coordinator.configureImageFrame(in: scrollView)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?
        private var lastBounds: CGRect = .zero

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerImage(in: scrollView)
        }

        func configureImageFrame(in scrollView: UIScrollView) {
            guard let imageView, let image = imageView.image else { return }
            guard scrollView.bounds.width > 0, scrollView.bounds.height > 0 else { return }
            if lastBounds == scrollView.bounds, scrollView.zoomScale != scrollView.minimumZoomScale { return }
            lastBounds = scrollView.bounds

            let imageSize = image.size
            let boundsSize = scrollView.bounds.size
            let widthScale = boundsSize.width / max(imageSize.width, 1)
            let heightScale = boundsSize.height / max(imageSize.height, 1)
            let fitScale = min(widthScale, heightScale)
            let fittedSize = CGSize(width: imageSize.width * fitScale, height: imageSize.height * fitScale)

            imageView.frame = CGRect(origin: .zero, size: fittedSize)
            scrollView.contentSize = fittedSize
            scrollView.minimumZoomScale = 1
            scrollView.maximumZoomScale = max(6, 1 / max(fitScale, 0.01))
            scrollView.zoomScale = 1
            centerImage(in: scrollView)
        }

        @objc
        func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > scrollView.minimumZoomScale {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let zoomScale = min(scrollView.maximumZoomScale, 2.5)
                let size = CGSize(width: scrollView.bounds.width / zoomScale, height: scrollView.bounds.height / zoomScale)
                let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
                scrollView.zoom(to: CGRect(origin: origin, size: size), animated: true)
            }
        }

        private func centerImage(in scrollView: UIScrollView) {
            guard let imageView else { return }
            let horizontalInset = max((scrollView.bounds.width - scrollView.contentSize.width) / 2, 0)
            let verticalInset = max((scrollView.bounds.height - scrollView.contentSize.height) / 2, 0)
            scrollView.contentInset = UIEdgeInsets(top: verticalInset, left: horizontalInset, bottom: verticalInset, right: horizontalInset)
            if scrollView.zoomScale == scrollView.minimumZoomScale {
                imageView.center = CGPoint(
                    x: max(scrollView.contentSize.width, scrollView.bounds.width) / 2,
                    y: max(scrollView.contentSize.height, scrollView.bounds.height) / 2
                )
            }
        }
    }
}

private struct AgentSVGPreview: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    let agentId: String
    let entry: FSEntry

    @State private var svgHTML: String?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                ProgressView("Loading SVG...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                SATEmptyState(icon: "photo", title: "SVG unavailable", message: error)
            } else if let svgHTML {
                SATSVGWebView(html: svgHTML)
                    .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                            .stroke(theme.palette.border.opacity(0.35), lineWidth: 1)
                    )
            } else {
                SATEmptyState(icon: "photo", title: "SVG unavailable", message: "This SVG could not be rendered on device.")
            }
        }
        .task(id: entry.path) {
            await load()
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        svgHTML = nil
        defer { loading = false }

        if session.usePreviewData {
            let data = Data(##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 120"><rect width="200" height="120" rx="20" fill="#0f766e"/><text x="100" y="68" fill="white" font-size="24" text-anchor="middle">SVG</text></svg>"##.utf8)
            svgHTML = wrap(svgData: data)
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let data = try await api.fetchAgentRawFile(agentId: agentId, path: entry.path)
            svgHTML = wrap(svgData: data)
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    private func wrap(svgData: Data) -> String {
        let source = svgData.base64EncodedString()
        return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=8, user-scalable=yes">
          <style>
            html, body { margin:0; padding:0; width:100%; height:100%; background:transparent; overflow:hidden; }
            body { display:flex; align-items:center; justify-content:center; }
            img { max-width:100vw; max-height:100vh; width:auto; height:auto; display:block; }
          </style>
        </head>
        <body>
          <img alt="SVG preview" src="data:image/svg+xml;base64,\(source)">
        </body>
        </html>
        """
    }
}

private struct SATSVGWebView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.minimumZoomScale = 1
        webView.scrollView.maximumZoomScale = 6
        webView.loadHTMLString(html, baseURL: nil)
        context.coordinator.lastHTML = html
        return webView
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastHTML != html else { return }
        context.coordinator.lastHTML = html
        webView.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator {
        var lastHTML: String?
    }
}

private struct AgentFileEditorSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let agentId: String
    let entry: FSEntry
    let content: String
    let canWrite: Bool
    let loading: Bool
    let onSaved: () -> Void

    @State private var draft = ""
    @State private var baseline = ""
    @State private var saving = false
    @State private var saveError: String?
    @State private var saveSuccess: String?

    private var previewKind: AgentFilePreviewKind? {
        AgentFilePreviewKind(path: entry.path)
    }

    private var isEditable: Bool {
        SATWorkspaceFileRules.canEditWorkspaceFile(
            path: entry.path,
            content: loading ? nil : content,
            serverCanWrite: canWrite
        )
    }

    private var editorConfig: SATDocumentEditorConfiguration {
        SATDocumentEditorConfiguration(
            title: entry.name,
            pathLabel: "@\(agentId)/\(entry.path)",
            intro: entry.updatedAt.map { "Last updated \($0)" },
            placeholder: "Start typing...",
            maxCharacters: SATWorkspaceFileRules.maxWriteCharacters,
            monospace: !SATWorkspaceFileRules.isMarkdownPath(entry.path),
            supportsMarkdownPreview: SATWorkspaceFileRules.isMarkdownPath(entry.path),
            readOnly: !isEditable,
            lastUpdated: entry.updatedAt,
            managedNote: readOnlyNote
        )
    }

    private var readOnlyNote: String? {
        if isEditable { return nil }
        if SATWorkspaceFileRules.isUnreadablePlaceholder(content) {
            return "Binary files cannot be edited on device. Use Mission Control on the web for uploads and binary assets."
        }
        if !SATWorkspaceFileRules.isEditableTextPath(entry.path) {
            return "This file type is view-only on mobile. Text-based agent files (.md, .json, .ts, and similar) can be edited here."
        }
        if canWrite != true {
            return "You have read-only access to this file."
        }
        return nil
    }

    var body: some View {
        Group {
            if let previewKind {
                previewSheet(kind: previewKind)
            } else if loading {
                NavigationStack {
                    ZStack {
                        SATBackground()
                        ProgressView("Loading file...")
                    }
                    .navigationTitle(entry.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { dismiss() }
                        }
                    }
                }
                .presentationDragIndicator(.visible)
            } else {
                SATDocumentEditorSheet(
                    config: editorConfig,
                    text: $draft,
                    baseline: baseline,
                    isSaving: saving,
                    saveError: saveError,
                    saveSuccess: saveSuccess,
                    onSave: { Task { await saveFile() } }
                )
            }
        }
        .onAppear { syncDraftFromContent() }
        .onChange(of: content) { _, _ in syncDraftFromContent() }
        .onChange(of: loading) { _, isLoading in
            if !isLoading { syncDraftFromContent() }
        }
    }

    @ViewBuilder
    private func previewSheet(kind: AgentFilePreviewKind) -> some View {
        NavigationStack {
            ZStack {
                SATBackground()
                switch kind {
                case .rasterImage:
                    AgentRawImagePreview(agentId: agentId, entry: entry)
                        .padding(16)
                case .svg:
                    AgentSVGPreview(agentId: agentId, entry: entry)
                        .padding(16)
                case .browser:
                    if !session.isShowingCachedWorkspace, let url = rawURL {
                        SATAuthenticatedWebView(
                            url: url,
                            accessToken: session.tenantToken,
                            credentialOrigin: session.tenantBaseURL
                        )
                    } else {
                        SATEmptyState(icon: "doc.viewfinder", title: "Preview unavailable", message: "Could not build a preview URL for this file.")
                    }
                }
            }
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var rawURL: URL? {
        guard let base = session.tenantBaseURL else { return nil }
        var components = URLComponents(
            url: base
                .appendingPathComponent("api")
                .appendingPathComponent("fs")
                .appendingPathComponent(agentId),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "op", value: "raw"),
            URLQueryItem(name: "p", value: entry.path),
        ]
        return components?.url
    }

    private func syncDraftFromContent() {
        guard !loading else { return }
        guard draft.isEmpty, baseline.isEmpty else {
            if draft == baseline {
                draft = content
                baseline = content
            }
            return
        }
        draft = content
        baseline = content
    }

    @MainActor
    private func saveFile() async {
        saving = true
        saveError = nil
        saveSuccess = nil
        defer { saving = false }

        if session.usePreviewData {
            baseline = draft
            saveSuccess = "Saved (preview mode)."
            SATHaptics.success()
            onSaved()
            dismiss()
            return
        }

        guard let api = session.makeTenantAPI() else {
            saveError = "Workspace not connected"
            return
        }

        do {
            try await api.writeAgentFile(agentId: agentId, path: entry.path, content: draft)
            baseline = draft
            saveSuccess = "Saved."
            SATHaptics.success()
            onSaved()
            dismiss()
        } catch {
            saveError = UserFacingError.message(for: error)
        }
    }
}
