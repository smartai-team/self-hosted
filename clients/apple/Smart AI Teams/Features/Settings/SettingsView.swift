import SwiftUI

struct SettingsView: View {
    #if targetEnvironment(macCatalyst)
    @AppStorage("sat.mac.factories.position") private var factoryPosition = "agents"
    #endif
    @State private var showOwnServer = false
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(SATSubscriptionStore.self) private var subscriptionStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppConfig.biometricLockDefaultsKey) private var appLockEnabled = SATBiometricLock.defaultEnabled
    @AppStorage(AppConfig.biometricLockTimeoutDefaultsKey) private var appLockTimeout = SATAppLockTimeout.after30Minutes.rawValue
    @State private var mailKind: SATMailKind?
    @State private var showNoMailAlert = false
    @State private var openAutomationsOnAppear = false
    @State private var openSkillsOnAppear = false
    @State private var pendingSkillId: String?
    @State private var showWorkspacePicker = false

    var body: some View {
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        SettingsHeroCard(
                            workspaceName: session.activeWorkspace?.displayName ?? "Workspace",
                            subtitle: session.usePreviewData ? "Preview workspace" : "Mission Control",
                            email: session.cpUser?.email
                        )

                        workspaceSection
                        appearanceSection
                        iosAutomationsSection
                        missionControlSection
                        supportSection
                        accountSection
                        #if DEBUG
                        debugPaywallGallerySection
                        #endif
                        SettingsAppFooter()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        SATHaptics.light()
                        dismiss()
                    }
                    .font(.satSubheadline.weight(.semibold))
                }
            }
            .sheet(item: $mailKind) { kind in
                SATMailComposer(
                    payload: SATMailSupport.payload(kind: kind, session: session),
                    onFinish: { mailKind = nil }
                )
            }
            .onAppear {
                if SATAppNavigation.consumeOpenAutomationsInSettings() {
                    openAutomationsOnAppear = true
                }
                if SATAppNavigation.consumeOpenSkillsInSettings() {
                    pendingSkillId = SATAppNavigation.consumePendingSkillId()
                    openSkillsOnAppear = true
                }
            }
            .navigationDestination(isPresented: $openAutomationsOnAppear) {
                SettingsIOSAutomationsView()
            }
            .navigationDestination(isPresented: $openSkillsOnAppear) {
                SkillsHubView(initialSkillId: pendingSkillId)
            }
            .sheet(isPresented: $showWorkspacePicker) {
                WorkspacePickerView(onFlowComplete: {
                    showWorkspacePicker = false
                    dismiss()
                })
                .satModalEnvironments(session: session, theme: theme)
            }
            .satPopupAlert(
                isPresented: $showNoMailAlert,
                title: "Mail not configured",
                message: "Set up Mail on this device, or email \(SATAppInfo.supportEmail) directly.",
                actions: [
                    SATPopupAlertAction(title: "OK", role: .cancel) {},
                ]
            )
        }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    @ViewBuilder
    private var workspaceSection: some View {
        SettingsSectionHeader(title: "Workspace")
        SettingsCard {
            Button {
                showWorkspacePicker = true
            } label: {
                SettingsNavRow(
                    icon: "arrow.left.arrow.right",
                    title: "Switch workspace",
                    subtitle: "Choose another team workspace"
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        let p = theme.palette
        #if targetEnvironment(macCatalyst)
        Picker("Factories in sidebar", selection: $factoryPosition) {
            Text("Hidden").tag("hidden")
            Text("First").tag("first")
            ForEach(MainTabView.Tab.allCases.filter { $0 != .factories }, id: \.rawValue) { destination in
                Text("After \(destination.title)").tag(destination.rawValue)
            }
        }
        #endif
        SettingsSectionHeader(title: "Appearance")
        SettingsCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Color preset")
                        .font(.satCaption.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(SATColorPresetId.allCases) { preset in
                                let selected = theme.preset == preset
                                Button {
                                    SATHaptics.selection()
                                    theme.preset = preset
                                } label: {
                                    Text(preset.label)
                                        .font(.satCaption.weight(.semibold))
                                        .foregroundStyle(selected ? Color.white : p.text)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(
                                            Capsule().fill(
                                                selected
                                                    ? AnyShapeStyle(LinearGradient(colors: [p.primary, p.primaryStrong], startPoint: .leading, endPoint: .trailing))
                                                    : AnyShapeStyle(p.surfaceMuted.opacity(0.65))
                                            )
                                        )
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                SettingsDivider()

                HStack {
                    Label("Theme", systemImage: theme.colorScheme == .dark ? "moon.stars.fill" : "sun.max.fill")
                        .font(.satSubheadline)
                        .foregroundStyle(p.text)
                    Spacer()
                    Picker("Theme", selection: Binding(
                        get: { theme.colorScheme },
                        set: { theme.colorScheme = $0 }
                    )) {
                        Text("Light").tag(ColorScheme.light)
                        Text("Dark").tag(ColorScheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder
    private var iosAutomationsSection: some View {
        SettingsSectionHeader(title: "iOS only")
        SettingsCard {
            NavigationLink {
                SettingsIOSAutomationsView()
            } label: {
                SettingsNavRow(
                    icon: "square.stack.3d.up.fill",
                    title: "Automations & Shortcuts",
                    subtitle: "Siri, Action button, and Shortcuts actions for agents & tasks",
                    tint: Color(red: 0.98, green: 0.42, blue: 0.18)
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var missionControlSection: some View {
        SettingsSectionHeader(title: "Mission Control")
        SettingsCard {
            NavigationLink {
                SettingsContextView()
            } label: {
                SettingsNavRow(
                    icon: "point.3.connected.trianglepath.dotted",
                    title: "Context",
                    subtitle: "Connectors, capabilities, shared prompt, files, and Drive"
                )
            }
            .buttonStyle(.plain)

            SettingsDivider()

            NavigationLink {
                SkillsHubView()
            } label: {
                SettingsNavRow(
                    icon: "sparkles",
                    title: "Skills",
                    subtitle: "Installed skills, discover playbooks, and assignments",
                    tint: theme.palette.primaryStrong
                )
            }
            .buttonStyle(.plain)

            SettingsDivider()

            NavigationLink {
                SettingsUsageView()
            } label: {
                SettingsNavRow(
                    icon: "chart.bar.fill",
                    title: "Usage & plan",
                    subtitle: "Billing, request limits, and seat usage",
                    tint: Color(red: 0.05, green: 0.72, blue: 0.52)
                )
            }
            .buttonStyle(.plain)

            SettingsDivider()

            NavigationLink {
                SettingsModelsView()
            } label: {
                SettingsNavRow(
                    icon: "cpu",
                    title: "Models & runtime",
                    subtitle: "Agent timeouts and runtime behavior",
                    tint: Color(red: 0.55, green: 0.42, blue: 0.95)
                )
            }
            .buttonStyle(.plain)

            SettingsDivider()

            NavigationLink {
                SettingsAdvancedView()
            } label: {
                SettingsNavRow(
                    icon: "slider.horizontal.3",
                    title: "Advanced",
                    subtitle: "Health, timezone, and service status",
                    tint: theme.palette.textMuted
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var supportSection: some View {
        SettingsSectionHeader(title: "Feedback")
        VStack(spacing: 12) {
            SATButton(title: "Report a problem", systemImage: "exclamationmark.bubble.fill", kind: .secondary) {
                openMail(.reportProblem)
            }
            SATButton(title: "Provide a suggestion", systemImage: "lightbulb.fill", kind: .ghost) {
                openMail(.suggestion)
            }
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        SettingsSectionHeader(title: "Account")
        SettingsCard {
            if SATBiometricLock.canUseDeviceAuthentication {
                Toggle(isOn: Binding(
                    get: { appLockEnabled },
                    set: { enabled in
                        appLockEnabled = enabled
                        session.appLockSettingsChanged(enabled: enabled)
                    }
                )) {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(theme.palette.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lock workspace")
                                .font(.satSubheadline)
                            Text("Protect your workspace when you’re away.")
                                .font(.satCaption)
                                .foregroundStyle(theme.palette.textMuted)
                        }
                    }
                }
                .tint(theme.palette.primary)
                .padding(16)

                if appLockEnabled {
                    SettingsDivider()
                    Picker("Require unlock", selection: Binding(
                        get: { SATAppLockTimeout(rawValue: appLockTimeout) ?? .always },
                        set: { appLockTimeout = $0.rawValue }
                    )) {
                        ForEach(SATAppLockTimeout.allCases) { option in Text(option.label).tag(option) }
                    }
                    .font(.satSubheadline)
                    .tint(theme.palette.text)
                    .padding(16)
                    Text("Time away from the app. A fresh launch always requires an unlock.")
                        .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 16)
                }
                SettingsDivider()
            }

            Button("Open self-hosted workspace", systemImage: "server.rack") { showOwnServer = true }
                .padding(16)
                .fullScreenCover(isPresented: $showOwnServer) { SATSelfHostedWorkspace() }
            SettingsDivider()
            Button(role: .destructive) {
                Task { await session.signOut() }
                dismiss()
            } label: {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                    Text("Sign out")
                        .font(.satSubheadline.weight(.semibold))
                    Spacer()
                }
                .foregroundStyle(theme.palette.danger)
                .padding(16)
            }
            .buttonStyle(.plain)
        }
    }

    private func openMail(_ kind: SATMailKind) {
        if SATMailComposer.canSendMail {
            mailKind = kind
        } else {
            showNoMailAlert = true
        }
    }

    #if DEBUG
    @ViewBuilder
    private var debugPaywallGallerySection: some View {
        SettingsSectionHeader(title: "Paywall gallery (debug)")
        SettingsCard {
            ForEach(SATSubscriptionVariant.allCases) { variant in
                Button {
                    subscriptionStore.present(variant)
                } label: {
                    SettingsNavRow(
                        icon: "sparkles.rectangle.stack",
                        title: variant.headline,
                        subtitle: variant.eyebrow
                    )
                }
                .buttonStyle(.plain)
                if variant.id != SATSubscriptionVariant.allCases.last?.id {
                    SettingsDivider()
                }
            }
        }
    }
    #endif
}

extension SATMailKind: Identifiable {
    var id: String {
        switch self {
        case .reportProblem: "report"
        case .suggestion: "suggestion"
        }
    }
}

// MARK: - Context

struct SettingsContextView: View {
    var body: some View {
        ContextHubView()
    }
}

// MARK: - Usage

struct SettingsUsageView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(SATSubscriptionStore.self) private var subscriptionStore
    @State private var loading = true
    @State private var error: String?
    @State private var me: PlatformMeResponse?
    @State private var storage: PlatformStorageResponse?

    var body: some View {
        ZStack {
            SATBackground()
            Group {
                if loading {
                    ProgressView().padding(.top, 40)
                } else if let error {
                    SATEmptyState(icon: "chart.bar", title: "Usage unavailable", message: error, actionTitle: "Retry", action: { Task { await load() } })
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            SettingsUsageHeroCard(
                                planName: planDisplayName,
                                status: statusDisplayName,
                                role: roleDisplayName,
                                headline: planHeadline,
                                percent: monthlyUsagePercent
                            )

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                                ForEach(summaryMetrics) { metric in
                                    SettingsUsageMetricCard(metric: metric)
                                }
                            }

                            SettingsSectionHeader(title: "Plan health")
                            SettingsUsageProgressCard(
                                icon: "bolt.fill",
                                title: "Included usage",
                                subtitle: "AI turns, agent runs, and platform work this month.",
                                percent: monthlyUsagePercent,
                                fallbackLabel: "Plan pool active",
                                tone: .primary
                            )

                            SettingsUsageProgressCard(
                                icon: "folder.fill",
                                title: "File-size envelope",
                                subtitle: "Workspace files, agent context, and durable artifacts.",
                                percent: storagePercent,
                                fallbackLabel: "Storage syncing",
                                tone: .success
                            )

                            SettingsUsageProgressCard(
                                icon: "person.3.fill",
                                title: "Team seats",
                                subtitle: "Interactive seat coverage across this workspace.",
                                percent: seatCoveragePercent,
                                fallbackLabel: seatCoverageFallback,
                                tone: .accent
                            )

                            SettingsSectionHeader(title: "Plan envelope")
                            SettingsUsageCapabilityCard(
                                planName: planDisplayName,
                                subtitle: planEnvelopeSubtitle,
                                capabilities: planCapabilities
                            )

                            if shouldShowUpgrade {
                                SettingsSectionHeader(title: "Upgrade")
                                VStack(spacing: 10) {
                                    SATButton(title: upgradePrimaryTitle, systemImage: "arrow.up.circle.fill") {
                                        subscriptionStore.present(upgradeVariant, preferredPlan: upgradePreferredPlan)
                                    }
                                    if currentPlanId == nil || currentPlanId == .core {
                                        SATButton(title: "Compare Core & Pro", kind: .secondary) {
                                            subscriptionStore.present(.coreVsProCompare)
                                        }
                                    }
                                    if currentPlanId != .pro {
                                        SATButton(title: "Team pricing (3+ seats)", kind: .ghost) {
                                            subscriptionStore.present(.teamSeatsDiscount, preferredPlan: .core)
                                        }
                                    }
                                }
                            }

                            webHint("Billing portal and BYOK settings are in Mission Control → Usage on the web.")
                        }
                        .padding(20)
                    }
                }
            }
        }
        .navigationTitle("Usage & plan")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private var monthRequests: Double? {
        me?.usage?.month?.platformBillableRequests ?? me?.usage?.month?.requests
    }

    private var monthlyUsagePercent: Double? {
        progress(used: monthRequests, limit: me?.limits?.monthlyRequests)
    }

    private var dailyUsagePercent: Double? {
        progress(
            used: me?.usage?.day?.platformBillableRequests ?? me?.usage?.day?.requests,
            limit: me?.limits?.monthlyRequests
        )
    }

    private var storagePercent: Double? {
        guard let used = storage?.usedBytes, let limit = storage?.limitBytes else { return nil }
        return progress(used: used, limit: limit)
    }

    private var seatCoveragePercent: Double? {
        guard let billing = me?.seatBilling else {
            return me?.workspaceAccess?.interactive == true ? 1 : nil
        }
        let purchased = billing.purchased?.total ?? 0
        let assigned = billing.assigned?.total ?? 0
        guard purchased > 0 else {
            return me?.workspaceAccess?.interactive == true ? 1 : nil
        }
        return progress(used: assigned, limit: purchased)
    }

    private var seatCoverageFallback: String {
        if me?.workspaceAccess?.interactive == true { return "Your seat is active" }
        return "View-only access"
    }

    private var currentPlanId: SATPaidPlanId? {
        guard let raw = me?.tenant?.plan?.lowercased() else { return nil }
        if raw == "starter" || raw == "hobby" { return nil }
        return SATPaidPlanId(rawValue: raw)
    }

    private var planDisplayName: String {
        currentPlanId?.label ?? "Starter"
    }

    private var statusDisplayName: String {
        let raw = me?.tenant?.status?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "Active" : raw.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private var roleDisplayName: String {
        let raw = me?.workspaceAccess?.role?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "Member" : raw.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private var planHeadline: String {
        switch currentPlanId {
        case .core:
            return "Core-class headroom for everyday agent work."
        case .pro:
            return "Pro-class headroom for heavier teams and richer context."
        case nil:
            return "Starter gives you a focused workspace to evaluate the flow."
        }
    }

    private var planEnvelopeSubtitle: String {
        switch currentPlanId {
        case .core:
            return "A balanced workspace envelope for daily agents, files, and team collaboration."
        case .pro:
            return "The broadest self-serve envelope for larger files, heavier runs, and more active teammates."
        case nil:
            return "A lightweight evaluation envelope with upgrade paths when the team starts relying on it."
        }
    }

    private var summaryMetrics: [SettingsUsageMetric] {
        [
            SettingsUsageMetric(
                icon: "sparkles",
                title: "Monthly usage",
                value: formatPercent(monthlyUsagePercent),
                subtitle: usageSubtitle(for: monthlyUsagePercent),
                tone: .primary
            ),
            SettingsUsageMetric(
                icon: "calendar",
                title: "Today",
                value: formatPercent(dailyUsagePercent),
                subtitle: "of the monthly pool",
                tone: .neutral
            ),
            SettingsUsageMetric(
                icon: "folder.badge.gearshape",
                title: "Files",
                value: formatPercent(storagePercent),
                subtitle: storagePercent == nil ? "syncing from workspace" : "of storage envelope",
                tone: .success
            ),
            SettingsUsageMetric(
                icon: "person.2.wave.2.fill",
                title: "Team access",
                value: formatPercent(seatCoveragePercent),
                subtitle: seatCoverageFallback,
                tone: .accent
            ),
        ]
    }

    private var planCapabilities: [SettingsUsageCapability] {
        let shared: [SettingsUsageCapability] = [
            .init(icon: "doc.richtext.fill", title: "File-size limits", body: "Shown as a storage percentage so teammates see capacity without internal caps."),
            .init(icon: "person.3.sequence.fill", title: "Teams & seats", body: "Interactive seats roll into a shared team coverage meter."),
            .init(icon: "key.horizontal.fill", title: "BYOK ready", body: "Billing and upstream auth controls stay on the web for owners."),
        ]

        switch currentPlanId {
        case .core:
            return [
                .init(icon: "bolt.badge.checkmark.fill", title: "Core usage envelope", body: "Designed for daily chat, task triage, agent pings, and automations."),
                .init(icon: "arrow.triangle.2.circlepath", title: "Automation access", body: "Heartbeats, crons, and recurring agent work are unlocked."),
            ] + shared
        case .pro:
            return [
                .init(icon: "speedometer", title: "Pro usage envelope", body: "More room for longer work, richer files, and busier team operations."),
                .init(icon: "memorychip.fill", title: "Heavier runtime work", body: "Better fit for workspaces where agents handle larger context and longer runs."),
            ] + shared
        case nil:
            return [
                .init(icon: "leaf.fill", title: "Starter envelope", body: "Enough room to try the workflow before committing the team."),
                .init(icon: "arrow.up.right.circle.fill", title: "Upgrade path", body: "Core and Pro expand usage, files, automations, and team access."),
            ] + shared
        }
    }

    private var shouldShowUpgrade: Bool {
        currentPlanId != .pro || session.usePreviewData
    }

    private var upgradeVariant: SATSubscriptionVariant {
        switch currentPlanId {
        case .core: .proFreeTrialIncentive
        case .pro: .launchPromo
        case nil: .coreFreeTrial
        }
    }

    private var upgradePreferredPlan: SATPaidPlanId {
        currentPlanId == .core ? .pro : .core
    }

    private var upgradePrimaryTitle: String {
        switch currentPlanId {
        case .core: "Upgrade to Pro"
        case .pro: "View launch offers"
        case nil: "Try Core risk-free"
        }
    }

    private func usageSubtitle(for percent: Double?) -> String {
        guard let percent else { return "syncing from billing" }
        if percent >= 0.9 { return "near plan envelope" }
        if percent >= 0.7 { return "healthy but climbing" }
        return "comfortably available"
    }

    private func formatPercent(_ value: Double?) -> String {
        guard let value else { return "—" }
        let pct = Int((clamp(value) * 100).rounded())
        return "\(pct)%"
    }

    private func progress(used: Double?, limit: Double?) -> Double? {
        guard let used, let limit, used.isFinite, limit.isFinite, limit > 0 else { return nil }
        return clamp(max(0, used) / limit)
    }

    private func progress(used: Int?, limit: Int?) -> Double? {
        guard let used, let limit, limit > 0 else { return nil }
        return clamp(Double(max(0, used)) / Double(limit))
    }

    private func progress(used: Int64?, limit: Int64?) -> Double? {
        guard let used, let limit, limit > 0 else { return nil }
        return clamp(Double(max(0, used)) / Double(limit))
    }

    private func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData {
            me = PlatformMeResponse(
                ok: true,
                featureAccess: PlatformFeatureAccess(workflows: true),
                tenant: PlatformTenantInfo(plan: "pro", status: "active", tenantId: "preview"),
                limits: PlatformPlanLimit(monthlyRequests: 50_000, baseMonthlyRequests: 500, storageBytes: 50_000_000_000),
                usage: PlatformUsageBundle(
                    month: PlatformMonthUsage(requests: 18_400, platformBillableRequests: 16_250, totalTokens: 240_000),
                    day: PlatformDayUsage(requests: 1_900, platformBillableRequests: 1_725)
                ),
                workspaceAccess: PlatformWorkspaceAccess(interactive: true, seatTier: "pro", role: "owner"),
                seatBilling: PlatformSeatBilling(
                    purchased: PlatformSeatCounts(lite: 1, core: 2, pro: 2),
                    assigned: PlatformSeatCounts(lite: 1, core: 2, pro: 1)
                )
            )
            storage = PlatformStorageResponse(
                ok: true,
                usedBytes: 14_500_000_000,
                limitBytes: 50_000_000_000,
                plan: "pro",
                snapshotBytes: nil,
                snapshotUpdatedAt: nil
            )
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            me = try await api.fetchPlatformMe(usageDetail: true)
            storage = try? await api.fetchPlatformStorage()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

private struct SettingsUsageMetric: Identifiable {
    enum Tone {
        case primary, success, accent, neutral
    }

    let id = UUID()
    let icon: String
    let title: String
    let value: String
    let subtitle: String
    let tone: Tone
}

private struct SettingsUsageCapability: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let body: String
}

private struct SettingsUsageHeroCard: View {
    @Environment(\.satTheme) private var theme
    let planName: String
    let status: String
    let role: String
    let headline: String
    let percent: Double?

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [p.primary.opacity(0.9), p.primaryStrong],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 54, height: 54)
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(p.primaryOn)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        SATLabelPill(text: planName, tone: .accent)
                        SATLabelPill(text: status, tone: .success)
                    }
                    Text("Usage & plan")
                        .font(.satTitle2)
                        .foregroundStyle(p.text)
                    Text(headline)
                        .font(.satSubheadline)
                        .foregroundStyle(p.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SettingsUsageProgressBar(percent: percent, tone: .primary)

            HStack(spacing: 10) {
                Label(role, systemImage: "person.crop.circle.badge.checkmark")
                Spacer(minLength: 0)
                Text(percentLabel)
                    .font(.satCaption.weight(.bold))
                    .foregroundStyle(p.primaryStrong)
            }
            .font(.satCaption.weight(.semibold))
            .foregroundStyle(p.textMuted)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [p.surface, p.surfaceMuted.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(p.border.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: p.shadowSoft, radius: 18, x: 0, y: 12)
    }

    private var percentLabel: String {
        guard let percent else { return "Syncing usage" }
        return "\(Int((min(max(percent, 0), 1) * 100).rounded()))% of included usage"
    }
}

private struct SettingsUsageMetricCard: View {
    @Environment(\.satTheme) private var theme
    let metric: SettingsUsageMetric

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: metric.icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(toneColor(p))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(toneColor(p).opacity(0.14)))
                Spacer()
                Text(metric.value)
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
            }
            Text(metric.title)
                .font(.satSubheadline.weight(.bold))
                .foregroundStyle(p.text)
            Text(metric.subtitle)
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(p.surface.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(p.border.opacity(0.5), lineWidth: 1)
        )
        .shadow(color: p.shadowSoft.opacity(0.75), radius: 10, x: 0, y: 6)
    }

    private func toneColor(_ p: SATThemePalette) -> Color {
        switch metric.tone {
        case .primary: p.primaryStrong
        case .success: p.success
        case .accent: p.primary
        case .neutral: p.textMuted
        }
    }
}

private struct SettingsUsageProgressCard: View {
    @Environment(\.satTheme) private var theme
    let icon: String
    let title: String
    let subtitle: String
    let percent: Double?
    let fallbackLabel: String
    let tone: SettingsUsageMetric.Tone

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(toneColor(p))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(toneColor(p).opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                    Text(subtitle)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                }

                Spacer(minLength: 0)

                Text(percentLabel)
                    .font(.satSubheadline.weight(.bold))
                    .foregroundStyle(toneColor(p))
            }

            SettingsUsageProgressBar(percent: percent, tone: tone)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(p.surface.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(p.border.opacity(0.5), lineWidth: 1)
        )
    }

    private var percentLabel: String {
        guard let percent else { return fallbackLabel }
        return "\(Int((min(max(percent, 0), 1) * 100).rounded()))%"
    }

    private func toneColor(_ p: SATThemePalette) -> Color {
        switch tone {
        case .primary: p.primaryStrong
        case .success: p.success
        case .accent: p.primary
        case .neutral: p.textMuted
        }
    }
}

private struct SettingsUsageProgressBar: View {
    @Environment(\.satTheme) private var theme
    let percent: Double?
    let tone: SettingsUsageMetric.Tone

    var body: some View {
        let p = theme.palette
        GeometryReader { proxy in
            let value = min(max(percent ?? 0.18, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(p.surfaceMuted.opacity(0.8))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [toneColor(p).opacity(0.82), toneColor(p)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(10, proxy.size.width * value))
                    .opacity(percent == nil ? 0.45 : 1)
            }
        }
        .frame(height: 10)
        .accessibilityLabel("Progress")
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        guard let percent else { return "Syncing" }
        return "\(Int((min(max(percent, 0), 1) * 100).rounded())) percent"
    }

    private func toneColor(_ p: SATThemePalette) -> Color {
        switch tone {
        case .primary: p.primaryStrong
        case .success: p.success
        case .accent: p.primary
        case .neutral: p.textMuted
        }
    }
}

private struct SettingsUsageCapabilityCard: View {
    @Environment(\.satTheme) private var theme
    let planName: String
    let subtitle: String
    let capabilities: [SettingsUsageCapability]

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(planName) workspace envelope")
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
                Text(subtitle)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
            }

            VStack(spacing: 12) {
                ForEach(capabilities) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(p.primaryStrong)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(p.primarySoft.opacity(0.75)))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.satSubheadline.weight(.bold))
                                .foregroundStyle(p.text)
                            Text(item.body)
                                .font(.satCaption)
                                .foregroundStyle(p.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(p.surface.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(p.border.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Models

struct SettingsModelsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var loading = true
    @State private var working = false
    @State private var error: String?
    @State private var success: String?

    @State private var tools: ToolsSkillsResponse?
    @State private var catalog: LiveModelCatalogResponse?
    @State private var runtime: AgentRuntimeSettings?

    @State private var primaryDraft = ""
    @State private var secondaryDraft = "__halt_operations__"

    private let haltOperationsToken = "__halt_operations__"

    var body: some View {
        let p = theme.palette
        ZStack {
            SATBackground()
            Group {
                if loading {
                    ProgressView().padding(.top, 40)
                } else if let error {
                    SATEmptyState(icon: "cpu", title: "Models unavailable", message: error, actionTitle: "Retry", action: { Task { await load() } })
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if let success {
                                Text(success)
                                    .font(.satCaption.weight(.semibold))
                                    .foregroundStyle(p.success)
                                    .padding(.horizontal, 4)
                            }

                            SettingsSectionHeader(title: "Default models")
                            SettingsCard {
                                VStack(alignment: .leading, spacing: 16) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Workspace routing")
                                            .font(.satSubheadline.weight(.semibold))
                                            .foregroundStyle(p.text)
                                        Text("Auto starts on Luna and escalates when the task needs it. Pin a model to turn routing off. Secondary fallback runs only for a pinned primary.")
                                            .font(.satCaption)
                                            .foregroundStyle(p.textMuted)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.top, 16)

                                    SATPopupSelectField(
                                        label: "Primary",
                                        placeholder: SATChatModels.autoTitle,
                                        items: modelMenuItems(options: catalog?.models ?? []),
                                        selection: $primaryDraft,
                                        searchable: true,
                                        searchPlaceholder: "Search models..."
                                    )

                                    SATPopupSelectField(
                                        label: "Secondary fallback",
                                        placeholder: "No fallback (halt)",
                                        items: modelMenuItems(options: catalog?.models ?? [], includeHalt: true),
                                        selection: $secondaryDraft,
                                        searchable: true,
                                        searchPlaceholder: "Search models..."
                                    )

                                    SATButton(title: "Save defaults", systemImage: "cpu", kind: .secondary, isLoading: working) {
                                        Task { await save() }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 16)
                                }
                            }

                            SettingsSectionHeader(title: "Connect external models")
                            SettingsCard {
                                VStack(spacing: 0) {
                                    connectRow(id: "codex", icon: "sparkles", title: "OpenAI plan (Codex)", subtitle: "Use your personal or team subscription.", connected: catalog?.providers?.codexSubscription?.connected == true)
                                    SettingsDivider()
                                    connectRow(id: "openai", icon: "arrow.up.right.circle", title: "OpenAI", subtitle: "GPT-4o, GPT-4, GPT-3.5 via API key.", connected: catalog?.providers?.openai?.connected == true)
                                    SettingsDivider()
                                    connectRow(id: "gemini", icon: "square.grid.3x1.below.line.grid.1x2", title: "Google Gemini", subtitle: "Flash 1.5, Pro 1.5 via AI Studio key.", connected: catalog?.providers?.googleGemini?.connected == true)
                                    SettingsDivider()
                                    connectRow(id: "anthropic", icon: "bolt.fill", title: "Anthropic", subtitle: "Claude 3.5 Sonnet, Opus via API key.", connected: catalog?.providers?.anthropic?.connected == true)
                                    SettingsDivider()
                                    connectRow(id: "openrouter", icon: "network", title: "OpenRouter", subtitle: "Unified access to Llama 3, Mistral, and more.", connected: catalog?.providers?.openrouter?.connected == true)
                                }
                            }
                        }
                        .padding(20)
                    }
                }
            }
        }
        .navigationTitle("Models & runtime")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func connectRow(id: String, icon: String, title: String, subtitle: String, connected: Bool) -> some View {
        let p = theme.palette
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(connected ? p.success.opacity(0.14) : p.primary.opacity(0.1))
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(connected ? p.success : p.primary)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                    if connected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(p.success)
                    }
                }
                Text(subtitle)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            SATButton(title: connected ? "Manage" : "Connect", kind: .ghost) {
                openWebSettings()
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func modelMenuItems(options: [String], includeHalt: Bool = false) -> [SATPopupMenuItem] {
        var leading: [SATPopupMenuItem] = []
        if includeHalt {
            leading.append(SATPopupMenuItem(id: haltOperationsToken, title: "Halt operations (no fallback)", systemImage: "hand.raised.fill"))
        } else {
            leading.append(SATChatModels.workspaceAutoItem)
        }
        return SATChatModels.menuItems(
            modelIDs: SATChatModels.pickerModelIDs(catalog: options),
            leading: leading
        )
    }

    private func formatSeconds(_ value: Int?) -> String {
        guard let value else { return "—" }
        if value >= 3600 { return "\(value / 3600)h" }
        if value >= 60 { return "\(value / 60)m" }
        return "\(value)s"
    }

    private func openWebSettings() {
        if let url = URL(string: session.activeWorkspace?.cloudRunUrl ?? "")?.appendingPathComponent("settings").appending(queryItems: [URLQueryItem(name: "tab", value: "models")]) {
             // In a real app, we might use SFSafariViewController or similar.
             // For now, we'll just print or assume the user will go to web.
             UIApplication.shared.open(url)
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        success = nil
        defer { loading = false }

        if session.usePreviewData {
            runtime = AgentRuntimeSettings(
                chatTurnTimeoutSeconds: 1800,
                runtimeTimeoutSeconds: 3600,
                modelIdleTimeoutSeconds: 600,
                continuationEnabled: true,
                externalContentAutoAllowRisk: "low"
            )
            catalog = LiveModelCatalogResponse(ok: true, models: ["gpt-4o", "claude-3-5-sonnet", "gemini-1.5-pro"], providers: nil)
            primaryDraft = "gpt-4o"
            secondaryDraft = haltOperationsToken
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            async let toolsR = api.fetchToolsSkills()
            async let catalogR = api.fetchLiveModelCatalog()
            async let runtimeR = api.fetchAgentRuntimeSettings()

            let (toolsResp, catalogResp, runtimeResp) = try await (toolsR, catalogR, runtimeR)
            tools = toolsResp
            catalog = catalogResp
            runtime = runtimeResp.settings

            if SATChatModels.prefersWorkspaceAuto(modelRouting: toolsResp.openclaw?.modelRouting) {
                primaryDraft = SATChatModels.workspaceAutoToken
            } else if let primary = toolsResp.openclaw?.gatewayModel?.primary, !primary.isEmpty {
                primaryDraft = primary
            }
            if let secondary = toolsResp.openclaw?.gatewayModel?.fallbacks?.first {
                secondaryDraft = secondary
            } else {
                secondaryDraft = haltOperationsToken
            }

        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func save() async {
        guard let api = session.makeTenantAPI() else { return }
        working = true
        error = nil
        success = nil
        defer { working = false }

        do {
            let fallbacks = secondaryDraft == haltOperationsToken ? [] : [secondaryDraft]
            let resp = try await api.setDefaultModel(primary: primaryDraft, fallbacks: fallbacks)
            if resp.ok {
                success = "Default models updated successfully."
                SATHaptics.success()
            } else {
                error = resp.error ?? "Failed to update models"
            }
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

// MARK: - Advanced

struct SettingsAdvancedView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var loading = true
    @State private var error: String?
    @State private var health: HealthFullResponse?
    @State private var timezone = ""

    var body: some View {
        ZStack {
            SATBackground()
            Group {
                if loading {
                    ProgressView().padding(.top, 40)
                } else if let error {
                    SATEmptyState(icon: "slider.horizontal.3", title: "Advanced unavailable", message: error, actionTitle: "Retry", action: { Task { await load() } })
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            SettingsSectionHeader(title: "Workspace")
                            SettingsCard {
                                SettingsInfoRow(label: "Timezone", value: timezone.isEmpty ? "—" : timezone)
                            }

                            SettingsSectionHeader(title: "Service health")
                            SettingsCard {
                                healthRow("Snapshot", health?.checks?.snapshot)
                                SettingsDivider()
                                SettingsInfoRow(
                                    label: "Disk",
                                    value: health?.checks?.disk?.ok == true ? "Healthy" : (health?.checks?.disk?.error ?? "—")
                                )
                                SettingsDivider()
                                healthRow("OpenClaw gateway", health?.checks?.openclaw?.ws)
                                if let version = health?.openclawVersion ?? health?.checks?.openclaw?.version {
                                    SettingsDivider()
                                    SettingsInfoRow(label: "OpenClaw version", value: version)
                                }
                                if let pct = health?.checks?.disk?.usedPct {
                                    SettingsDivider()
                                    SettingsInfoRow(label: "Disk used", value: String(format: "%.1f%%", pct))
                                }
                            }

                            webHint("Secrets, API keys, and workspace deletion are available on the web under Settings → Advanced.")
                        }
                        .padding(20)
                    }
                }
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func healthRow(_ label: String, _ item: HealthCheckItem?) -> some View {
        SettingsInfoRow(label: label, value: item?.ok == true ? "Healthy" : (item?.error ?? "Issue"))
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData {
            timezone = TimeZone.current.identifier
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            async let h = api.fetchHealthFull()
            async let tz = api.fetchSettingsTimezone()
            health = try await h
            timezone = try await tz.timezone ?? ""
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

// MARK: - Shared

@ViewBuilder
private func webHint(_ text: String) -> some View {
    Text(text)
        .font(.satCaption)
        .foregroundStyle(Color.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
}
