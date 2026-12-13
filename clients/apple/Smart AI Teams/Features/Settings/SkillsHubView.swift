import SwiftUI
import UniformTypeIdentifiers

enum SkillsTab: String, CaseIterable, Identifiable {
    case installed, discover

    var id: String { rawValue }

    var title: String {
        switch self {
        case .installed: "Installed"
        case .discover: "Discover"
        }
    }

    var icon: String {
        switch self {
        case .installed: "checkmark.seal.fill"
        case .discover: "sparkle.magnifyingglass"
        }
    }

    var webQueryValue: String { rawValue }

    static var segmentOptions: [SATSegmentOption<SkillsTab>] {
        allCases.map { SATSegmentOption($0, title: $0.title, systemImage: $0.icon) }
    }
}

struct SkillDisplayCard: Identifiable, Equatable {
    let id: String
    let name: String
    let skillId: String
    let scopeLabel: String
    let variant: SkillCardVariant
    let agentIds: [String]
    let sourceRepo: String?

    var detailContext: SkillDetailContext {
        SkillDetailContext(
            skillId: skillId,
            name: name,
            variant: variant,
            agentId: agentIds.first,
            sourceRepo: sourceRepo
        )
    }
}

struct SkillsHubView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var initialSkillId: String? = nil

    @State private var tab: SkillsTab = .installed
    @State private var loading = true
    @State private var error: String?
    @State private var searchQuery = ""
    @State private var discoverSearch = ""

    @State private var marketplaceState = SkillsMarketplaceState.empty
    @State private var workspaceEntries: [WorkspaceSkillEntry] = []
    @State private var teams: [TeamItem] = []
    @State private var repositories: [SkillRepositoryItem] = []
    @State private var staleEntries: [SkillStaleEntry] = []
    @State private var missingCanonicalCount = 0

    @State private var discoverCandidates: [SkillDiscoverCandidate] = []
    @State private var discoverLoading = false
    @State private var installingId: String?
    @State private var actionMessage: String?

    @State private var detailContext: SkillDetailContext?
    @State private var importDraft: SATSkillImportDraft?
    @State private var showFileImporter = false
    @State private var showCelebration = false
    @State private var celebrationName = ""
    @State private var repairing = false
    @State private var didOpenInitialSkill = false

    private var displayCards: [SkillDisplayCard] {
        SATSkillsDisplayBuilder.buildCards(
            marketplaceState: marketplaceState,
            workspaceEntries: workspaceEntries,
            teams: teams
        )
    }

    private var filteredCards: [SkillDisplayCard] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return displayCards }
        return displayCards.filter {
            $0.name.lowercased().contains(q)
                || $0.skillId.lowercased().contains(q)
                || $0.scopeLabel.lowercased().contains(q)
                || ($0.sourceRepo?.lowercased().contains(q) ?? false)
        }
    }

    private var installedIds: Set<String> {
        Set(marketplaceState.installed.map(\.id))
    }

    var body: some View {
        ZStack {
            SATBackground()
            VStack(spacing: 0) {
                header
                SATPillTabStrip(options: SkillsTab.segmentOptions, selection: $tab)
                    .padding(.bottom, 8)

                Group {
                    if loading {
                        SATShimmerStack(rows: 4).padding(.top, 8)
                    } else if let error {
                        SATEmptyState(
                            icon: "sparkles",
                            title: "Skills unavailable",
                            message: error,
                            actionTitle: "Retry",
                            action: { Task { await loadCore() } }
                        )
                    } else {
                        tabContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(SATMotion.spring(reduceMotion: reduceMotion), value: tab)
            }

            SkillsInstallCelebrationOverlay(
                skillName: celebrationName,
                isPresented: $showCelebration
            )
        }
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if tab == .discover {
                    Button {
                        showFileImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("Import skill file")
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: SATSkillImport.markdownTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .sheet(item: $detailContext) { context in
            SkillDetailSheet(context: context) {
                Task { await loadCore() }
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(item: $importDraft) { draft in
            SkillImportConfirmSheet(draft: draft, isLoading: installingId == draft.suggestedSkillId) {
                Task { await importDraftSkill(draft) }
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .task { await loadCore() }
        .task(id: tab) {
            if tab == .discover, discoverCandidates.isEmpty, !session.usePreviewData {
                await loadDiscover()
            }
        }
        .refreshable {
            await loadCore()
            if tab == .discover { await loadDiscover() }
        }
        .onAppear { consumePendingImport() }
        .onChange(of: loading) { _, isLoading in
            guard !isLoading, !didOpenInitialSkill, let initialSkillId else { return }
            openSkillIfPresent(initialSkillId)
            didOpenInitialSkill = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .satOpenSkillDetail)) { note in
            guard let skillId = note.userInfo?[SATAppNavigation.skillIdKey] as? String else { return }
            openSkillIfPresent(skillId)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Skills Marketplace")
                .font(.satTitle2)
                .foregroundStyle(theme.palette.text)
            Text("Install, assign, and sync agent playbooks natively—or import SKILL.md from Files.")
                .font(.satSubheadline)
                .foregroundStyle(theme.palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let actionMessage {
                Text(actionMessage)
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .installed:
            SkillsInstalledPanel(
                cards: filteredCards,
                allCards: displayCards,
                searchQuery: $searchQuery,
                registeredCount: marketplaceState.installed.count,
                staleCount: staleEntries.count,
                missingCanonicalCount: missingCanonicalCount,
                repairing: repairing,
                onSelect: { detailContext = $0.detailContext },
                onDiscover: { tab = .discover },
                onImport: { showFileImporter = true },
                onRepair: { Task { await repairSync() } },
                onOpenWeb: { openOnWeb(.installed) }
            )
        case .discover:
            NativeSkillsDiscoverPanel(
                searchQuery: $discoverSearch,
                repositories: repositories,
                candidates: discoverCandidates,
                installedIds: installedIds,
                loading: discoverLoading,
                installingId: installingId,
                onRefresh: { Task { await loadDiscover() } },
                onInstall: { candidate in Task { await install(candidate) } },
                onSelect: { candidate in
                    detailContext = SkillDetailContext(
                        skillId: candidate.id,
                        name: candidate.displayName,
                        variant: installedIds.contains(candidate.id) ? .registered : .unregistered,
                        sourceRepo: candidate.sourceRepo
                    )
                },
                onImportFile: { showFileImporter = true },
                onOpenWeb: { openOnWeb(.discover) }
            )
        }
    }

    @MainActor
    private func loadCore() async {
        loading = true
        error = nil
        defer { loading = false }

        if session.usePreviewData {
            marketplaceState = SkillsPreviewData.marketplaceState
            workspaceEntries = SkillsPreviewData.workspaceEntries
            teams = PreviewData.teams
            repositories = SkillsPreviewData.repositories
            discoverCandidates = SkillsPreviewData.discoverCandidates
            staleEntries = []
            missingCanonicalCount = 0
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let bundle = try await SkillsMarketplaceService.reloadBundle(api: api)
            marketplaceState = bundle.marketplaceState
            workspaceEntries = bundle.workspaceEntries
            teams = bundle.teams
            repositories = bundle.repositories
            staleEntries = bundle.staleness.stale ?? []
            missingCanonicalCount = bundle.staleness.missingCanonicalSkillIds?.count ?? 0
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func loadDiscover() async {
        guard !session.usePreviewData, let api = session.makeTenantAPI() else { return }
        discoverLoading = true
        defer { discoverLoading = false }
        do {
            discoverCandidates = try await SkillsMarketplaceService.discoverAll(
                api: api,
                repositories: repositories
            )
        } catch let err {
            actionMessage = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func install(_ candidate: SkillDiscoverCandidate) async {
        guard let api = session.makeTenantAPI() else { return }
        installingId = candidate.id
        actionMessage = nil
        defer { installingId = nil }

        do {
            var state = marketplaceState
            _ = try await SkillsMarketplaceService.installCandidate(
                api: api,
                candidate: candidate,
                state: &state
            )
            marketplaceState = state
            celebrationName = candidate.displayName
            showCelebration = true
            actionMessage = "Installed \(candidate.displayName)."
            await loadCore()
        } catch let err {
            actionMessage = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func importDraftSkill(_ draft: SATSkillImportDraft) async {
        guard let api = session.makeTenantAPI() else { return }
        installingId = draft.suggestedSkillId
        defer {
            installingId = nil
            importDraft = nil
        }

        do {
            var state = marketplaceState
            _ = try await SkillsMarketplaceService.importDraft(api: api, draft: draft, state: &state)
            marketplaceState = state
            celebrationName = draft.suggestedName
            showCelebration = true
            actionMessage = "Imported \(draft.suggestedName)."
            tab = .installed
            await loadCore()
        } catch let err {
            actionMessage = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func repairSync() async {
        guard let api = session.makeTenantAPI() else { return }
        repairing = true
        defer { repairing = false }
        do {
            let sync = try await SkillsMarketplaceService.repairSync(api: api)
            SATHaptics.success()
            actionMessage = "Sync repaired. \(sync.summaryLine)"
            await loadCore()
        } catch let err {
            actionMessage = UserFacingError.message(for: err)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            actionMessage = UserFacingError.message(for: err)
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                importDraft = try SATSkillImport.loadFile(url: url)
                tab = .discover
            } catch let err {
                actionMessage = UserFacingError.message(for: err)
            }
        }
    }

    private func consumePendingImport() {
        if let draft = SATSkillImport.consumePending() {
            importDraft = draft
            tab = .discover
        }
    }

    private func openSkillIfPresent(_ skillId: String) {
        let normalized = skillId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        tab = .installed
        if let card = displayCards.first(where: { $0.skillId.lowercased() == normalized }) {
            detailContext = card.detailContext
            return
        }
        detailContext = SkillDetailContext(
            skillId: normalized,
            name: normalized,
            variant: .registered
        )
    }

    private func openOnWeb(_ tab: SkillsTab) {
        guard let base = session.tenantBaseURL else { return }
        var components = URLComponents(url: base.appendingPathComponent("skills"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "skillsTab", value: tab.webQueryValue)]
        if let url = components?.url {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Installed

private struct SkillsInstalledPanel: View {
    @Environment(\.satTheme) private var theme

    let cards: [SkillDisplayCard]
    let allCards: [SkillDisplayCard]
    @Binding var searchQuery: String
    let registeredCount: Int
    let staleCount: Int
    let missingCanonicalCount: Int
    let repairing: Bool
    let onSelect: (SkillDisplayCard) -> Void
    let onDiscover: () -> Void
    let onImport: () -> Void
    let onRepair: () -> Void
    let onOpenWeb: () -> Void

    private var syncIssueCount: Int { staleCount + missingCanonicalCount }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if allCards.isEmpty {
                    SkillsInstalledEmptyHero(onDiscover: onDiscover, onCreate: onImport)
                } else {
                    summaryCard
                    if syncIssueCount > 0 { syncBanner }
                    if allCards.count > 4 { searchBar }
                    if cards.isEmpty, !searchQuery.isEmpty {
                        SATEmptyState(icon: "magnifyingglass", title: "No matching skills", message: "Try a different search.")
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                                Button {
                                    SATHaptics.light()
                                    onSelect(card)
                                } label: {
                                    SkillCardView(card: card)
                                }
                                .buttonStyle(.plain)
                                .contentShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
                                .satStaggeredAppear(index: min(index, 8))
                            }
                        }
                    }
                }

                SkillsWebCTA(
                    title: "Advanced on web",
                    message: "Custom repos, safety scans, and creator tools remain on Mission Control.",
                    actionTitle: "Open Skills web",
                    action: onOpenWeb
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private var summaryCard: some View {
        let p = theme.palette
        return SATCard {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(p.primarySoft.opacity(0.7))
                        .frame(width: 52, height: 52)
                    Image(systemName: "sparkles")
                        .font(.title2)
                        .foregroundStyle(p.primaryStrong)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(allCards.count) skill\(allCards.count == 1 ? "" : "s") in workspace")
                        .font(.satHeadline)
                    Text("\(registeredCount) marketplace · tap a card for scope & preview")
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var syncBanner: some View {
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.palette.danger)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sync issues detected")
                            .font(.satSubheadline.weight(.semibold))
                        Text("\(syncIssueCount) assigned link\(syncIssueCount == 1 ? "" : "s") may be stale.")
                            .font(.satCaption)
                            .foregroundStyle(theme.palette.textMuted)
                    }
                }
                SATButton(
                    title: repairing ? "Repairing…" : "Repair sync now",
                    systemImage: "arrow.triangle.2.circlepath",
                    kind: .secondary,
                    isLoading: repairing,
                    action: onRepair
                )
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.palette.textMuted)
            TextField("Search skills", text: $searchQuery)
                .font(.satSubheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.palette.surface.opacity(0.92))
        )
    }
}

private struct SkillCardView: View {
    @Environment(\.satTheme) private var theme
    let card: SkillDisplayCard

    var body: some View {
        let p = theme.palette
        let accent = card.variant.accentColor(for: p)
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.name).font(.satSubheadline.weight(.semibold))
                        Text("/\(card.skillId)").font(.satCaption.monospaced()).foregroundStyle(p.textMuted)
                    }
                    Spacer(minLength: 8)
                    SATLabelPill(text: card.variant.label, tone: card.variant.pillTone(for: p))
                }
                Label(card.scopeLabel, systemImage: "scope")
                    .font(.satCaption.weight(.medium))
                    .foregroundStyle(p.textMuted)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.textMuted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(accent.opacity(0.22), lineWidth: 1)
        )
    }
}

private struct SkillsInstalledEmptyHero: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onDiscover: () -> Void
    let onCreate: () -> Void

    var body: some View {
        SATCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Install your first skill")
                    .font(.satTitle3)
                Text("Browse curated repos on Discover or import a SKILL.md playbook from Files.")
                    .font(.satSubheadline)
                    .foregroundStyle(theme.palette.textMuted)
                SATButton(title: "Discover skills", systemImage: "sparkle.magnifyingglass", action: onDiscover)
                SATButton(title: "Import SKILL.md", systemImage: "square.and.arrow.down", kind: .secondary, action: onCreate)
            }
        }
        .satFloatingMotion(reduceMotion: reduceMotion)
    }
}

private struct SkillsWebCTA: View {
    @Environment(\.satTheme) private var theme
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.satSubheadline.weight(.semibold))
            Text(message).font(.satCaption).foregroundStyle(theme.palette.textMuted)
            SATButton(title: actionTitle, systemImage: "safari", kind: .secondary, action: action)
        }
        .padding(.top, 8)
    }
}

enum SATSkillsDisplayBuilder {
    static func buildCards(
        marketplaceState: SkillsMarketplaceState,
        workspaceEntries: [WorkspaceSkillEntry],
        teams: [TeamItem]
    ) -> [SkillDisplayCard] {
        let installedIds = Set(marketplaceState.installed.map(\.id))
        let teamSkills = workspaceEntries.filter(\.isTeamSource)
        let agentSkills = workspaceEntries.filter(\.isAgentSource)
        var cards: [SkillDisplayCard] = []
        let sharedBySkillId = groupSharedAgentSkills(agentSkills, assignments: marketplaceState.assignments, teams: teams)

        for skill in marketplaceState.installed.sorted(by: { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }) {
            let shared = sharedBySkillId[skill.id]
            let scope = resolveScope(for: skill.id, assignments: marketplaceState.assignments, teams: teams, shared: shared)
            cards.append(SkillDisplayCard(
                id: "installed-\(skill.id)",
                name: skill.name,
                skillId: skill.id,
                scopeLabel: scope.label,
                variant: .registered,
                agentIds: shared?.agentIds ?? scope.agentIds,
                sourceRepo: skill.sourceRepo
            ))
        }

        for row in privateAgentRows(from: agentSkills, installedIds: installedIds) {
            cards.append(SkillDisplayCard(
                id: "private-\(row.agentId ?? "agent")-\(row.id)",
                name: row.name,
                skillId: row.id,
                scopeLabel: row.agentId.map { "Assigned to @\($0)" } ?? "Agent workspace",
                variant: .private,
                agentIds: row.agentId.map { [$0] } ?? [],
                sourceRepo: nil
            ))
        }

        for skill in teamSkills where !installedIds.contains(skill.id) {
            cards.append(SkillDisplayCard(
                id: "unregistered-\(skill.id)",
                name: skill.name,
                skillId: skill.id,
                scopeLabel: "Register to assign across agents",
                variant: .unregistered,
                agentIds: [],
                sourceRepo: nil
            ))
        }
        return cards
    }

    private struct SharedSkillInfo { let scopeLabel: String; let agentIds: [String] }
    private struct ResolvedScope { let label: String; let agentIds: [String] }

    private static func groupSharedAgentSkills(
        _ skills: [WorkspaceSkillEntry],
        assignments: [SkillAssignment],
        teams: [TeamItem]
    ) -> [String: SharedSkillInfo] {
        var map: [String: SharedSkillInfo] = [:]
        let sharedSkills = Dictionary(grouping: skills.filter { skill in
            assignments.contains { $0.skillId == skill.id }
        }, by: \.id)

        for (skillId, entries) in sharedSkills {
            let agentIds = Array(Set(entries.compactMap(\.agentId))).sorted()
            let skillAssignments = assignments.filter { $0.skillId == skillId }
            if skillAssignments.contains(where: { $0.scope == "mission-control" }) {
                map[skillId] = SharedSkillInfo(scopeLabel: "Workspace", agentIds: agentIds)
                continue
            }
            if let teamAssignment = skillAssignments.first(where: { $0.scope == "team" && !($0.targetId ?? "").isEmpty }) {
                let team = teams.first { $0.id == teamAssignment.targetId }
                let trimmed = team?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let label = trimmed.isEmpty ? "Team: \(teamAssignment.targetId ?? "")" : trimmed
                map[skillId] = SharedSkillInfo(scopeLabel: label, agentIds: agentIds)
                continue
            }
            if let agentAssignment = skillAssignments.first(where: { $0.scope == "agent" && !($0.targetId ?? "").isEmpty }) {
                map[skillId] = SharedSkillInfo(
                    scopeLabel: "@\(agentAssignment.targetId ?? "")",
                    agentIds: agentIds.isEmpty ? [agentAssignment.targetId ?? ""] : agentIds
                )
                continue
            }
            let label = agentIds.count == 1 ? "@\(agentIds[0])" : "\(agentIds.count) agents"
            map[skillId] = SharedSkillInfo(scopeLabel: label, agentIds: agentIds)
        }
        return map
    }

    private static func resolveScope(
        for skillId: String,
        assignments: [SkillAssignment],
        teams: [TeamItem],
        shared: SharedSkillInfo?
    ) -> ResolvedScope {
        if let shared { return ResolvedScope(label: shared.scopeLabel, agentIds: shared.agentIds) }
        let skillAssignments = assignments.filter { $0.skillId == skillId }
        if skillAssignments.isEmpty { return ResolvedScope(label: "Not assigned", agentIds: []) }
        if skillAssignments.contains(where: { $0.scope == "mission-control" }) {
            return ResolvedScope(label: "Workspace", agentIds: [])
        }
        if let teamAssignment = skillAssignments.first(where: { $0.scope == "team" && !($0.targetId ?? "").isEmpty }) {
            let team = teams.first { $0.id == teamAssignment.targetId }
            let trimmed = team?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let label = trimmed.isEmpty ? "Team: \(teamAssignment.targetId ?? "")" : trimmed
            return ResolvedScope(label: label, agentIds: [])
        }
        if let agentAssignment = skillAssignments.first(where: { $0.scope == "agent" && !($0.targetId ?? "").isEmpty }) {
            return ResolvedScope(label: "@\(agentAssignment.targetId ?? "")", agentIds: [agentAssignment.targetId ?? ""])
        }
        return ResolvedScope(label: "None", agentIds: [])
    }

    private static func privateAgentRows(from skills: [WorkspaceSkillEntry], installedIds: Set<String>) -> [WorkspaceSkillEntry] {
        skills.filter { !installedIds.contains($0.id) }
            .sorted {
                let byAgent = ($0.agentId ?? "").localizedCaseInsensitiveCompare($1.agentId ?? "")
                if byAgent != .orderedSame { return byAgent == .orderedAscending }
                return $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending
            }
    }
}

private enum SkillsPreviewData {
    static let marketplaceState = SkillsMarketplaceState(
        sourceRepo: "https://github.com/smart-ai-team/skills",
        installed: [
            InstalledMarketplaceSkill(id: "review-code", name: "Review code", path: "review-code", sourceRepo: "https://github.com/smart-ai-team/skills", rawUrl: nil, installedAt: nil),
        ],
        assignments: [SkillAssignment(skillId: "review-code", scope: "mission-control", targetId: nil, assignedAt: nil)]
    )
    static let workspaceEntries: [WorkspaceSkillEntry] = [
        WorkspaceSkillEntry(id: "review-code", name: "Review code", source: "team", agentId: nil),
        WorkspaceSkillEntry(id: "triage-inbox", name: "Triage inbox", source: "agent", agentId: "ops"),
    ]
    static let repositories: [SkillRepositoryItem] = [
        SkillRepositoryItem(id: "curated", url: "https://github.com/smart-ai-team/skills", builtin: true, addedAt: nil),
    ]
    static let discoverCandidates: [SkillDiscoverCandidate] = [
        SkillDiscoverCandidate(id: "write-email", name: "Write email", path: "write-email/SKILL.md", rawUrl: "https://example.com", sourceRepo: "https://github.com/smart-ai-team/skills"),
    ]
}

private struct SATFloatingMotion: ViewModifier {
    let reduceMotion: Bool
    @State private var phase = false
    func body(content: Content) -> some View {
        content
            .offset(y: reduceMotion ? 0 : (phase ? -3 : 3))
            .animation(reduceMotion ? nil : .easeInOut(duration: 5.5).repeatForever(autoreverses: true), value: phase)
            .onAppear { if !reduceMotion { phase = true } }
    }
}

private extension View {
    func satFloatingMotion(reduceMotion: Bool) -> some View {
        modifier(SATFloatingMotion(reduceMotion: reduceMotion))
    }
}
