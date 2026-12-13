import SwiftUI

struct ChatHubView: View {
    var desktopSection: SATChatStudioSection? = nil
    @Environment(AppSession.self) private var session
    var body: some View {
        let scope = SATWorkspaceScope(session: session)
        ChatWorkspaceView(scope: scope, desktopSection: desktopSection).id(scope)
    }
}

private struct ChatWorkspaceView: View {
    #if targetEnvironment(macCatalyst)
    @Environment(MacWorkspaceHistory.self) private var history: MacWorkspaceHistory?
    #endif
    let scope: SATWorkspaceScope
    let desktopSection: SATChatStudioSection?
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedStudio: SATChatStudioSection = .chat
    @State private var featureAccess: PlatformFeatureAccess?
    @State private var accessError: String?
    @State private var accessRequest = UUID()
    @State private var previewAccessLoads = 0
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var path: [ChatThreadTarget] = []
    @State private var sessions: [ChatSession] = []
    @State private var agents: [AgentSummary] = []
    @State private var meetings: [MeetingItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var expandedAgents: Set<String> = []
    @State private var collapsedSections: Set<ChatHubSection> = []
    @State private var showNewChannel = false
    @State private var showNewMeeting = false
    @State private var subchatAgentId: SubchatAgentTarget?

    private var inbox: ChatInbox {
        ChatInbox.build(sessions: sessions, agents: agents, meetings: meetings)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if desktopSection == nil {
                    SATPillTabStrip(options: SATChatStudioSection.available(featureAccess).map { SATSegmentOption($0, title: $0.title) }, selection: $selectedStudio)
                        .padding(.vertical, 8)
                        .accessibilityLabel("Chat sections")
                }
                if let accessError {
                    HStack {
                        Text(accessError).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        Spacer()
                        Button("Retry") { Task { await loadFeatureAccess() } }
                    }.padding(.horizontal, 16).padding(.bottom, 8)
                }
                if let desktopSection, featureAccess != nil, !canUse(desktopSection) {
                    SATEmptyState(icon: "lock", title: "\(desktopSection.title) is unavailable", message: "This workspace does not have access to this studio.")
                } else {
                    switch desktopSection ?? selectedStudio {
                    case .chat: hub
                    case .imagine:
                        ImagineStudioView(scope: scope, canUse: { canUse(.imagine) }, onDenied: { revoke(.imagine) })
                            .opacity(canUse(.imagine) ? 1 : 0).allowsHitTesting(canUse(.imagine)).accessibilityHidden(!canUse(.imagine))
                            .overlay { if featureAccess == nil { SATStudioAccessPlaceholder() } }
                    case .build:
                        BuildStudioView(scope: scope, canUse: { canUse(.build) }, onDenied: { revoke(.build) })
                            .opacity(canUse(.build) ? 1 : 0).allowsHitTesting(canUse(.build)).accessibilityHidden(!canUse(.build))
                            .overlay { if featureAccess == nil { SATStudioAccessPlaceholder() } }
                    }
                }
            }
                .satWorkspaceNavigationBar()
                .environment(\.satStudioAccessError, accessError)
                .onReceive(NotificationCenter.default.publisher(for: .satStudioRefreshAccess)) { _ in Task { await loadFeatureAccess() } }
                .task(id: session.isShowingCachedWorkspace) { await loadFeatureAccess() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await loadFeatureAccess() } } }
        .onReceive(NotificationCenter.default.publisher(for: .satOpenChatSession)) { note in
            selectedStudio = .chat
            guard let sessionId = note.userInfo?["sessionId"] as? String, !sessionId.isEmpty else { return }
            _ = SATAppNavigation.consumePendingChatSession()
            Task { await openSession(sessionId: sessionId) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .satOpenAgentChat)) { note in
            selectedStudio = .chat
            guard let agentId = note.userInfo?["agentId"] as? String, !agentId.isEmpty else { return }
            if let sessionId = note.userInfo?["sessionId"] as? String,
               let existing = sessions.first(where: { $0.id == sessionId }) {
                openThread(.session(existing))
                return
            }
            Task { await openDirect(agentId: agentId) }
        }

                .navigationDestination(for: ChatThreadTarget.self) { target in
                    ChatThreadView(target: target)
                }
        }
        .satHidesFloatingTabBar(!path.isEmpty)
    }

    private func canUse(_ section: SATChatStudioSection) -> Bool {
        section.enabled(by: featureAccess) && scope == SATWorkspaceScope(session: session)
    }

    private func revoke(_ section: SATChatStudioSection) {
        if section == .imagine { featureAccess?.imagine = false }
        if section == .build { featureAccess?.build = false }
        selectedStudio = selectedStudio.resolved(featureAccess)
    }

    @MainActor
    private func loadFeatureAccess() async {
        let token = UUID(); accessRequest = token
        featureAccess = nil; accessError = nil
        guard !session.isShowingCachedWorkspace else { return }
        guard scope == SATWorkspaceScope(session: session) else { return }
        if session.usePreviewData {
            let args = ProcessInfo.processInfo.arguments
            previewAccessLoads += 1
            if previewAccessLoads == 2, args.contains("--sat-preview-studios-revalidate-fails") {
                accessError = "Couldn’t check studio access."; return
            }
            if args.contains("--sat-preview-studios-unknown") {
                selectedStudio = .chat; accessError = "Couldn’t check studio access."; return
            }
            featureAccess = PlatformFeatureAccess(imagine: !args.contains("--sat-preview-imagine-disabled"), build: !args.contains("--sat-preview-build-disabled"))
            selectedStudio = selectedStudio.resolved(featureAccess)
            return
        }
        guard let api = session.makeTenantAPI() else { accessError = "Workspace not connected"; return }
        do {
            let response = try await api.fetchPlatformMe(usageDetail: false)
            guard !Task.isCancelled, token == accessRequest, scope == SATWorkspaceScope(session: session) else { return }
            guard response.ok else { throw APIError.decode }
            featureAccess = response.featureAccess
            selectedStudio = selectedStudio.resolved(featureAccess)
        } catch {
            guard !Task.isCancelled, token == accessRequest, scope == SATWorkspaceScope(session: session) else { return }
            accessError = "Couldn’t check studio access."
        }
    }

    /// Push after the tap so a swipe-action menu cannot compare a second path type in the same gesture.
    private func openThread(_ target: ChatThreadTarget) {
        DispatchQueue.main.async {
            #if targetEnvironment(macCatalyst)
            if let history { history.open(.chat(target)); return }
            #endif
            path = [target]
        }
    }

    private var hub: some View {
        VStack(spacing: 0) {
            Group {
                if loading && sessions.isEmpty && agents.isEmpty && meetings.isEmpty {
                    SATShimmerStack(rows: 6).padding(.top, 4)
                } else if let error, sessions.isEmpty && agents.isEmpty && meetings.isEmpty {
                    SATEmptyState(
                        icon: "wifi.exclamationmark",
                        title: "Chat unavailable",
                        message: error,
                        actionTitle: "Retry",
                        action: { Task { await reload() } }
                    )
                } else if inbox.channels.isEmpty && inbox.agents.isEmpty && inbox.meetings.isEmpty {
                    SATEmptyState(
                        icon: "bubble.left.and.bubble.right",
                        title: "No conversations yet",
                        message: "Open a direct agent thread, create a channel, or start a meeting from the web.",
                        actionTitle: "Create channel",
                        action: { showNewChannel = true }
                    )
                } else {
                    VStack(spacing: 8) {
                        if let error {
                            HStack {
                                Text(error).font(.caption).foregroundStyle(theme.palette.textMuted)
                                Spacer()
                                Button("Retry") { Task { await reload() } }.font(.caption)
                            }.padding(.horizontal, 16)
                        }
                        inboxList
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .refreshable { await reload(forceProfiles: true) }
        .onChange(of: session.isShowingCachedWorkspace) { wasCached, cached in
            if wasCached && !cached { Task { await reload() } }
        }
        .task {
            await reload()
            if let sessionId = SATAppNavigation.consumePendingChatSession() {
                await openSession(sessionId: sessionId)
            }
        }
        .sheet(isPresented: $showNewChannel) {
            NewChannelSheet(agents: agents) { created in
                upsertSession(created)
                openThread(.session(created))
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(isPresented: $showNewMeeting) {
            NewMeetingSheet(agents: agents) { created in
                upsertMeeting(created)
                openThread(.meeting(created))
            }
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(item: $subchatAgentId) { target in
            NewSubchatSheet(agentId: target.agentId) { created in
                upsertSession(created)
                expandedAgents.insert(target.agentId)
                openThread(.session(created))
            }
            .satModalEnvironments(session: session, theme: theme)
        }
    }

    @ViewBuilder
    private var inboxList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if !inbox.pinned.isEmpty {
                    collapsibleSection(.pinned, title: "Pinned") {
                        ForEach(inbox.pinned) { session in
                            Button {
                                openThread(.session(session))
                            } label: {
                                sessionRow(session)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                threadMenu(session, pinTitle: "Unpin", pinIcon: "pin.slash")
                            }
                        }
                    }
                }

                if !inbox.unread.isEmpty {
                    collapsibleSection(.unread, title: "Unread") {
                        ForEach(inbox.unread) { session in
                            Button {
                                openThread(.session(session))
                            } label: {
                                sessionRow(session, icon: "circle.fill", iconColor: .orange)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                threadMenu(session, pinTitle: "Pin", pinIcon: "pin")
                            }
                        }
                    }
                }

                collapsibleSection(
                    .channels,
                    title: "Channels",
                    trailingAction: { showNewChannel = true },
                    trailingIcon: "plus",
                    trailingAccessibilityLabel: "Create channel"
                ) {
                    if inbox.channels.isEmpty {
                        sectionEmpty("No channels yet. Create one for a shared team thread.")
                    } else {
                        ForEach(inbox.channels) { row in
                            Button {
                                openThread(.session(row.session))
                            } label: {
                                channelRow(row)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                threadMenu(row.session)
                            }
                        }
                    }
                }

                collapsibleSection(.directAgents, title: "Direct agents") {
                    ForEach(inbox.agents) { row in
                        agentSection(row)
                    }
                }

                collapsibleSection(
                    .meetings,
                    title: "Meetings",
                    trailingAction: { showNewMeeting = true },
                    trailingIcon: "plus",
                    trailingAccessibilityLabel: "Create meeting"
                ) {
                    if inbox.meetings.isEmpty {
                        sectionEmpty("No meetings yet. Tap + to schedule one with your agents.")
                    } else {
                        ForEach(inbox.meetings) { meeting in
                            Button {
                                openThread(.meeting(meeting))
                            } label: {
                                meetingRow(meeting)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .satFloatingTabBarContentInset(extra: 16)
        }
    }

    private func isSectionExpanded(_ section: ChatHubSection) -> Bool {
        !collapsedSections.contains(section)
    }

    private func toggleSection(_ section: ChatHubSection) {
        SATHaptics.selection()
        withAnimation(SATMotion.spring) {
            if collapsedSections.contains(section) {
                collapsedSections.remove(section)
            } else {
                collapsedSections.insert(section)
            }
        }
    }

    @ViewBuilder
    private func collapsibleSection<Content: View>(
        _ section: ChatHubSection,
        title: String,
        trailingAction: (() -> Void)? = nil,
        trailingIcon: String = "plus",
        trailingAccessibilityLabel: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let expanded = isSectionExpanded(section)
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title,
                section: section,
                expanded: expanded,
                trailingAction: trailingAction,
                trailingIcon: trailingIcon,
                trailingAccessibilityLabel: trailingAccessibilityLabel
            )
            if expanded {
                content()
            }
        }
    }

    @ViewBuilder
    private func sectionHeader(
        _ title: String,
        section: ChatHubSection,
        expanded: Bool,
        trailingAction: (() -> Void)? = nil,
        trailingIcon: String = "plus",
        trailingAccessibilityLabel: String? = nil
    ) -> some View {
        let p = theme.palette
        HStack(spacing: 8) {
            Button {
                toggleSection(section)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                        .frame(width: 14)
                    Text(title.uppercased())
                        .font(.satCaption2.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Double tap to collapse" : "Double tap to expand")

            if expanded, let trailingAction {
                Button(action: trailingAction) {
                    Image(systemName: trailingIcon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.primaryStrong)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(p.primarySoft.opacity(0.7)))
                }
                .accessibilityLabel(trailingAccessibilityLabel ?? "Add")
            }
        }
    }

    @ViewBuilder
    private func sectionEmpty(_ text: String) -> some View {
        Text(text)
            .font(.satCaption)
            .foregroundStyle(theme.palette.textMuted)
            .padding(.vertical, 4)
    }

    @ViewBuilder
    private func sessionRow(_ session: ChatSession, icon: String? = nil, iconColor: Color? = nil) -> some View {
        let p = theme.palette
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(iconColor ?? p.primaryStrong)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(p.primarySoft))
            } else if let channelId = session.channelId, !channelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("#")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(p.primaryStrong)
            } else {
                agentAvatar(session.agentId ?? "main")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(session.displayTitle(mainAgentName: agents.first(where: { $0.id == "main" })?.displayName ?? "Pip"))
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(session.subtitle)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted)
        }
        .padding(14)
        .background(rowBackground)
    }

    @ViewBuilder
    private func channelRow(_ row: ChatInbox.ChannelRow) -> some View {
        let p = theme.palette
        HStack(spacing: 12) {
            Text("#")
                .font(.title3.weight(.bold))
                .foregroundStyle(p.primaryStrong)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.name)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(row.session.subtitle)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted)
        }
        .padding(14)
        .background(rowBackground)
    }

    @ViewBuilder
    private func agentSection(_ row: ChatInbox.AgentRow) -> some View {
        let p = theme.palette
        let expanded = expandedAgents.contains(row.agentId)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    Task { await openDirect(agentId: row.agentId) }
                } label: {
                    HStack(spacing: 12) {
                        agentAvatar(row.agentId)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.agentId == "main" ? agents.first(where: { $0.id == "main" })?.displayName ?? "Pip" : "@\(row.agentId)")
                                .font(.satSubheadline.weight(.semibold))
                                .foregroundStyle(p.text)
                            Text(row.dmSession?.subtitle ?? "Start direct chat")
                                .font(.satCaption2)
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)

                if !row.subchats.isEmpty {
                    Button {
                        toggleAgent(row.agentId)
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(p.textMuted)
                            .frame(width: 28, height: 28)
                    }
                }

                Button {
                    subchatAgentId = SubchatAgentTarget(agentId: row.agentId)
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.primaryStrong)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(p.primarySoft.opacity(0.7)))
                }
            }
            .padding(14)
            .background(rowBackground)

            if expanded {
                ForEach(row.subchats) { sub in
                    Button {
                        openThread(.session(sub))
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.caption)
                                .foregroundStyle(p.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sub.displayTitle)
                                    .font(.satCaption.weight(.semibold))
                                    .foregroundStyle(p.text)
                                Text(sub.subtitle)
                                    .font(.satCaption2)
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .padding(.leading, 12)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        threadMenu(sub)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func meetingRow(_ meeting: MeetingItem) -> some View {
        let p = theme.palette
        HStack(spacing: 12) {
            Image(systemName: "person.3.fill")
                .font(.title3)
                .foregroundStyle(p.primary)
            VStack(alignment: .leading, spacing: 4) {
                Text(meeting.title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(meeting.displayStatus)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted)
        }
        .padding(14)
        .background(rowBackground)
    }

    @ViewBuilder
    private func agentAvatar(_ agentId: String) -> some View {
        if let agent = agents.first(where: { $0.id.caseInsensitiveCompare(agentId) == .orderedSame }) {
            SATAgentAvatar(agent: agent, size: .large)
        } else {
            SATAgentAvatar(agentId: agentId, size: .large)
        }
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(theme.palette.surface.opacity(0.92))
            .shadow(color: theme.palette.shadowSoft, radius: 8, y: 4)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(theme.palette.border.opacity(0.35), lineWidth: 1)
            )
    }

    @ViewBuilder
    private func threadMenu(_ session: ChatSession, pinTitle: String? = nil, pinIcon: String? = nil) -> some View {
        let pinned = session.isPinned == true
        Button {
            Task { await togglePin(session) }
        } label: {
            Label(pinTitle ?? (pinned ? "Unpin" : "Pin"), systemImage: pinIcon ?? (pinned ? "pin.slash" : "pin"))
        }
        Button(role: .destructive) {
            Task { await deleteSession(session) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func toggleAgent(_ agentId: String) {
        if expandedAgents.contains(agentId) { expandedAgents.remove(agentId) }
        else { expandedAgents.insert(agentId) }
    }

    @MainActor
    private func openDirect(agentId: String) async {
        if let existing = sessions.first(where: { $0.agentId == agentId && $0.isDirectDM }) {
            openThread(.session(existing))
            return
        }
        if session.usePreviewData {
            let dm = ChatSession(
                id: "dm-\(agentId)",
                agentId: agentId,
                title: "@\(agentId)",
                sessionKey: nil,
                channelId: nil,
                channelName: nil,
                mode: "agent_main",
                lastMessageAt: nil,
                lastSnippet: nil,
                updatedAt: nil,
                createdAt: nil,
                isPinned: nil,
                isUnread: nil
            )
            upsertSession(dm)
            openThread(.session(dm))
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        do {
            let created = try await api.createChatSession(agentId: agentId, mode: "agent_main")
            upsertSession(created)
            openThread(.session(created))
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func reload(forceProfiles: Bool = false) async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData {
            sessions = PreviewData.sessions
            agents = PreviewData.agents
            meetings = PreviewData.meetings
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        if let cached = api.cachedChatSessions() {
            sessions = cached
            loading = false
        }
        do {
            async let s = api.fetchChatSessions()
            async let a = api.fetchAgents(forceProfileRefresh: forceProfiles)
            async let m = api.fetchMeetings()
            sessions = try await s
            agents = try await a
            meetings = try await m
        } catch is CancellationError {
            // Retain the newer profile/list state when an older load is superseded.
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func openSession(sessionId: String) async {
        func show(_ chatSession: ChatSession) {
            openThread(.session(chatSession))
        }

        if let existing = sessions.first(where: { $0.id == sessionId }) {
            show(existing)
            return
        }

        if session.usePreviewData {
            return
        }

        guard let api = session.makeTenantAPI() else { return }
        do {
            let detail = try await api.fetchChatSession(id: sessionId)
            upsertSession(detail.session)
            show(detail.session)
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    private func upsertSession(_ session: ChatSession) {
        if let idx = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[idx] = session
        } else {
            sessions.insert(session, at: 0)
        }
    }

    private func upsertMeeting(_ meeting: MeetingItem) {
        if let idx = meetings.firstIndex(where: { $0.id == meeting.id }) {
            meetings[idx] = meeting
        } else {
            meetings.insert(meeting, at: 0)
        }
        collapsedSections.remove(.meetings)
    }

    @MainActor
    private func togglePin(_ sessionToPin: ChatSession) async {
        guard let api = session.makeTenantAPI() else { return }
        let current = sessionToPin.isPinned ?? false
        do {
            let updated = try await api.patchChatSession(id: sessionToPin.id, isPinned: !current)
            withAnimation(SATMotion.springSnappy) {
                upsertSession(updated)
            }
            SATHaptics.success()
        } catch {
            self.error = "Failed to pin: \(UserFacingError.message(for: error))"
            SATHaptics.error()
        }
    }

    @MainActor
    private func deleteSession(_ sessionToDelete: ChatSession) async {
        guard let api = session.makeTenantAPI() else { return }
        do {
            try await api.deleteChatSession(id: sessionToDelete.id)
            withAnimation(SATMotion.easeOut) {
                sessions.removeAll { $0.id == sessionToDelete.id }
            }
            SATHaptics.success()
        } catch {
            self.error = "Failed to delete: \(UserFacingError.message(for: error))"
            SATHaptics.error()
        }
    }
}

private enum ChatHubSection: Hashable {
    case pinned
    case unread
    case channels
    case directAgents
    case meetings
}

private struct SubchatAgentTarget: Identifiable {
    let agentId: String
    var id: String { agentId }
}
