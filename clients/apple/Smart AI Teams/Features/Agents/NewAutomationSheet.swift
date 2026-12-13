import SwiftUI

struct NewAutomationSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(SATSubscriptionStore.self) private var subscriptionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let agents: [AgentSummary]
    var onBack: (() -> Void)?
    var onCreated: (CronJobItem) -> Void

    @State private var draft: SATAutomationWizardDraft
    @State private var existingJobs: [CronJobItem] = []
    @State private var systemTimezone = ""
    @State private var timezoneError = false
    @State private var paidPlanAutomation = false
    @State private var planLoading = true
    @State private var accessCheckFailed = false
    @State private var working = false
    @State private var error: String?
    @State private var creationScope: SATAutomationWorkspaceScope?
    @State private var request = UUID()
    @State private var timezoneRequest = UUID()
    @State private var modelCatalog = SATAutomationModels()
    @State private var showPulseInfo = false
    @State private var submission = SATCronDraftSubmission()
    @FocusState private var focusedField: Input?
    @AccessibilityFocusState private var headingFocused: Bool
    private enum Input { case work, name, cron, notes }

    init(agents: [AgentSummary], initialSection: SATAutomationSection? = nil, initialTemplate: SATAutomationTemplate? = nil,
         initialAgentID: String? = nil, onBack: (() -> Void)? = nil, onCreated: @escaping (CronJobItem) -> Void) {
        self.agents = agents; self.onBack = onBack; self.onCreated = onCreated
        let active = agents.filter { $0.disabled != true }
        let defaultAgent = active.first { $0.id == "main" }?.id ?? active.first?.id ?? "main"
        _draft = State(initialValue: .init(section: initialSection ?? .pulses, agentID: defaultAgent,
            lockedAgentID: initialAgentID, template: initialTemplate))
    }
    private var isPulse: Bool { draft.section == .pulses }
    private var activeAgents: [AgentSummary] { agents.filter { $0.disabled != true } }
    private var currentScope: Bool { creationScope == SATAutomationWorkspaceScope(session: session) && !Task.isCancelled }
    private var title: String { isPulse ? "New pulse" : "New scheduled job" }
    private var allowedPlan: Bool { paidPlanAutomation || (isPulse && draft.intervalID == SATAutomationCatalog.manualIntervalID) }
    private var canAdvance: Bool {
        !working && currentScope && !planLoading && !accessCheckFailed && (allowedPlan || (isPulse && draft.step == .agent))
            && (submission.hasStarted || draft.canAdvance(agents: agents, systemTimezone: systemTimezone))
    }
    private var identity: (name: String, jobID: String) {
        if let pending = submission.drafts?.first { return (pending.name, pending.jobId) }
        if isPulse { return SATAutomationCatalog.nextPulseIdentity(agentID: draft.agentID, existing: existingJobs, reserveWeekend: draft.weekendExpression != nil) }
        return (draft.name, SATAutomationCatalog.availableCronID(agentID: draft.agentID, name: draft.name, existing: existingJobs))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    wizardHeader
                    if let error { Text(error).font(.satCaption).foregroundStyle(theme.palette.danger).fixedSize(horizontal: false, vertical: true) }
                    if accessCheckFailed { Button("Retry access check") { Task { await bootstrap() } } }
                    if planLoading { ProgressView("Checking automation access…") }
                    if !planLoading, !accessCheckFailed, !allowedPlan {
                        Text("Scheduled jobs require an eligible plan.").font(.satBody)
                        Button("View plans") { subscriptionStore.present(.automationUnlock) }
                    }
                    if draft.lockedAgentID != nil, !draft.validAgent(in: agents) {
                        Text("This agent is unavailable. Close and refresh Agents before creating a pulse.")
                            .font(.satCaption).foregroundStyle(theme.palette.danger)
                    }
                    stepContent
                }
                .padding(16)
                .disabled(working || submission.hasStarted)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { SATBackground() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text(title).font(.satHeadline)
                        if isPulse {
                            Button { showPulseInfo = true } label: { Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44) }
                                .accessibilityLabel("About pulses")
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(submission.hasStarted ? "Close" : draft.step == draft.steps.first ? (onBack == nil ? "Cancel" : "Back") : "Back") {
                        focusedField = nil
                        if submission.hasStarted { dismiss() }
                        else if draft.step != draft.steps.first { draft.back() }
                        else if let onBack { onBack() } else { dismiss() }
                    }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "Creating…" : submission.hasStarted ? "Complete setup" : draft.isFinal ? "Create" : "Next") {
                        focusedField = nil
                        if draft.isFinal || submission.hasStarted { Task { await create() } }
                        else { draft.forward() }
                    }.disabled(!canAdvance)
                }
            }
            .satPopupAlert(isPresented: $showPulseInfo, title: "About pulses",
                message: "Pulses wake a teammate to check the task board and work on their assigned tasks. Choose how often they run, or use manual pings.",
                actions: [.init(title: "Done", role: .cancel, handler: {})])
            .interactiveDismissDisabled(working)
            .task { await bootstrap(); await loadModels() }
            .task(id: draft.step) {
                await Task.yield()
                headingFocused = true
                focusedField = draft.step == .work ? .work : draft.step == .name ? .name : nil
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await bootstrap(); if modelCatalog.error != nil { await loadModels() } } }
            }
            .onChange(of: SATAutomationWorkspaceScope(session: session)) { _, scope in if creationScope != nil, scope != creationScope { dismiss() } }
        }
    }
    private var wizardHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Array(draft.steps.enumerated()), id: \.offset) { index, _ in
                    Capsule().fill(index < draft.number ? theme.palette.primary : theme.palette.border.opacity(0.55)).frame(height: 5)
                }
            }.accessibilityHidden(true)
            Text("Step \(draft.number) of \(draft.steps.count) · \(draft.step.rawValue)")
                .font(.satCaption).foregroundStyle(theme.palette.textMuted)
            Text(draft.question).font(.satTitle3.weight(.semibold)).foregroundStyle(theme.palette.text)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityFocused($headingFocused)
        }
    }
    @ViewBuilder private var stepContent: some View {
        switch draft.step {
        case .work:
            field("Instructions") {
                TextField("Summarize open deals and flag risks…", text: $draft.instructions, axis: .vertical)
                    .lineLimit(4...10).focused($focusedField, equals: .work).accessibilityLabel("Instructions")
            }
        case .agent:
            if activeAgents.isEmpty { Text("No active agents available. Close and refresh Agents.").font(.satBody) }
            SATPopupSelectField(placeholder: "Choose agent", items: activeAgents.map {
                .init(id: $0.id, title: $0.displayName, subtitle: "@" + $0.id, agent: $0)
            }, selection: $draft.agentID, searchable: true, searchPlaceholder: "Search agents…")
                .accessibilityLabel("Which agent should run this?")
        case .when:
            cadenceStep
        case .name:
            field("Job name") {
                TextField("Weekly pipeline review", text: $draft.name).focused($focusedField, equals: .name)
                    .submitLabel(.done).accessibilityLabel("Job name")
            }
        }
    }
    private var cadenceOptions: [SATPopupMenuItem] {
        if isPulse {
            var options = SATAutomationCatalog.pulseIntervals(forPaidPlan: paidPlanAutomation).map { SATPopupMenuItem(id: $0.id, title: $0.label) }
            if paidPlanAutomation { options.append(.init(id: SATAutomationCatalog.customScheduleID, title: "Custom schedule…")) }
            return options
        }
        return SATAutomationCatalog.cronPresets.map { .init(id: $0.id, title: $0.label) }
    }
    private var cadenceStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            SATPopupSelectField(placeholder: "Choose rhythm", items: cadenceOptions, selection: $draft.intervalID,
                searchable: true, searchPlaceholder: "Search rhythms…")
                .accessibilityLabel("Schedule")
            if draft.intervalID == SATAutomationCatalog.customScheduleID {
                field("Custom schedule") {
                    TextField("0 9 * * 1-5", text: $draft.customExpression)
                        .font(.system(.body, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focusedField, equals: .cron).accessibilityLabel("Custom five-field cron schedule")
                }
            }
            if draft.enabled && timezoneError && draft.resolvedTimezone(system: systemTimezone).isEmpty && draft.intervalID != SATAutomationCatalog.manualIntervalID {
                Text("Next run: unavailable. Retry the workspace timezone or choose one in Advanced settings.")
                    .font(.satCaption).foregroundStyle(theme.palette.danger)
                Button("Retry timezone") { Task { await loadTimezone() } }
            } else {
                SATCronNextRunHint(intervalID: draft.intervalID, expression: draft.expression,
                    timezone: draft.resolvedTimezone(system: systemTimezone), enabled: draft.enabled)
            }
            DisclosureGroup("Advanced settings", isExpanded: $draft.advancedExpanded) {
                VStack(alignment: .leading, spacing: 18) {
                    SATPopupSelectField(label: "Timezone", placeholder: "Workspace/system timezone",
                        items: [.init(id: "", title: systemTimezone.isEmpty ? "Workspace/system timezone" : "Workspace/system · " + systemTimezone)]
                            + TimeZone.knownTimeZoneIdentifiers.map { .init(id: $0, title: $0) },
                        selection: $draft.timezoneOverride, searchable: true, searchPlaceholder: "Search timezones…")
                    if timezoneError { Button("Retry workspace timezone") { Task { await loadTimezone() } } }
                    Toggle(isPulse ? "Pulse is on" : "Automation is on", isOn: $draft.enabled)
                    SATPopupSelectField(label: "Model", placeholder: "Agent default",
                        items: [.init(id: "__agent_default__", title: "Agent default"), .init(id: "__system_default__", title: "System default")]
                            + modelCatalog.models.map { .init(id: $0, title: $0) }, selection: $draft.model, searchable: true, searchPlaceholder: "Search models…")
                    if modelCatalog.loading { ProgressView("Loading models…").font(.satCaption) }
                    if let error = modelCatalog.error {
                        Text(error).font(.satCaption).foregroundStyle(theme.palette.textMuted).fixedSize(horizontal: false, vertical: true)
                        Button("Retry model list") { Task { await loadModels() } }.disabled(modelCatalog.loading)
                    }
                    if isPulse {
                        field("Extra instructions") {
                            TextField("Prioritize overdue tasks…", text: $draft.extraInstructions, axis: .vertical)
                                .lineLimit(3...8).focused($focusedField, equals: .notes).accessibilityLabel("Extra instructions")
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Job details").font(.satHeadline)
                        Text(identity.name).font(.satBody).textSelection(.enabled)
                        Text(identity.jobID).font(.satCaption).textSelection(.enabled)
                    }.accessibilityElement(children: .combine)
                }.padding(.top, 14)
            }.tint(theme.palette.primaryStrong)
        }
    }
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.satCaption.weight(.semibold)).foregroundStyle(theme.palette.text)
            content().padding(12).background(theme.palette.surface.opacity(0.94))
                .clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.palette.border.opacity(0.35)))
        }
    }
    @MainActor private func bootstrap() async {
        if creationScope == nil { creationScope = SATAutomationWorkspaceScope(session: session) }
        guard currentScope, !submission.hasStarted else { return }
        let load = UUID(); request = load; planLoading = true; accessCheckFailed = false
        defer { if request == load { planLoading = false } }
        if session.usePreviewData {
            paidPlanAutomation = true; existingJobs = PreviewData.cronJobs; systemTimezone = "America/Phoenix"; return
        }
        guard let api = session.makeTenantAPI() else { accessCheckFailed = true; error = "Workspace not connected"; return }
        async let setting: Void = loadTimezone()
        do {
            let response = try await api.fetchCronJobs()
            guard currentScope, request == load else { return }
            guard response.ok, let paid = response.paidPlanAutomation else { throw APIError.decode }
            existingJobs = response.jobs; paidPlanAutomation = paid; error = nil
        } catch {
            guard currentScope, request == load else { return }
            accessCheckFailed = true; self.error = "Couldn’t check automation access. Please retry."
        }
        await setting
    }
    @MainActor private func loadTimezone() async {
        guard currentScope else { return }
        let load = UUID(); timezoneRequest = load
        if session.usePreviewData { systemTimezone = "America/Phoenix"; timezoneError = false; return }
        guard let api = session.makeTenantAPI() else { timezoneError = true; return }
        do {
            let setting = try await api.fetchSettingsTimezone()
            guard currentScope, timezoneRequest == load else { return }
            guard setting.ok, let value = setting.timezone, !value.isEmpty, TimeZone(identifier: value) != nil else { throw APIError.decode }
            systemTimezone = value; timezoneError = false
        } catch { if currentScope, timezoneRequest == load { systemTimezone = ""; timezoneError = true } }
    }
    @MainActor private func loadModels() async {
        guard currentScope, !session.usePreviewData, let api = session.makeTenantAPI() else { return }
        await modelCatalog.load(api: api, current: { currentScope })
    }
    @MainActor private func create() async {
        guard !working, currentScope, canAdvance else { return }
        working = true; error = nil
        defer { working = false }
        if let pending = submission.drafts { await submit(pending); return }
        do {
            if !session.usePreviewData {
                guard let api = session.makeTenantAPI() else { throw APIError.invalidURL }
                let latest = try await api.fetchCronJobs()
                guard currentScope else { return }
                guard latest.ok, let paid = latest.paidPlanAutomation else { throw APIError.decode }
                existingJobs = latest.jobs; paidPlanAutomation = paid
            }
            guard allowedPlan, draft.validAgent(in: agents),
                  let drafts = draft.creationDrafts(existing: existingJobs, systemTimezone: systemTimezone) else {
                error = "Review the agent, schedule and required fields before creating."; return
            }
            await submit(drafts)
        } catch { if currentScope { self.error = UserFacingError.message(for: error) } }
    }
    @MainActor private func submit(_ drafts: [SATCronCreationDraft]) async {
        guard currentScope, let primary = drafts.first else { return }
        if session.usePreviewData {
            let demo = CronJobItem(jobId: primary.jobId, name: primary.name, enabled: primary.enabled, schedule: primary.schedule,
                payload: .init(kind: "agentTurn", agentId: primary.agentId, message: primary.message, deliver: false, timeoutSeconds: primary.timeoutSeconds, model: primary.model))
            onCreated(demo); dismiss(); return
        }
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected"; return }
        let id = UUID().uuidString, began = ContinuousClock.now, scope = SATAgentProfileDiagnostics.scope(api.baseURL)
        await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.create", outcome: "start", request: id, scope: scope, fields: ["scheduleCount": String(drafts.count)])
        do {
            let job = try await submission.submit(drafts, api: api, current: { currentScope })
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.create", outcome: "acknowledged", request: id, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began))
            guard currentScope else { return }
            SATHaptics.success(); onCreated(job); dismiss()
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "automation.cron.create", outcome: "unconfirmed", request: id, scope: scope,
                elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error), "confirmedCount": String(submission.confirmedJobs.count)])
            guard currentScope else { return }
            self.error = submission.hasStarted ? "Creation could not be fully confirmed. Complete setup checks the existing jobs before continuing; you can also close and review Automations." : UserFacingError.message(for: error)
        }
    }
}

struct SATCronNextRunHint: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.satTheme) private var theme
    let intervalID: String
    let expression: String
    let timezone: String
    let enabled: Bool
    @State private var now = Date()
    var body: some View {
        Text(SATCronPreview.hint(intervalID: intervalID, expression: expression, timezone: timezone, enabled: enabled, now: now))
            .font(.satCaption).foregroundStyle(theme.palette.textMuted).fixedSize(horizontal: false, vertical: true)
            .onChange(of: [intervalID, expression, timezone, String(enabled)]) { _, _ in now = Date() }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                now = Date()
                while !Task.isCancelled {
                    let delay = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) + 0.02
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard !Task.isCancelled else { return }; now = Date()
                }
            }
    }
}

typealias NewPulseSheet = NewAutomationSheet
