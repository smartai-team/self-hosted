import SwiftUI
#if targetEnvironment(macCatalyst)
import Charts
#endif

struct DashboardLaunchBriefView: View {
    @Environment(\.satTheme) private var theme
    #if targetEnvironment(macCatalyst)
    @State private var teamExpanded = true
    #endif
    let model: DashboardViewModel
    var workspaceName: String?
    var landingPageURL: URL?
    var onChatMain: () -> Void
    var onOpenLanding: (URL) -> Void
    var onBrowseArtifacts: () -> Void
    var onOpenTasks: () -> Void
    var onOpenAgents: () -> Void
    var onOpenTask: (String) -> Void
    var onChatAgent: (String) -> Void
    var onOpenAgent: (String) -> Void
    var onPingAgent: (String) -> Void
    var onOpenArtifact: (DashboardBriefArtifact) -> Void

    private var workstream: OnboardingWorkstreamState? { model.workstream }
    private var workstreamIsLive: Bool { workstream?.isRunning == true }
    private var setupInProgress: Bool { DashboardLogic.setupInProgress(workstream) }
    private var showWelcomePlanSteps: Bool { setupInProgress }
    private var workstreamProgress: Int { DashboardLogic.workstreamProgress(workstream) }
    private var activeStep: OnboardingWorkstreamStep? { DashboardLogic.activeWorkstreamStep(workstream) }
    private var finishedSteps: Int { workstream?.steps?.filter { $0.status == "done" }.count ?? 0 }
    private var totalSteps: Int { workstream?.steps?.count ?? 0 }
    private var welcomeComplete: Bool { DashboardLogic.welcomePlanComplete(workstream) }
    private var workstreamNeedsFinish: Bool { DashboardLogic.workstreamNeedsFinish(workstream) }

    private var activeAgentId: String {
        if let step = activeStep {
            return DashboardLogic.onboardingAgentForStep(step.id)
        }
        return welcomeComplete ? "operator" : "main"
    }

    private var theaterAgents: [DashboardTheaterAgent] {
        DashboardLogic.theaterAgents(
            liveAgents: model.agents,
            workstream: workstream,
            activeAgentId: activeAgentId
        )
    }

    @Environment(AppSession.self) private var session
    @State private var selected: Bucket?
    @State private var attentionID: String?
    @State private var creating = false
    @State private var pendingTask: String?

    private enum Bucket: String, CaseIterable, Identifiable {
        case queued = "Queued", working = "In progress", review = "Awaiting review", blocked = "Blocked"
        var id: String { rawValue }
        var columns: [SATDisplayColumn] {
            switch self {
            case .queued: [.to_do]
            case .working: [.in_progress]
            case .review: [.review, .needs_approval]
            case .blocked: [.blocked]
            }
        }
        func tint(_ p: SATThemePalette) -> Color {
            switch self {
            case .queued: p.primary
            case .working: p.success
            case .review: .orange
            case .blocked: p.danger
            }
        }
    }

    private var open: [TaskItem] { model.tasks.filter { $0.status != "done" && $0.status != "cancelled" } }
    private func due(_ task: TaskItem) -> Date {
        task.dueAt.flatMap { SATDateFormat.parseISO($0) } ?? .distantFuture
    }

    private var recentOpen: [TaskItem] { DashboardLogic.recentOpenTasks(model.tasks) }
    private var recentDone: [TaskItem] { DashboardLogic.recentDoneTasks(model.tasks) }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 24) {
            if let error = workstream?.error, !error.isEmpty {
                Text("Setup needs attention").font(.headline)
                Text(error).foregroundStyle(p.textMuted)
            } else if setupInProgress {
                Text(activeStep?.title ?? "Setting up your team").font(.headline)
                SATLaunchProgressBar(progress: workstreamProgress, isLive: workstreamIsLive, palette: p)
            } else if model.loadingTasks || model.loadingWorkstream {
                ProgressView()
            } else if model.tasks.isEmpty {
                if let error = model.error {
                    Text(error).foregroundStyle(p.textMuted)
                } else {
                    Text("Give your team a first task").font(.title2.bold())
                    SATButton(title: "Create a task", systemImage: "plus") { creating = true }
                }
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { clock in
                    overview(p, now: clock.date)
                }
            }
            #if targetEnvironment(macCatalyst)
            if model.canShowTokenChart, !setupInProgress, let series = model.analytics?.series {
                DailyTokenChart(series: series, range: model.dateRange)
            }
            #endif
            #if targetEnvironment(macCatalyst)
            DisclosureGroup("Your team · \(theaterAgents.count)", isExpanded: $teamExpanded) {
                agentPresenceSection(palette: p)
            }
            #else
            DisclosureGroup("Your team · \(theaterAgents.count)") {
                agentPresenceSection(palette: p)
            }
            #endif
            if !model.tasks.isEmpty || setupInProgress {
                DisclosureGroup(setupInProgress ? "Setup details" : "Recent tasks") {
                    tasksGrid(palette: p)
                }
            }
            if !model.dashboardArtifacts.isEmpty { artifactsSection(palette: p) }
        }
        .foregroundStyle(p.text)
        .padding(18)
        .sheet(isPresented: $creating) {
            TaskFormSheet(mode: .create(), agents: model.agents) { _ in
                Task { await model.refresh(session: session) }
            }
        }
        .sheet(item: $selected, onDismiss: {
            if let id = pendingTask { pendingTask = nil; onOpenTask(id) }
        }) { bucket in
            NavigationStack {
                List {
                    ForEach(bucket.columns) { column in
                        let tasks = open.filter { SATDisplayColumn.column(forStatus: $0.status) == column }
                            .sorted { ($0.priority ?? "p2", due($0)) < ($1.priority ?? "p2", due($1)) }
                        if !tasks.isEmpty {
                            Section(column.label) {
                                ForEach(tasks) { task in
                                    DashboardTaskRow(task: task, isDone: false) {
                                        pendingTask = task.id
                                        selected = nil
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle(bucket.rawValue)
                .toolbar { Button("Close") { selected = nil } }
            }
        }
    }

    @ViewBuilder
    private func overview(_ p: SATThemePalette, now: Date) -> some View {
        let tasks = open
        let urgent = tasks.filter { $0.status == "blocked" || $0.status == "needs_approval" || due($0) < now }
            .sorted { due($0) < due($1) }
        let weekly = DashboardLogic.weeklyCompletions(model.tasks, now: now)
        let buckets = Bucket.allCases.filter { bucket in
            tasks.contains { bucket.columns.contains(SATDisplayColumn.column(forStatus: $0.status)) }
        }
        VStack(alignment: .leading, spacing: 20) {
            if !urgent.isEmpty { attention(urgent, now: now, palette: p) }
            #if targetEnvironment(macCatalyst)
            if urgent.isEmpty {
                let active = tasks.filter { $0.status == "in_progress" }
                let current = active.max { ($0.assigneeIds?.count ?? 0) < ($1.assigneeIds?.count ?? 0) }
                let members = theaterAgents.filter { current?.assigneeIds?.contains($0.id) == true }
                VStack(alignment: .leading, spacing: 14) {
                    Text("Happening now").font(.headline)
                    if let current {
                        Button { onOpenTask(current.id) } label: {
                            HStack(spacing: 14) {
                                HStack(spacing: -8) {
                                    ForEach(Array(members.prefix(3))) { member in
                                        Text(String(member.role.prefix(1)).uppercased()).bold()
                                            .frame(width: 44, height: 44).background(p.success.opacity(0.3), in: Circle())
                                    }
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(members.isEmpty ? "In progress" : members.map(\.role).joined(separator: " + ")).font(.subheadline)
                                    Text(current.title).font(.title2.bold())
                                }
                                Spacer()
                                Image(systemName: "arrow.right")
                            }
                        }.buttonStyle(.plain)
                    } else {
                        Label("No tasks in progress", systemImage: "checkmark.circle")
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.success.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
            }
            #endif
            HStack {
                Text(tasks.count.formatted()).font(.largeTitle.bold()).monospacedDigit()
                Text("Open tasks").font(.headline)
                Spacer()
                Button("View tasks", action: onOpenTasks).font(.subheadline)
            }
            if !tasks.isEmpty {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(buckets) { bucket in
                            let count = tasks.filter { bucket.columns.contains(SATDisplayColumn.column(forStatus: $0.status)) }.count
                            Button { selected = bucket } label: {
                                Rectangle().fill(bucket.tint(p)).frame(height: 8)
                                    .frame(width: proxy.size.width * CGFloat(count) / CGFloat(tasks.count), height: 32)
                                    .contentShape(Rectangle())
                            }.accessibilityLabel("\(bucket.rawValue), \(count)")
                        }
                    }
                }.frame(height: 32)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), alignment: .leading)]) {
                    ForEach(buckets) { bucket in
                        let count = tasks.filter { bucket.columns.contains(SATDisplayColumn.column(forStatus: $0.status)) }.count
                        Button { selected = bucket } label: {
                            HStack(spacing: 5) {
                                Circle().fill(bucket.tint(p)).frame(width: 8, height: 8)
                                Text(bucket.rawValue)
                                Text(count.formatted()).bold()
                            }.font(.caption).frame(minHeight: 40)
                        }
                    }
                }
            }
            HStack {
                Text(weekly.current.formatted()).font(.title.bold())
                VStack(alignment: .leading) {
                    Text("Completed tasks").font(.headline)
                    Text("Last 7 days").font(.caption)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text(weekly.previous.formatted()).bold()
                    Text("Last week").font(.caption)
                }.foregroundStyle(p.textMuted)
            }.padding().background(p.surfaceMuted, in: RoundedRectangle(cornerRadius: 14))
            if weekly.estimated > 0 { Text("\(weekly.estimated) estimated from last update").font(.caption) }
            if weekly.missing > 0 { Text("\(weekly.missing) without a valid date excluded").font(.caption) }
        }.buttonStyle(.plain)
    }

    private func attention(_ tasks: [TaskItem], now: Date, palette p: SATThemePalette) -> some View {
        let index = tasks.firstIndex { $0.id == attentionID } ?? 0
        let task = tasks[index]
        let approval = task.status == "needs_approval"
        let reasons = [approval ? "Approval" : nil, task.status == "blocked" ? "Blocked" : nil, due(task) < now ? "Overdue" : nil]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Needs your attention").font(.headline)
                Spacer()
                if tasks.count > 1 {
                    Text("\(index + 1) of \(tasks.count)").font(.caption)
                    ForEach([-1, 1], id: \.self) { step in
                        Button { attentionID = tasks[(index + tasks.count + step) % tasks.count].id } label: {
                            Image(systemName: step < 0 ? "chevron.left" : "chevron.right").frame(width: 36, height: 44)
                        }.accessibilityLabel(step < 0 ? "Previous task" : "Next task")
                    }
                }
            }
            Text(reasons.compactMap { $0 }.joined(separator: " · ")).font(.caption.bold()).foregroundStyle(p.danger)
            Text(task.title).font(.title3.bold())
            if due(task) != .distantFuture { Text("Due \(due(task).formatted())").font(.caption) }
            Button(approval ? "Review request" : "Open task") { onOpenTask(task.id) }.buttonStyle(.borderedProminent)
        }.padding().background(p.surfaceMuted, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func agentPresenceSection(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.loadingAgents {
                ProgressView().tint(p.primary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(theaterAgents) { agent in
                            DashboardAgentTheaterCard(
                                agent: agent,
                                isPinging: model.pingingAgentIds.contains(agent.id),
                                onOpen: { onOpenAgent(agent.id) },
                                onChat: { onChatAgent(agent.id) },
                                onPing: { onPingAgent(agent.id) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private func tasksGrid(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            taskColumn(
                title: showWelcomePlanSteps
                    ? (workstreamIsLive ? (activeStep?.title ?? "Agents are working") : (workstreamNeedsFinish ? "Finishing welcome plan" : "Welcome plan"))
                    : "Task board",
                subtitle: welcomePlanSubtitle,
                trailing: showWelcomePlanSteps && workstreamIsLive ? "Working…" : nil,
                emptyMessage: openTasksEmptyMessage,
                tasks: recentOpen,
                loading: model.loadingTasks || (model.loadingWorkstream && workstream == nil),
                isDoneColumn: false
            )

            taskColumn(
                title: "Completed tasks",
                subtitle: nil,
                trailing: "View all",
                emptyMessage: nil,
                tasks: recentDone,
                loading: model.loadingTasks,
                isDoneColumn: true,
                onTrailing: onOpenTasks
            )
        }
    }

    private var welcomePlanSubtitle: String? {
        guard showWelcomePlanSteps else { return nil }
        if workstreamIsLive || workstreamNeedsFinish {
            let suffix = workstreamNeedsFinish && !workstreamIsLive ? " Resuming automatically…" : ""
            return "\(finishedSteps) of \(totalSteps > 0 ? totalSteps : 5) setup tasks in progress.\(suffix)"
        }
        return "The welcome plan creates tasks, researches context, and publishes your first landing page."
    }

    private var openTasksEmptyMessage: String {
        if showWelcomePlanSteps && workstreamIsLive {
            return "Your team is setting things up — finished work will show in Completed tasks."
        }
        return "No active tasks right now. Chat with your main agent or create one in Tasks."
    }

    @ViewBuilder
    private func taskColumn(
        title: String,
        subtitle: String?,
        trailing: String?,
        emptyMessage: String?,
        tasks: [TaskItem],
        loading: Bool,
        isDoneColumn: Bool,
        onTrailing: (() -> Void)? = nil
    ) -> some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(p.textMuted.opacity(0.85))
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(p.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if let trailing {
                    Button(trailing) {
                        onTrailing?()
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isDoneColumn ? p.textMuted : p.primaryStrong)
                }
            }

            if loading {
                ProgressView().tint(p.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else if tasks.isEmpty {
                if isDoneColumn {
                    doneEmptyState(palette: p)
                } else if let emptyMessage {
                    Text(emptyMessage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                        .padding(.vertical, 8)
                }
            } else {
                VStack(spacing: 4) {
                    ForEach(tasks) { task in
                        DashboardTaskRow(
                            task: task,
                            isDone: isDoneColumn,
                            isPulsing: !isDoneColumn && model.isTaskPulsing(task),
                            justCompleted: isDoneColumn && model.justCompletedTaskIds.contains(task.id)
                        ) {
                            onOpenTask(task.id)
                        }
                    }
                }
            }

            if let err = workstream?.error, !isDoneColumn, !(err.isEmpty) {
                Text(err)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.danger)
            }
        }
    }

    @ViewBuilder
    private func doneEmptyState(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing finished yet.")
                .font(.subheadline.weight(.black))
                .foregroundStyle(p.text)
            Text("Tap below — your team will pick up.")
                .font(.caption)
                .foregroundStyle(p.textMuted)
            SATButton(
                title: model.pingingAgentIds.contains(theaterAgents.first?.id ?? "main") ? "On it…" : "Get them going",
                systemImage: "waveform.path",
                kind: .accent,
                isLoading: model.pingingAgentIds.contains(theaterAgents.first?.id ?? "main")
            ) {
                onPingAgent(theaterAgents.first?.id ?? "main")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.primarySoft.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(p.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
        )
    }

    @ViewBuilder
    private func artifactsSection(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ARTIFACTS")
                        .font(.caption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(p.textMuted.opacity(0.85))
                    Text(model.dashboardArtifacts.isEmpty
                        ? "Shipped work from your team"
                        : "\(model.dashboardArtifacts.count) recent deliverable\(model.dashboardArtifacts.count == 1 ? "" : "s")")
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                }
                Spacer()
                Button("View all", action: onBrowseArtifacts)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.textMuted)
            }

            if model.loadingCommandCenter || (model.loadingWorkstream && workstream == nil) {
                ProgressView().tint(p.primary)
            } else if model.dashboardArtifacts.isEmpty {
                VStack(spacing: 10) {
                    Text("No artifacts yet")
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(p.text)
                    Text("Your team will publish pages, reports, and deliverables here.")
                        .font(.caption)
                        .foregroundStyle(p.textMuted)
                        .multilineTextAlignment(.center)
                    SATButton(title: "Chat with main agent", systemImage: "bubble.left.and.bubble.right.fill", action: onChatMain)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(p.surfaceMuted.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                        .stroke(p.border.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(model.dashboardArtifacts) { artifact in
                            DashboardArtifactCard(artifact: artifact) {
                                onOpenArtifact(artifact)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Subcomponents

private struct SATLaunchProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: Int
    let isLive: Bool
    let palette: SATThemePalette
    @State private var beamPhase = false

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(palette.text.opacity(0.06))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [palette.primary, palette.primaryStrong],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(12, geo.size.width * CGFloat(progress) / 100))
                        .shadow(color: palette.primary.opacity(0.45), radius: 10)
                    if isLive, !reduceMotion {
                        Capsule()
                            .fill(palette.primary.opacity(beamPhase ? 0.55 : 0.15))
                            .frame(width: geo.size.width * (beamPhase ? 1 : 0.35))
                            .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: beamPhase)
                    }
                }
            }
            .frame(height: 8)
            .padding(4)
            .background(palette.surfaceMuted.opacity(0.7))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(palette.border.opacity(0.5), lineWidth: 1))
        }
        .onAppear {
            if !reduceMotion { beamPhase = true }
        }
    }
}

private struct SATTypingDots: View {
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.35)) { context in
            let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                        .opacity(phase == index ? 1 : 0.35)
                        .offset(y: phase == index ? -2 : 0)
                }
            }
        }
    }
}

private struct DashboardAgentTheaterCard: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let agent: DashboardTheaterAgent
    let isPinging: Bool
    var onOpen: () -> Void
    var onChat: () -> Void
    var onPing: () -> Void

    var body: some View {
        let p = theme.palette
        let active = agent.active || isPinging
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    SATAgentAvatar(agentId: agent.id, size: .large)
                    Text(agent.role).font(.subheadline.bold()).foregroundStyle(p.text).lineLimit(1)
                }
                .frame(width: 148, alignment: .leading)
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                iconAction(systemName: "waveform.path", label: "Pulse", disabled: isPinging, action: onPing)
                iconAction(systemName: "bubble.left.fill", label: "Chat", disabled: false, action: onChat)
            }
            .padding(.top, 12)
        }
        .padding(12)
        .background(active ? p.primarySoft.opacity(0.55) : p.surface.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(active ? p.primary.opacity(0.35) : p.border.opacity(0.65), lineWidth: active ? 1.5 : 1)
        }
        .overlay {
            if active {
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(
                        AngularGradient(
                            colors: [p.primary, p.success, p.primaryStrong, p.primary],
                            center: .center
                        ),
                        lineWidth: 2
                    )
                    .opacity(isPinging ? 1 : 0.65)
                    .modifier(ConditionalPulse(enabled: !reduceMotion))
            }
        }
    }

    private struct ConditionalPulse: ViewModifier {
        let enabled: Bool
        func body(content: Content) -> some View {
            if enabled {
                content.satPulse()
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private func iconAction(systemName: String, label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        let p = theme.palette
        Button(action: action) {
            Image(systemName: systemName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(p.primaryStrong)
                .frame(width: 34, height: 34)
                .background(p.surfaceMuted.opacity(0.75))
                .clipShape(Circle())
        }
        .buttonStyle(SATPressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(label)
    }
}

private struct DashboardTaskRow: View {
    @Environment(\.satTheme) private var theme
    let task: TaskItem
    let isDone: Bool
    var isPulsing: Bool = false
    var justCompleted: Bool = false
    var action: () -> Void

    var body: some View {
        let p = theme.palette
        let column = SATDisplayColumn.column(forStatus: task.status)
        Button(action: action) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isDone ? p.success.opacity(justCompleted ? 0.28 : 0.15) : p.primarySoft.opacity(0.65))
                    .frame(width: 34, height: 34)
                    .overlay {
                        #if targetEnvironment(macCatalyst)
                        let review = task.status == "review" || task.status == "needs_approval"
                        let blocked = task.status == "blocked"
                        let icon = isDone ? "checkmark" : blocked ? "minus.octagon" : review ? "eye" : task.status == "in_progress" ? "waveform.path.ecg" : "list.bullet"
                        Image(systemName: icon)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(isDone ? p.success : blocked ? p.danger : review ? Color.orange : p.primaryStrong)
                            .accessibilityHidden(true)
                        #else
                        Image(systemName: isDone ? "checkmark" : "circle.dashed")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isDone ? p.success : p.primaryStrong)
                        #endif
                    }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(task.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if justCompleted {
                            Text("Done!")
                                .font(.caption2.weight(.black))
                                .foregroundStyle(p.success)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(p.success.opacity(0.15))
                                .clipShape(Capsule())
                        } else if isPulsing {
                            Text("Working…")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(p.primaryStrong)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(p.primarySoft.opacity(0.8))
                                .clipShape(Capsule())
                        }
                    }
                    HStack(spacing: 6) {
                        SATStatusPill(column: column)
                        if isDone, let when = SATRelativeTime.string(fromISO: task.updatedAt) {
                            Text(justCompleted ? "Just finished" : "Finished \(when)")
                                .font(.caption2)
                                .foregroundStyle(p.textMuted)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.textMuted.opacity(0.6))
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(justCompleted ? p.success.opacity(0.08) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(SATMotion.spring, value: justCompleted)
    }
}

private struct DashboardArtifactCard: View {
    @Environment(\.satTheme) private var theme
    let artifact: DashboardBriefArtifact
    var action: () -> Void

    var body: some View {
        let p = theme.palette
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [p.primarySoft.opacity(0.9), p.surfaceMuted],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(height: 120)
                    LinearGradient(
                        colors: [p.primary, p.primaryStrong, Color(hex: "#22d3ee")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: 4)
                    .frame(maxHeight: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: iconForKind(artifact.kind))
                            .font(.title2)
                            .foregroundStyle(p.primaryStrong)
                        Text(artifact.kind?.capitalized ?? "Artifact")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(p.textMuted)
                    }
                    .padding(14)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(artifact.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(artifact.kind ?? "artifact")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(p.primarySoft.opacity(0.75))
                            .foregroundStyle(p.primaryStrong)
                            .clipShape(Capsule())
                        if artifact.isPublic {
                            Text("Public")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(p.primary.opacity(0.12))
                                .foregroundStyle(p.primaryStrong)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(12)
            }
            .frame(width: 210)
            .background(p.surface.opacity(0.96))
            .clipShape(RoundedRectangle(cornerRadius: SATRadius.card + 2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card + 2, style: .continuous)
                    .stroke(p.border.opacity(0.55), lineWidth: 1)
            )
        }
        .buttonStyle(SATPressStyle())
    }

    private func iconForKind(_ kind: String?) -> String {
        switch kind?.lowercased() {
        case "site", "landing_page": "globe"
        case "doc", "report": "doc.text"
        case "demo": "play.rectangle"
        default: "square.stack.3d.up"
        }
    }
}

#if targetEnvironment(macCatalyst)
private struct DailyTokenChart: View {
    @State private var expanded = true
    let series: [AnalyticsSeriesDay]
    let range: DashboardDateRange
    @State private var selected: Date?

    private struct Point: Identifiable {
        let id: Date
        let count: Int
    }

    var body: some View {
        var calendar: Calendar {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            return utc
        }
        let end = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: 1 - (Int(range.rawValue.dropLast()) ?? 7), to: end)!
        let points = series.compactMap { row -> Point? in
            guard let key = row.day, let count = row.tokens, count > 0,
                  let date = ISO8601DateFormatter().date(from: key + "T00:00:00Z"),
                  date >= start, date <= end else { return nil }
            return Point(id: date, count: count)
        }
        if !points.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                Chart(points) { point in
                    BarMark(x: .value("Day", point.id, unit: .day), y: .value("Tokens", point.count))
                        .cornerRadius(3)
                }
                .chartXScale(domain: start...end.addingTimeInterval(86400))
                .chartXSelection(value: $selected)
                .frame(height: 100)
            } label: {
                HStack {
                    Label("Tokens per day", systemImage: "chart.bar.fill").font(.headline)
                    Spacer()
                    if let selected, let point = points.first(where: { calendar.isDate($0.id, inSameDayAs: selected) }) {
                        Text(point.id, format: .dateTime.month().day())
                        Text(point.count.formatted())
                    } else {
                        Text(points.map(\.count).reduce(0, +).formatted() + " reported · UTC")
                    }
                }
            }
            .environment(\.timeZone, calendar.timeZone)
        }
    }
}
#endif
