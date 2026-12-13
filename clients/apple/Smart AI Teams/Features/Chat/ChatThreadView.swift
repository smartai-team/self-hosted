import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

private struct ChatThreadNavigationChrome<Toolbar: ToolbarContent>: ViewModifier {
    var enabled: Bool
    var title: String
    @ToolbarContentBuilder var toolbar: () -> Toolbar

    func body(content: Content) -> some View {
        if enabled {
            content
                .navigationBarBackButtonHidden(true)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(content: toolbar)
                .toolbar(.visible, for: .navigationBar)
                .satInteractiveSwipeBack()
        } else {
            content
        }
    }
}

struct ChatThreadView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.satAgentStartup) private var agentStartup
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.satHideFloatingTabBar) private var hideFloatingTabBar
    @Environment(\.satFloatingTabBarInset) private var floatingTabBarInset

    let target: ChatThreadTarget
    /// When the thread sits inside the agent page, keep that page’s back button and menu.
    var embedsInParent: Bool = false

    #if DEBUG
    /// Synthetic history for local performance checks; never replaces a connected workspace.
    var previewHistory: [Bubble]?
    var previewTalkController: SATTalkSessionController?
    var previewVoiceExpanded = false
    #endif

    @State private var messages: [Bubble] = []
    var retainedComposer: SATChatComposerState? = nil
    var closeInWorkspace: (() -> Void)? = nil
    @State private var localComposer = SATChatComposerState()
    private var composer: SATChatComposerState { retainedComposer ?? localComposer }
    @State private var planIndex = SATChatPlanIndex()
    @State private var streaming = false
    @State private var liveRun = ChatRunStreamModel()
    @State private var liveAssistantId: String?
    @State private var loadingHistory = true
    @State private var historyLoadID = UUID()
    @State private var submittedHistoryGeneration = 0
    @State private var loadedSession: ChatSession?
    @State private var checkedResetKey: String?
    @State private var archiveCheckFailed = false
    @State private var archivedKey: String?
    @State private var restoringChat = false
    @State private var turnNotice: String?
    @State private var loadError: String?
    @State private var settledApprovals: [String: SATApprovalDecision] = [:]
    @State private var lastSegmentCount = 0
    @State private var keyboardVisible = false
    @State private var inputFocused = false
    @State private var messageQueue: [String] = []
    @State private var showInfoSheet = false
    @State private var pendingUploads: [PendingChatUpload] = []
    @State private var uploadingFiles = false
    @State private var uploadError: String?
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    #if targetEnvironment(macCatalyst)
    @State private var desktopContext: SATCloudMacComputer?
    #endif
    @State private var showModelPicker = false
    @State private var selectedChatModel: String?
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var pinnedOverride: Bool?

    @State private var agents: [AgentSummary] = []
    @State private var projects: [ProjectItem] = []
    @State private var teams: [TeamItem] = []
    @State private var skillsByAgent: [String: [String]] = [:]
    @State private var planCelebrationSummary: String?
    @State private var copiedToastToken = UUID()
    @State private var showCopiedToast = false
    @State private var inspectSkillContext: SkillDetailContext?
    @State private var channelAddBusyMessageId: String?
    @State private var talkCapability: SATTalkCapability?
    @State private var talkController: SATTalkSessionController?
    @State private var showTalkCall = false
    @State private var talkOwnerIdentity: UUID?
    @State private var talkPresentation = SATTalkCallPresentation()
    @State private var agentToOpenFromInfo: String?

    private var latestAgentPlan: SATChatTaskList? { planIndex.latestAgentPlan }
    private var recordedActionPlans: [SATChatRecordedPlan] { planIndex.recordedActionPlans }

    private func refreshPlanIndex() {
        let sources = messages.filter { $0.role == .assistant }.map { bubble in
            SATChatPlanIndex.Source(id: bubble.id, author: bubble.author, texts: actionPlanSourceTexts(for: bubble))
        }
        planIndex.update(sources)
    }

    private func actionPlanSourceTexts(for bubble: Bubble) -> [String] {
        var texts: [String] = []
        if !bubble.text.isEmpty { texts.append(bubble.text) }
        for segment in bubble.runSegments {
            if case .text(_, let content) = segment, !content.isEmpty {
                texts.append(content)
            }
        }
        if bubble.id == liveAssistantId {
            for segment in liveRun.segments {
                if case .text(_, let content) = segment, !content.isEmpty {
                    texts.append(content)
                }
            }
        }
        return texts
    }

    private let bottomAnchor = "thread-bottom"
    private var bubbleMaxWidth: CGFloat {
        horizontalSizeClass == .regular ? 420 : 320
    }

    /// Reserve space above the floating tab bar when it is still visible (NavigationStack may not inherit parent insets).
    private var composerTabBarClearance: CGFloat {
        hideFloatingTabBar ? 0 : floatingTabBarInset
    }

    struct Bubble: Identifiable, Equatable {
        enum Role { case user, assistant, system }
        let id: String
        let role: Role
        var text: String
        var author: String?
        var runtimeTrace: [ChatTraceItem] = []
        var runSegments: [ChatRunSegment] = []
        var isVoiceTranscript = false
        var voiceCallEvent: SATTalkCallEvent?
    }

    private struct PendingChatUpload: Identifiable, Equatable {
        let id: String
        let name: String
        let size: Int
        let path: String
        let uploadedAt: String
        let thumbnailData: Data?
    }

    private struct ChatUploadAttachment: Identifiable, Equatable {
        let id: String
        let name: String
        let sizeLabel: String
        let path: String
    }

    struct ChannelNonMemberAddAction: Equatable {
        let messageId: String
        let agentIds: [String]
        let channelId: String
        let channelName: String
    }

    private var navigationTitle: String {
        switch target {
        case .session(let s):
            return s.displayTitle(mainAgentName: rosterAgent(matching: "main")?.displayName ?? "Pip")
        case .meeting(let m): return m.title
        }
    }

    private var composerPlaceholder: String {
        switch target {
        case .session: "Message your agent…"
        case .meeting: "Message the meeting…"
        }
    }

    private var agentHandlesForCommands: [String] {
        let ids = agentIdsForCommands
        guard !ids.contains(where: { $0.lowercased() == "pip" }) else { return ids }
        return ids.flatMap { $0 == "main" ? ["pip", "main"] : [$0] }
    }

    private var agentIdsForCommands: [String] {
        let roster = agents.map(\.id)
        switch target {
        case .session(let session):
            if let agentId = session.agentId?.trimmingCharacters(in: .whitespacesAndNewlines), !agentId.isEmpty {
                return Array(Set(roster + [agentId])).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            }
            return roster
        case .meeting(let meeting):
            let participants = (meeting.participantIds ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.lowercased() != "human" }
            return Array(Set(roster + participants)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
    }

    private var scopedSkillAgentIds: [String] {
        switch target {
        case .session(let session):
            let agentId = session.agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return agentId.isEmpty ? [] : [agentId]
        case .meeting(let meeting):
            return (meeting.participantIds ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.lowercased() != "human" }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
    }

    private var needsArchiveCheck: Bool {
        guard !appSession.usePreviewData, let session = currentSession else { return false }
        return archivedKey == nil && session.needsResetStatus(after: checkedResetKey)
    }

    private var canStartTalk: Bool {
        guard archivedKey == nil, !needsArchiveCheck, !appSession.isShowingCachedWorkspace, agentStartup?.blocksExecution != true, !streaming, !showTalkCall, messageQueue.isEmpty,
              talkController == nil || (talkController?.phase == .ended && talkController?.savingCount == 0 && talkController?.hasSaveWarning == false),
              let session = currentSession,
              session.isDirectDM,
              !normalizedAgentId(session.agentId).isEmpty else { return false }
        return talkCapability?.enabled == true
    }

    private var voiceBlocksText: Bool { talkController?.phase.isActive == true || talkController?.phase == .idle }

    private var displayedMessages: [Bubble] {
        SATTalkChatProjection.merge(history: messages, captions: talkController?.transcripts ?? [],
                                    agentID: talkController?.agent.id, startMarkerID: talkController?.callStartMarkerID)
    }

    private func chatSymbol(_ preferred: String, fallback: String) -> String {
        UIImage(systemName: preferred) == nil ? fallback : preferred
    }

    var body: some View {
        #if DEBUG
        let _ = SATChatRenderDiagnostics.recordBody()
        #endif
        let p = theme.palette
        let rows = displayedMessages
        VStack(spacing: 0) {
            if loadingHistory && rows.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if let loadError {
                                historyWarningBanner(loadError)
                            }
                            ForEach(rows) { bubble in
                                bubbleRow(bubble)
                                    .id(bubble.id)
                            }
                            Color.clear.frame(height: 1).id(bottomAnchor)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onChange(of: talkController?.transcripts) { _, _ in
                        if !showTalkCall { scrollToBottom(proxy, animated: false) }
                    }
                    .onChange(of: messages.count) { _, _ in
                        scrollToBottom(proxy, animated: true)
                    }
                    .onChange(of: streaming) { _, isOn in
                        if isOn {
                            scrollToBottom(proxy, animated: true)
                        } else if archivedKey == nil && !needsArchiveCheck && turnNotice == nil && !messageQueue.isEmpty {
                            let next = messageQueue.removeFirst()
                            Task { await sendMessage(next, skipBubble: true) }
                        } else if !messageQueue.isEmpty {
                            composer.text = (messageQueue + [composer.text]).filter { !$0.isEmpty }.joined(separator: "\n\n")
                            messageQueue.removeAll()
                        }
                    }
                    .onChange(of: liveRun.scrollTick) { _, _ in
                        refreshPlanIndex()
                        let segmentCount = liveRun.segments.count
                        let newSegment = segmentCount > lastSegmentCount
                        lastSegmentCount = segmentCount
                        scrollToBottom(proxy, animated: newSegment)
                    }
                    .onChange(of: inputFocused) { _, focused in
                        if focused { scrollToBottom(proxy, animated: true) }
                    }
                    .onChange(of: keyboardVisible) { _, visible in
                        if visible { scrollToBottom(proxy, animated: true) }
                    }
                    .onChange(of: loadingHistory) { _, isLoading in
                        guard !isLoading, !messages.isEmpty else { return }
                        scrollToBottomAfterLayout(proxy, animated: false)
                    }
                    .onAppear {
                        guard !messages.isEmpty else { return }
                        scrollToBottomAfterLayout(proxy, animated: false)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let talkController, !showTalkCall {
                    SATTalkCompactBar(controller: talkController, onExpand: { expandTalk() },
                                      onEnd: {
                        Task {
                            let closingControls = talkController.phase == .ended
                            await talkController.end()
                            await loadHistory()
                            guard self.talkController === talkController, talkController.savingCount == 0,
                                  !talkController.hasSaveWarning, loadError == nil,
                                  SATTalkChatProjection.containsFinalCaptions(talkController.transcripts, in: messages),
                                  !talkController.callMarkerUnconfirmed || closingControls else { return }
                            self.talkController = nil
                        }
                    })
                }
                if let archivedKey, let session = currentSession {
                    HStack {
                        Text("This chat is archived.")
                        Spacer()
                        Button(restoringChat ? "Restoring…" : "Restore chat") {
                            Task { await restoreChat(session: session, key: archivedKey) }
                        }.disabled(restoringChat || appSession.isShowingCachedWorkspace)
                    }
                    .font(.satSubheadline).padding(.horizontal).padding(.vertical, 8)
                }
                if needsArchiveCheck {
                    HStack {
                        Text(archiveCheckFailed ? "Couldn’t check whether this chat is active." : "Checking chat status…")
                        if archiveCheckFailed {
                            Spacer()
                            Button("Retry") { Task { await loadHistory() } }
                        }
                    }
                    .font(.satCaption).padding(.horizontal)
                }
                if let turnNotice {
                    Text(turnNotice).font(.satCaption).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal).accessibilityLabel(turnNotice)
                }
                #if targetEnvironment(macCatalyst)
                if let chat = currentSession, archivedKey == nil, !needsArchiveCheck, !appSession.usePreviewData {
                    Button {
                        desktopContext = SATCloudMacComputer(app: appSession, chat: chat, identity: appSession.tenantSessionIdentity)
                    } label: {
                        Label("Use this Mac", systemImage: "desktopcomputer")
                    }
                    .disabled(streaming || appSession.isShowingCachedWorkspace || appSession.isBiometricLocked)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                }
                #endif
                composerBar
                    .background {
                        Rectangle()
                            .fill(.ultraThinMaterial)
                            .overlay(p.surface.opacity(0.88))
                    }
                if composerTabBarClearance > 0 {
                    Color.clear.frame(height: composerTabBarClearance)
                }
            }
        }
        .onChange(of: messages, initial: true) { _, _ in refreshPlanIndex() }
        .onChange(of: liveAssistantId) { _, _ in refreshPlanIndex() }
        .onChange(of: appSession.voiceSessionIdentity) { _, _ in
            let oldCall = talkController
            talkController = nil
            selectedChatModel = nil
            showTalkCall = false
            Task { await oldCall?.end() }
        }
        .satHidesFloatingTabBar(inputFocused || keyboardVisible)
        .satTracksKeyboardVisible($keyboardVisible)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, streaming {
                // Return from background while streaming.
                // The run loop will attempt recovery if the connection was lost.
            }
        }
        .modifier(ChatThreadNavigationChrome(enabled: !embedsInParent, title: navigationTitle) {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    SATHaptics.light()
                    if let closeInWorkspace { closeInWorkspace() } else { dismiss() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                        Text("Chat")
                            .font(.satSubheadline.weight(.semibold))
                    }
                }
                .accessibilityLabel("Back to chat")
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    if case .session(let s) = target {
                        let isPinned = pinnedOverride ?? (s.isPinned == true)
                        Button {
                            Task { await togglePin(s) }
                        } label: {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(isPinned ? theme.palette.primaryStrong : theme.palette.textMuted)
                        }
                        .accessibilityLabel(isPinned ? "Unpin chat" : "Pin chat")


                    }

                    Button {
                        SATHaptics.light()
                        showInfoSheet = true
                    } label: {
                        Image(systemName: chatInfoHasSavedPlans ? "info.circle.fill" : "info.circle")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("Chat info")
                    .accessibilityValue(chatInfoAccessibilityValue)
                }
            }
        })
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if showCopiedToast {
                    copiedToast
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let summary = planCelebrationSummary {
                    SATChatPlanCelebrationBanner(summary: summary)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.top, 8)
        }
        .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: showCopiedToast)
        .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: planCelebrationSummary)
        #if targetEnvironment(macCatalyst)
        .sheet(item: $desktopContext, onDismiss: { Task { await loadHistory() } }) { context in
            SATMacComputerView(task: composer.text.isEmpty ? (messages.last { $0.role == .user }?.text ?? "") : composer.text, destination: "workspace AI",
                shareDescription: "Sharing sends this window image to the workspace planner for one proposal.",
                recoveryKey: [appSession.cpUser?.email ?? "", appSession.tenantBaseURL?.absoluteString ?? "", context.chat.id].joined(separator: "|"),
                taskPlanner: context.taskProposal, visualTaskPlanner: context.proposal,
                plannerDescription: "Your workspace AI receives the relevant text and can request this window image. Only the result is added to chat.",
                isCurrent: { context.isCurrent && currentSession?.id == context.chat.id },
                propose: context.proposal) { result in
                    Task {
                        do {
                            guard context.isCurrent, let api = appSession.makeTenantAPI() else { throw CancellationError() }
                            try await api.appendDesktopResult(sessionId: context.chat.id, text: result)
                        } catch { turnNotice = result + " The workspace could not save the confirmation." }
                    }
                }
        }
        .onChange(of: appSession.tenantSessionIdentity) { _, _ in desktopContext = nil }
        .onChange(of: appSession.isBiometricLocked) { _, locked in if locked { desktopContext = nil } }
        .onChange(of: currentSession?.id) { _, _ in desktopContext = nil }
        #endif
        .sheet(isPresented: $showInfoSheet, onDismiss: {
            guard let id = agentToOpenFromInfo else { return }
            agentToOpenFromInfo = nil
            SATAppNavigation.openMentionedAgent(id: id)
        }) {
            ChatInfoSheet(
                target: target,
                agents: agents,
                agentPlan: latestAgentPlan,
                actionPlans: recordedActionPlans,
                onReset: { Task { await sendMessage("/reset") } },
                onSummarize: { Task { await sendMessage("/summarize") } },
                onAgentClick: { agent in
                    agentToOpenFromInfo = agent.id
                }
            )
            .satModalEnvironments(session: appSession, theme: theme)
        }
        .sheet(item: $inspectSkillContext) { context in
            SkillDetailSheet(context: context)
                .satModalEnvironments(session: appSession, theme: theme)
        }
        .fullScreenCover(isPresented: $showTalkCall, onDismiss: {
            // Dismissing the presentation does not retire the call or microphone.
            if talkController?.phase == .ended { Task { await loadHistory() } }
        }) {
            if let talkController {
                SATTalkCallView(controller: talkController, continueInText: {
                    showTalkCall = false
                    inputFocused = false
                }, onUnexpectedExit: { preserveTalkCaptions(talkController) }, presentation: talkPresentation)
                .satModalEnvironments(session: appSession, theme: theme)
            }
        }
        .onDisappear {
            // A full-screen call temporarily covers chat; leaving the actual thread ends it.
            guard !showTalkCall else { return }
            let call = talkController
            if let call { preserveTalkCaptions(call) }
            Task { await call?.end() }
        }
        .onChange(of: currentSession?.id) { _, _ in
            checkedResetKey = nil
            archiveCheckFailed = false
            archivedKey = currentSession?.archivedRuntimeKey
            turnNotice = nil
            let call = talkController
            if let call { preserveTalkCaptions(call) }
            talkController = nil
            showTalkCall = false
            Task { await call?.end() }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItems,
                      maxSelectionCount: 6, matching: .images)
        .sheet(isPresented: $showModelPicker) {
            SATChatModelPicker(selectedModel: $selectedChatModel)
                .satModalEnvironments(session: appSession, theme: theme)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            Task { await handleFileImport(result) }
        }
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            selectedPhotoItems = []
            Task { await uploadPhotoItems(items) }
        }
        .task {
            if talkController == nil, let id = currentSession?.id {
                talkController = appSession.recoverTalkCaptions(chatSessionID: id)
                if talkController != nil { talkOwnerIdentity = appSession.voiceSessionIdentity }
            }
            #if DEBUG
            if appSession.usePreviewData, let previewTalkController {
                talkController = previewTalkController
                previewTalkController.startIfNeeded()
                showTalkCall = previewVoiceExpanded
            }
            #endif
            await loadHistory()
            await loadComposerCatalog()
            await loadTalkCapability()
        }
        .onChange(of: appSession.isShowingCachedWorkspace) { wasCached, cached in
            if wasCached && !cached {
                Task { await loadHistory(); await loadComposerCatalog(); await loadTalkCapability() }
            }
        }
    }

    @ViewBuilder
    private func bubbleRow(_ bubble: Bubble) -> some View {
        if let event = bubble.voiceCallEvent {
            Label(event.label, systemImage: event.symbol)
                .font(.satCaption)
                .foregroundStyle(theme.palette.textMuted)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(theme.palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(theme.palette.border))
                .frame(maxWidth: .infinity)
        } else if bubble.role == .system {
            systemBubbleView(bubble)
        } else if bubble.id == liveAssistantId, streaming {
            liveAssistantBubble(bubble)
        } else {
            bubbleView(bubble)
        }
    }

    @ViewBuilder
    private func systemBubbleView(_ bubble: Bubble) -> some View {
        let action = channelNonMemberAddAction(for: bubble)
        SystemBubbleView(
            bubble: bubble,
            theme: theme,
            addAction: action,
            isAdding: channelAddBusyMessageId == bubble.id,
            onAddAgent: { action in
                Task { await addAgentsToChannel(action) }
            }
        )
    }

    @ViewBuilder
    private func historyWarningBanner(_ message: String) -> some View {
        let p = theme.palette
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: chatSymbol("arrow.clockwise.circle", fallback: "arrow.clockwise"))
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(p.primaryStrong)
            VStack(alignment: .leading, spacing: 4) {
                Text("Couldn’t load recent messages")
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(message)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Retry") {
                Task { await loadHistory() }
            }
            .font(.satCaption.weight(.semibold))
            .foregroundStyle(p.primaryStrong)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.surface.opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(p.border.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private var composerBar: some View {
        SATChatComposerBar(
            state: composer,
            inputFocused: $inputFocused,
            composerPlaceholder: composerPlaceholder,
            streaming: streaming,
            hasQueuedMessages: !messageQueue.isEmpty,
            uploadingFiles: uploadingFiles,
            showTalkCall: showTalkCall || voiceBlocksText,
            voiceAvailable: talkCapability?.enabled == true || talkController != nil,
            canUseVoice: talkController != nil || canStartTalk,
            canSubmit: !appSession.isShowingCachedWorkspace && archivedKey == nil && !needsArchiveCheck,
            submitDisabledHint: needsArchiveCheck ? "Check chat status before sending." : archivedKey == nil ? "Reconnect to send. You can keep writing your draft." : "Restore this chat to send.",
            onVoice: {
                if talkController != nil { expandTalk(); inputFocused = false }
                else if let session = currentSession { startTalk(session: session) }
            },
            hasPendingUploads: !pendingUploads.isEmpty,
            uploadError: uploadError,
            agentIdsForCommands: agentHandlesForCommands,
            projects: projects,
            teams: teams,
            scopedSkillAgentIds: scopedSkillAgentIds,
            skillsByAgent: skillsByAgent,
            onSend: { await send() },
            onInspectSkill: { inspectSkillContext = $0 },
            attachments: { attachmentButtons },
            uploads: { pendingUploadsStrip }
        )
    }

    @ViewBuilder
    private var attachmentButtons: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
                .disabled(uploadingFiles || appSession.isShowingCachedWorkspace)
            Button("Files", systemImage: "paperclip") { showFileImporter = true }
                .disabled(uploadingFiles || appSession.isShowingCachedWorkspace)
            Divider()
            if currentSession != nil {
                Button("Model · \(selectedChatModel.map { $0 == "__auto__" ? "Auto" : SATChatModels.displayTitle(for: $0) } ?? "Agent default")",
                       systemImage: "sparkles") { showModelPicker = true }
                    .disabled(streaming || !messageQueue.isEmpty || voiceBlocksText || appSession.isShowingCachedWorkspace)
            }
            Button("Mention teammate", systemImage: "at") { insertComposerTrigger("@") }
            Button("Use a skill", systemImage: "wand.and.stars") { insertComposerTrigger("/") }
            Button("Add project context", systemImage: "folder") { insertComposerTrigger("//") }
        } label: {
            Image(systemName: uploadingFiles ? "arrow.triangle.2.circlepath" : "plus")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(theme.palette.text)
                .frame(width: 44, height: 44)
                .background(theme.palette.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Attachments and chat options")
    }

    private func insertComposerTrigger(_ trigger: String) {
        if !composer.text.isEmpty && !composer.text.hasSuffix(" ") { composer.text += " " }
        composer.text += trigger
        composer.caret = composer.text.count
        composer.commandMode = trigger == "@" ? .agent : trigger == "//" ? .project : .skill
        composer.commandQuery = ""
        composer.commandStart = composer.text.count - trigger.count
        composer.commandIndex = 0
        inputFocused = true
    }

    @ViewBuilder
    private var pendingUploadsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingUploads) { upload in
                    pendingUploadTile(upload)
                }
            }
            .padding(.vertical, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func pendingUploadTile(_ upload: PendingChatUpload) -> some View {
        let p = theme.palette
        ZStack(alignment: .topTrailing) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(p.surfaceMuted.opacity(0.92))

                if let thumbnailData = upload.thumbnailData, let image = UIImage(data: thumbnailData) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 76)
                        .clipped()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: uploadIcon(for: upload.name))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(p.primaryStrong)
                        Text(formatBytes(upload.size))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                LinearGradient(
                    colors: [.black.opacity(0.62), .black.opacity(0)],
                    startPoint: .bottom,
                    endPoint: .center
                )

                Text(upload.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 5)
            }
            .frame(width: 76, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(p.border.opacity(0.35), lineWidth: 1)
            )

            Button {
                pendingUploads.removeAll { $0.id == upload.id }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(.black.opacity(0.68)))
            }
            .buttonStyle(.plain)
            .padding(4)
            .accessibilityLabel("Remove \(upload.name)")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(upload.name), \(formatBytes(upload.size))")
    }

    @ViewBuilder
    private func liveAssistantBubble(_ bubble: Bubble) -> some View {
        let p = theme.palette
        HStack(alignment: .bottom, spacing: 8) {
            agentAvatar(for: bubble)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 8) {
                    if let author = bubble.author, !author.isEmpty {
                        Text(authorLabel(author))
                            .font(.satCaption2.weight(.semibold))
                            .foregroundStyle(p.primaryStrong)
                    }
                    SATChatRunTimeline(
                        segments: liveRun.segments,
                        traces: bubble.runtimeTrace,
                        isStreaming: true,
                        defaultAgentId: bubble.author,
                        artifactBaseURL: appSession.tenantBaseURL,
                        onInteractiveSubmit: { message in
                            Task { await sendMessage(message) }
                        },
                        settledApprovals: settledApprovals,
                        onApproval: { approval, decision in
                            await resolveApproval(approval, decision: decision, sourceBubbleId: bubble.id)
                        }
                    )
                    .animation(SATMotion.springSnappy, value: liveRun.segments.count)
                }
                .frame(maxWidth: bubbleMaxWidth, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(assistantBubbleBackground)

                copyButton(text: liveRun.streamedText, alignment: .leading)
            }
            Spacer(minLength: 36)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func bubbleView(_ bubble: Bubble) -> some View {
        if bubble.role == .user {
            userBubbleView(bubble)
        } else {
            assistantBubbleView(bubble)
        }
    }

    private var voiceTranscriptBadge: some View {
        Label("Voice", systemImage: "waveform")
            .font(.satCaption2)
            .foregroundStyle(theme.palette.textMuted)
    }

    @ViewBuilder
    private func userBubbleView(_ bubble: Bubble) -> some View {
        let p = theme.palette
        let parsedUploads = extractChatUploadAttachments(from: bubble.text)
        let visibleText = parsedUploads.cleanText
        HStack(alignment: .bottom, spacing: 8) {
            Spacer(minLength: 36)
            VStack(alignment: .trailing, spacing: 6) {
                if bubble.isVoiceTranscript { voiceTranscriptBadge }
                VStack(alignment: .trailing, spacing: 10) {
                    if !visibleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        SATChatMarkdownText(markdown: visibleText, style: .user, linkAgentMentions: true)
                    }
                    if !parsedUploads.uploads.isEmpty {
                        submittedUploadsStrip(parsedUploads.uploads)
                    }
                }
                .frame(maxWidth: bubbleMaxWidth, alignment: .trailing)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [p.primary, p.primaryStrong],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: p.shadowSoft, radius: 8, y: 3)
                )
                .accessibilityLabel("You: \(visibleText)")

                copyButton(text: visibleText, alignment: .trailing)
            }
            userAvatar
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder
    private func submittedUploadsStrip(_ uploads: [ChatUploadAttachment]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 76), spacing: 8)], alignment: .trailing, spacing: 8) {
            ForEach(uploads) { upload in
                submittedUploadTile(upload)
            }
        }
        .frame(maxWidth: bubbleMaxWidth, alignment: .trailing)
    }

    @ViewBuilder
    private func submittedUploadTile(_ upload: ChatUploadAttachment) -> some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.12))

            VStack(spacing: 6) {
                Image(systemName: uploadIcon(for: upload.name))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                Text(upload.sizeLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LinearGradient(
                colors: [.black.opacity(0.52), .black.opacity(0)],
                startPoint: .bottom,
                endPoint: .center
            )

            Text(upload.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.bottom, 5)
        }
        .frame(width: 76, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.22), lineWidth: 1)
        )
        .accessibilityLabel("\(upload.name), \(upload.sizeLabel)")
    }

    @ViewBuilder
    private func assistantBubbleView(_ bubble: Bubble) -> some View {
        let p = theme.palette
        let persistedSegments = persistedTimelineSegments(for: bubble)
        let parsedMessage = SATChatApprovals.extract(from: bubble.text)
        let timelineHasText = persistedSegments.contains { segment in
            if case .text(_, let content) = segment {
                return !SATChatApprovals.extract(from: content).cleanText.isEmpty
            }
            return false
        }
        let timelineHasApprovals = persistedSegments.contains { segment in
            if case .text(_, let content) = segment {
                return content.contains(SATChatApprovals.startMarker)
            }
            return false
        }
        HStack(alignment: .bottom, spacing: 8) {
            agentAvatar(for: bubble)
            VStack(alignment: .leading, spacing: 6) {
                if bubble.isVoiceTranscript { voiceTranscriptBadge }
                VStack(alignment: .leading, spacing: 4) {
                    if let author = bubble.author, !author.isEmpty {
                        Text(authorLabel(author))
                            .font(.satCaption2.weight(.semibold))
                            .foregroundStyle(p.primaryStrong)
                    }
                    if !persistedSegments.isEmpty {
                        SATChatRunTimeline(
                            segments: persistedSegments,
                            traces: bubble.runtimeTrace,
                            isStreaming: false,
                            defaultAgentId: bubble.author,
                            artifactBaseURL: appSession.tenantBaseURL,
                            onInteractiveSubmit: { message in
                                Task { await sendMessage(message) }
                            },
                            settledApprovals: settledApprovals,
                            onApproval: { approval, decision in
                                await resolveApproval(approval, decision: decision, sourceBubbleId: bubble.id)
                            }
                        )
                    } else {
                        let artifacts = SATChatArtifacts.collect(segments: [], traces: bubble.runtimeTrace)
                        if !artifacts.isEmpty {
                            SATChatArtifactStrip(artifacts: artifacts, baseURL: appSession.tenantBaseURL) { url in
                                SATChatLinks.present(url)
                            }
                        }
                    }
                    if persistedSegments.isEmpty || !timelineHasText {
                        SATAgentRichContentView(
                            text: bubble.text.contains(SATChatApprovals.startMarker) ? parsedMessage.cleanText : bubble.text,
                            style: .assistant,
                            defaultAgentId: bubble.author,
                            isStreaming: false,
                            onInteractiveSubmit: { message in
                                Task { await sendMessage(message) }
                            }
                        )
                    }
                    if !timelineHasApprovals, !parsedMessage.approvals.isEmpty {
                        SATChatApprovalList(
                            approvals: parsedMessage.approvals,
                            settled: settledApprovals,
                            disabled: streaming
                        ) { approval, decision in
                            await resolveApproval(approval, decision: decision, sourceBubbleId: bubble.id)
                        }
                    }
                }
                .frame(maxWidth: bubbleMaxWidth, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(assistantBubbleBackground)

                copyButton(text: bubble.text, alignment: .leading)
            }
            Spacer(minLength: 36)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func persistedTimelineSegments(for bubble: Bubble) -> [ChatRunSegment] {
        if !bubble.runSegments.isEmpty { return bubble.runSegments }
        guard !bubble.runtimeTrace.isEmpty else { return [] }
        return [.activity(id: "activity_\(bubble.id)", items: bubble.runtimeTrace)]
    }

    private var copiedToast: some View {
        let p = theme.palette
        return Label("Copied", systemImage: "checkmark.circle.fill")
            .font(.satFootnote.weight(.semibold))
            .foregroundStyle(p.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule(style: .continuous).fill(p.surface.opacity(0.88)))
                    .overlay(Capsule(style: .continuous).stroke(p.border.opacity(0.35), lineWidth: 1))
                    .shadow(color: p.shadowSoft, radius: 12, y: 4)
            )
            .accessibilityLabel("Copied")
    }

    private func showCopiedConfirmation() {
        let token = UUID()
        copiedToastToken = token
        withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
            showCopiedToast = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            guard copiedToastToken == token else { return }
            withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                showCopiedToast = false
            }
        }
    }

    @ViewBuilder
    private func copyButton(text: String, alignment: Alignment) -> some View {
        let p = theme.palette
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            Button {
                UIPasteboard.general.string = text
                showCopiedConfirmation()
                SATHaptics.success()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.textMuted)
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy message")
            .frame(maxWidth: bubbleMaxWidth, alignment: alignment)
        }
    }

    private var chatInfoHasSavedPlans: Bool {
        latestAgentPlan != nil || !recordedActionPlans.isEmpty
    }

    private var chatInfoAccessibilityValue: String {
        var parts: [String] = []
        if latestAgentPlan != nil { parts.append("Agent plan") }
        if !recordedActionPlans.isEmpty {
            parts.append("\(recordedActionPlans.count) action plans")
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func agentAvatar(for bubble: Bubble) -> some View {
        let id = agentId(for: bubble)
        if let agent = rosterAgent(matching: id) {
            SATAgentAvatar(agent: agent, size: .small)
        } else {
            SATAgentAvatar(agentId: id, size: .small)
        }
    }

    private func authorLabel(_ author: String) -> String {
        guard normalizedAgentId(author).lowercased() == "main" else { return author }
        return rosterAgent(matching: "main")?.displayName ?? "Pip"
    }

    private func rosterAgent(matching raw: String) -> AgentSummary? {
        let key = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
        guard !key.isEmpty else { return nil }
        if let match = agents.first(where: { $0.id.caseInsensitiveCompare(key) == .orderedSame }) {
            return match
        }
        return agents.first { agent in
            agent.displayName.caseInsensitiveCompare(key) == .orderedSame
                || agent.name?.caseInsensitiveCompare(key) == .orderedSame
        }
    }

    private func agentId(for bubble: Bubble) -> String {
        let author = bubble.author?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression) ?? ""
        if !author.isEmpty, author.lowercased() != "system" {
            return author
        }
        if case .session(let session) = target,
           let sessionAgentId = session.agentId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sessionAgentId.isEmpty {
            return sessionAgentId
        }
        return "ai"
    }

    private var currentSession: ChatSession? {
        if case .session(let session) = target { return loadedSession?.id == session.id ? loadedSession : session }
        return nil
    }

    private func normalizedAgentId(_ raw: String?) -> String {
        (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
    }

    private func uniqueAgentIds(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in ids {
            let id = normalizedAgentId(raw)
            guard !id.isEmpty else { continue }
            let key = id.lowercased()
            guard seen.insert(key).inserted else { continue }
            out.append(id)
        }
        return out
    }

    private func channelMemberIds(for session: ChatSession) -> [String] {
        let configured = uniqueAgentIds(session.channelMemberAgentIds ?? [])
        if !configured.isEmpty { return configured }
        let fallback = normalizedAgentId(session.agentId)
        return fallback.isEmpty ? [] : [fallback]
    }

    private func agentMentions(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "@([A-Za-z][A-Za-z0-9-]*)") else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)
        return uniqueAgentIds(matches.compactMap { match in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
            let id = String(text[range])
            return id.lowercased() == "all" ? nil : id
        })
    }

    private func channelNonMemberAddAction(for bubble: Bubble) -> ChannelNonMemberAddAction? {
        guard bubble.role == .system || bubble.author?.lowercased() == "system" else { return nil }
        guard let session = currentSession, session.isChannel else { return nil }
        let text = bubble.text
        guard text.range(of: "not currently in", options: .caseInsensitive) != nil,
              text.range(of: "Add", options: .caseInsensitive) != nil else {
            return nil
        }
        let currentMembers = Set(channelMemberIds(for: session).map { $0.lowercased() })
        let missing = agentMentions(in: text).filter { !currentMembers.contains($0.lowercased()) }
        guard !missing.isEmpty else { return nil }
        let channelId = (session.channelId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channelId.isEmpty else { return nil }
        let channelName = (session.channelName ?? session.title ?? channelId)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^#+", with: "", options: .regularExpression)
        return ChannelNonMemberAddAction(
            messageId: bubble.id,
            agentIds: missing,
            channelId: channelId,
            channelName: channelName.isEmpty ? "channel" : channelName
        )
    }

    @MainActor
    private func addAgentsToChannel(_ action: ChannelNonMemberAddAction) async {
        guard let api = appSession.makeTenantAPI(), let session = currentSession else { return }
        channelAddBusyMessageId = action.messageId
        loadError = nil
        do {
            let nextMembers = uniqueAgentIds(channelMemberIds(for: session) + action.agentIds)
            _ = try await api.updateChatChannelMembers(channelId: action.channelId, memberAgentIds: nextMembers)
            let names = action.agentIds.map { "@\($0)" }.joined(separator: ", ")
            let confirmation = "\(names) added to #\(action.channelName) channel by you."
            if let idx = messages.firstIndex(where: { $0.id == action.messageId }) {
                messages[idx].text = confirmation
            }
            _ = try? await api.updateChatMessageText(sessionId: session.id, messageId: action.messageId, text: confirmation)
            try? await reloadSessionThread(session: session)
            SATHaptics.success()
        } catch {
            loadError = UserFacingError.message(for: error)
            SATHaptics.error()
        }
        channelAddBusyMessageId = nil
    }

    private var userAvatar: some View {
        let p = theme.palette
        return Circle()
            .fill(
                LinearGradient(
                    colors: [p.primary.opacity(0.85), p.primaryStrong],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 28, height: 28)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("You")
    }

    private var assistantBubbleBackground: some View {
        let p = theme.palette
        return RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(p.surface)
            .shadow(color: p.shadowSoft, radius: 5, y: 3)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(p.border.opacity(0.4), lineWidth: 1)
            )
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(SATMotion.springSnappy) {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchor, anchor: .bottom)
        }
    }

    /// LazyVStack may not be laid out yet when history first appears — defer one frame.
    private func scrollToBottomAfterLayout(_ proxy: ScrollViewProxy, animated: Bool) {
        Task { @MainActor in
            scrollToBottom(proxy, animated: animated)
            try? await Task.sleep(for: .milliseconds(50))
            scrollToBottom(proxy, animated: false)
        }
    }

    @MainActor
    private func loadHistory() async {
        guard !streaming, messageQueue.isEmpty, talkController?.phase.isActive != true else { return }
        let loadID = UUID(); historyLoadID = loadID
        let submission = submittedHistoryGeneration
        func isCurrent() -> Bool {
            historyLoadID == loadID && submittedHistoryGeneration == submission && !streaming && messageQueue.isEmpty
                && talkController?.phase.isActive != true && !Task.isCancelled
        }
        loadingHistory = true
        loadError = nil
        defer { loadingHistory = false }

        switch target {
        case .session(let session):
            if appSession.usePreviewData {
                #if DEBUG
                if let previewHistory {
                    messages = previewHistory
                    return
                }
                #endif
                messages = [
                    Bubble(id: "w1", role: .assistant, text: "I'm on your team. Ask for a status update, draft, or next step.", author: session.agentId)
                ]
                return
            }
            guard let api = appSession.makeTenantAPI() else {
                loadError = "Workspace not connected"
                return
            }
            if let cached = api.cachedChatSession(id: session.id) {
                archivedKey = cached.session.archivedRuntimeKey
                messages = sessionBubbles(from: cached.messages, session: session)
                loadingHistory = false
            }
            do {
                let detail = try await api.fetchChatSession(id: session.id)
                guard isCurrent() else { return }
                messages = sessionBubbles(from: detail.messages, session: session)
                loadingHistory = false
                await checkArchiveBinding(detail.session, api: api, isCurrent: isCurrent)
            } catch is CancellationError { return }
            catch let err {
                guard isCurrent() else { return }
                if needsArchiveCheck { archiveCheckFailed = true }
                if let status = (err as? APIError)?.statusCode, [401, 403, 404].contains(status) { messages = [] }
                loadError = UserFacingError.message(for: err)
            }

        case .meeting(let meeting):
            if appSession.usePreviewData {
                messages = (meeting.messages ?? []).map { meetingBubble($0) }
                if messages.isEmpty {
                    messages = [Bubble(id: "m0", role: .assistant, text: "Meeting thread ready. Send a message to kick off agent replies.", author: "system")]
                }
                return
            }
            guard let api = appSession.makeTenantAPI() else {
                loadError = "Workspace not connected"
                return
            }
            do {
                let fresh = try await api.fetchMeeting(id: meeting.id)
                guard isCurrent() else { return }
                messages = (fresh.messages ?? []).map { meetingBubble($0) }
            } catch let err {
                loadError = UserFacingError.message(for: err)
            }
        }
    }

    private func meetingBubble(_ msg: MeetingMessage) -> Bubble {
        let from = msg.from.lowercased()
        let isUser = from == "human"
        return Bubble(
            id: msg.id,
            role: isUser ? .user : .assistant,
            text: msg.content,
            author: isUser ? nil : msg.from
        )
    }

    @MainActor
    private func loadComposerCatalog() async {
        if appSession.usePreviewData {
            agents = PreviewData.agents
            projects = PreviewData.projects
            teams = []
            skillsByAgent = [
                "main": ["weekly-planning", "create-task"],
                "research": ["competitive-scan"],
            ]
            return
        }
        guard let api = appSession.makeTenantAPI() else { return }
        do {
            async let loadedAgents = api.fetchAgents()
            async let loadedProjects = api.fetchProjects()
            async let loadedTeams = api.fetchTeams()
            agents = try await loadedAgents
            projects = try await loadedProjects
            teams = try await loadedTeams
            await reloadScopedAgentSkills(api: api)
        } catch {
            // Composer suggestions are optional; chat still works without them.
        }
    }

    @MainActor
    private func reloadScopedAgentSkills(api: TenantAPI) async {
        let ids = scopedSkillAgentIds
        guard !ids.isEmpty else { return }
        var next = skillsByAgent
        await withTaskGroup(of: (String, [String]).self) { group in
            for agentId in ids where next[agentId] == nil {
                group.addTask {
                    let skills = (try? await api.fetchAgentSkillCommandNames(agentId: agentId)) ?? []
                    return (agentId, skills)
                }
            }
            for await result in group {
                next[result.0] = result.1
            }
        }
        skillsByAgent = next
    }

    @MainActor
    private func handleFileImport(_ result: Result<[URL], Error>) async {
        switch result {
        case .success(let urls):
            await uploadFileURLs(urls)
        case .failure(let error):
            uploadError = UserFacingError.message(for: error)
        }
    }

    @MainActor
    private func uploadFileURLs(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        await uploadDataItems(urls.prefix(6).compactMap { url in
            let didStart = url.startAccessingSecurityScopedResource()
            defer { if didStart { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let name = sanitizeFilename(url.lastPathComponent.isEmpty ? "upload.bin" : url.lastPathComponent)
                return (name: name, data: data)
            } catch {
                uploadError = UserFacingError.message(for: error)
                return nil
            }
        })
    }

    @MainActor
    private func uploadPhotoItems(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        var loaded: [(name: String, data: Data)] = []
        for (idx, item) in items.prefix(6).enumerated() {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first(where: { $0.conforms(to: .image) })?.preferredFilenameExtension ?? "jpg"
                loaded.append((name: "image-\(Int(Date().timeIntervalSince1970))-\(idx + 1).\(ext)", data: data))
            } catch {
                uploadError = UserFacingError.message(for: error)
            }
        }
        await uploadDataItems(loaded)
    }

    @MainActor
    private func uploadDataItems(_ items: [(name: String, data: Data)]) async {
        guard !items.isEmpty else { return }
        guard let api = appSession.makeTenantAPI() else {
            uploadError = "Workspace not connected"
            return
        }
        uploadError = nil
        uploadingFiles = true
        defer { uploadingFiles = false }

        let maxFileBytes = 1_150_000
        do {
            for item in items {
                let safeName = sanitizeFilename(item.name)
                guard !safeName.isEmpty else { continue }
                guard !item.data.isEmpty else {
                    throw APIError.http(status: 400, message: "File is empty: \(safeName)", code: nil)
                }
                guard item.data.count <= maxFileBytes else {
                    throw APIError.http(
                        status: 400,
                        message: "File too large: \(safeName) (\(formatBytes(item.data.count))). Max is about 1.1 MB.",
                        code: nil
                    )
                }
                let path = "\(uploadBaseDirForCurrentThread())/\(uniqueUploadName(safeName))"
                try await api.uploadWorkspaceSnapshotFile(path: path, contentBase64: item.data.base64EncodedString())
                pendingUploads.append(
                    PendingChatUpload(
                        id: UUID().uuidString,
                        name: safeName,
                        size: item.data.count,
                        path: path,
                        uploadedAt: SATDateFormat.encodeISO(Date()),
                        thumbnailData: isImageFilename(safeName) ? item.data : nil
                    )
                )
            }
        } catch {
            uploadError = UserFacingError.message(for: error)
        }
    }

    private func uploadBaseDirForCurrentThread() -> String {
        switch target {
        case .session(let session):
            return "workspace/.smart-ai-team/chat-uploads/sessions/\(session.id)"
        case .meeting(let meeting):
            return "workspace/.smart-ai-team/chat-uploads/meetings/\(meeting.id)"
        }
    }

    private func uniqueUploadName(_ filename: String) -> String {
        let timestamp = String(Int(Date().timeIntervalSince1970), radix: 36)
        let random = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        return "\(timestamp)_\(random)_\(filename)"
    }

    private func sanitizeFilename(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map { scalar in
            allowed.contains(scalar) ? Character(scalar) : "_"
        }
        let collapsed = String(cleaned)
            .replacingOccurrences(of: "_+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return collapsed.isEmpty ? "upload.bin" : collapsed
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        return String(format: "%.2f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    private func uploadIcon(for filename: String) -> String {
        let lower = filename.lowercased()
        if isImageFilename(filename) { return "photo" }
        if lower.hasSuffix(".pdf") { return "doc.richtext" }
        return "doc"
    }

    private func isImageFilename(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        return lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".webp") || lower.hasSuffix(".gif")
    }

    private func buildMessageWithUploads(text: String, uploads: [PendingChatUpload]) -> String {
        let base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uploads.isEmpty else { return base }
        let lines = ["Attached files for this message (workspace paths):"]
            + uploads.map { "- \($0.name) (\(formatBytes($0.size))): \($0.path)" }
            + ["Use the workspace paths above to read these files."]
        let block = lines.joined(separator: "\n")
        let out = base.isEmpty ? block : "\(base)\n\n\(block)"
        let maxLen = 19_500
        if out.count <= maxLen { return out }
        return String(out.prefix(maxLen - 20)) + "\n...(truncated)"
    }

    private func extractChatUploadAttachments(from text: String) -> (cleanText: String, uploads: [ChatUploadAttachment]) {
        let lines = text.components(separatedBy: .newlines)
        var keep: [String] = []
        var uploads: [ChatUploadAttachment] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            guard line.trimmingCharacters(in: .whitespacesAndNewlines) == "Attached files for this message (workspace paths):" else {
                keep.append(line)
                index += 1
                continue
            }

            index += 1
            while index < lines.count {
                let current = lines[index]
                if current.trimmingCharacters(in: .whitespacesAndNewlines) == "Use the workspace paths above to read these files." {
                    index += 1
                    break
                }
                if let parsed = parseChatUploadAttachmentLine(current) {
                    uploads.append(parsed)
                }
                index += 1
            }
        }

        return (keep.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), uploads)
    }

    private func parseChatUploadAttachmentLine(_ line: String) -> ChatUploadAttachment? {
        let pattern = #"^\s*-\s+(.+?)\s+\(([^)]*)\):\s+(.+?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
              match.numberOfRanges == 4,
              let nameRange = Range(match.range(at: 1), in: line),
              let sizeRange = Range(match.range(at: 2), in: line),
              let pathRange = Range(match.range(at: 3), in: line) else {
            return nil
        }
        let path = String(line[pathRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatUploadAttachment(
            id: path,
            name: String(line[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines),
            sizeLabel: String(line[sizeRange]).trimmingCharacters(in: .whitespacesAndNewlines),
            path: path
        )
    }

    @MainActor
    private func send() async {
        guard archivedKey == nil, !needsArchiveCheck, !appSession.isShowingCachedWorkspace, !showTalkCall, !voiceBlocksText, agentStartup?.blocksExecution != true else { return }
        let text = composer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let uploadsForSend = pendingUploads
        let messageText = buildMessageWithUploads(text: text, uploads: uploadsForSend)
        guard !messageText.isEmpty else { return }
        submittedHistoryGeneration += 1
        composer.clear()
        pendingUploads = []
        uploadError = nil

        if streaming || !messageQueue.isEmpty {
            // Queue for later processing, but show the outgoing message immediately.
            messages.append(Bubble(id: UUID().uuidString, role: .user, text: messageText, author: nil))
            messageQueue.append(messageText)
        } else {
            inputFocused = false
            await sendMessage(messageText)
        }
    }

    @MainActor
    private func sendMessage(_ text: String, skipBubble: Bool = false) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        SATHaptics.medium()

        switch target {
        case .session(let session):
            await sendSessionMessage(session: session, text: trimmed, skipBubble: skipBubble)
        case .meeting(let meeting):
            await sendMeetingMessage(meeting: meeting, text: trimmed, skipBubble: skipBubble)
        }
    }

    @MainActor
    private func beginLiveAssistant(author: String?) -> String {
        liveRun.reset()
        lastSegmentCount = 0
        let id = UUID().uuidString
        liveAssistantId = id
        messages.append(Bubble(id: id, role: .assistant, text: "", author: author))
        return id
    }

    @MainActor
    private func sessionBubbles(from records: [ChatMessageRecord], session: ChatSession) -> [Bubble] {
        let turns = records.map { record in
            SATThreadTurn(
                id: record.id,
                role: record.role ?? "assistant",
                text: record.text,
                author: record.role == "user" ? nil : (record.author ?? session.agentId),
                runtimeTrace: record.role == "assistant" ? (record.runtimeTrace ?? []) : [],
                runSegments: record.role == "assistant" ? (record.runSegments ?? []) : [],
                isVoiceTranscript: record.voiceTranscript == true || SATTalkChatProjection.isLegacyVoiceRow(record.id),
                voiceCallEvent: record.voiceCallEvent
            )
        }
        return SATChatContinuations.fold(turns).map { turn in
            let role: Bubble.Role = {
                if turn.role == "user" { return .user }
                if turn.role == "system" { return .system }
                return .assistant
            }()
            return Bubble(
                id: turn.id,
                role: role,
                text: turn.text,
                author: role == .user ? nil : turn.author,
                runtimeTrace: turn.runtimeTrace,
                runSegments: turn.runSegments,
                isVoiceTranscript: turn.isVoiceTranscript,
                voiceCallEvent: turn.voiceCallEvent
            )
        }
    }

    @MainActor
    private func insertImmediateMessages(_ records: [ChatMessageRecord], session: ChatSession, outgoingText: String, beforeAssistantId assistantId: String) {
        guard !records.isEmpty else { return }
        let immediate = sessionBubbles(from: records, session: session)
        let immediateIds = Set(immediate.map(\.id))
        messages.removeAll { immediateIds.contains($0.id) }
        if let idx = messages.lastIndex(where: { $0.role == .user && $0.text == outgoingText }) {
            messages.remove(at: idx)
        }
        let insertIndex = messages.firstIndex(where: { $0.id == assistantId }) ?? messages.endIndex
        messages.insert(contentsOf: immediate, at: insertIndex)
    }

    @MainActor
    private func reloadSessionThread(session: ChatSession, refusedKey: String? = nil) async throws {
        guard let api = appSession.makeTenantAPI() else { return }
        let detail = try await api.fetchChatSession(id: session.id)
        guard currentSession?.id == session.id else { return }
        messages = sessionBubbles(from: detail.messages, session: session)
        await checkArchiveBinding(detail.session, api: api, refusedKey: refusedKey) {
            currentSession?.id == session.id
        }
    }

    @MainActor
    private func checkArchiveBinding(_ record: ChatSession, api: TenantAPI, refusedKey: String? = nil,
                                     isCurrent: () -> Bool) async {
        loadedSession = record
        let key = record.effectiveRuntimeKey
        let confirmedRefusal = key == refusedKey || (record.isResetDirectChat && checkedResetKey == key && archivedKey == key)
        archivedKey = record.archivedRuntimeKey ?? (confirmedRefusal ? key : nil)
        guard archivedKey == nil, record.needsResetStatus(after: checkedResetKey) else { return }
        archiveCheckFailed = false
        do {
            let archived = try await api.archivedStatus(of: record)
            guard isCurrent(), currentSession?.effectiveRuntimeKey == key, !Task.isCancelled else { return }
            checkedResetKey = key
            archivedKey = archived ? key : nil
        } catch {
            guard isCurrent(), currentSession?.effectiveRuntimeKey == key, !Task.isCancelled else { return }
            archiveCheckFailed = true
        }
    }

    @MainActor
    private func restoreChat(session: ChatSession, key: String) async {
        guard !restoringChat, !appSession.isShowingCachedWorkspace, currentSession?.id == session.id,
              let api = appSession.makeTenantAPI() else { return }
        restoringChat = true
        defer { restoringChat = false }
        do {
            try await api.restoreChat(sessionId: session.id, runtimeKey: key)
            guard currentSession?.id == session.id, archivedKey == key else { return }
            checkedResetKey = key
            archivedKey = nil
            turnNotice = nil
        } catch {
            guard currentSession?.id == session.id else { return }
            turnNotice = "Couldn’t confirm the restore. Reopen the chat to check its status."
        }
    }

    @MainActor
    private func resolveApproval(_ approval: SATConnectorApproval, decision: SATApprovalDecision, sourceBubbleId: String) async {
        guard case .session(let session) = target else { return }
        let headline = approval.headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? approval.cardTitle
            : approval.headline
        if appSession.usePreviewData {
            settledApprovals[approval.id] = decision
            let text = SATChatApprovals.continueMessage(
                decision: decision,
                results: [(headline: headline, ok: decision != .deny, error: nil)]
            )
            await sendSessionMessage(
                session: session,
                text: text,
                skipBubble: true,
                continuationSourceId: sourceBubbleId,
                bridgeLabel: decision.chipLabel
            )
            return
        }
        guard let api = appSession.makeTenantAPI() else { return }
        do {
            let response = try await api.resolveConnectorApproval(id: approval.id, decision: decision.rawValue)
            let rows = response.approvals ?? []
            let applied = response.ok == true || !rows.isEmpty
            guard applied else {
                loadError = response.error ?? "Couldn’t apply that approval."
                return
            }
            settledApprovals[approval.id] = decision
            let results: [(headline: String, ok: Bool, error: String?)] = rows.isEmpty
                ? [(headline: headline, ok: decision != .deny, error: response.error)]
                : rows.map { row in
                    (
                        headline: (row.headline?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? row.headline! : headline),
                        ok: row.ok ?? (decision != .deny),
                        error: row.error
                    )
                }
            let text = SATChatApprovals.continueMessage(decision: decision, results: results)
            await sendSessionMessage(
                session: session,
                text: text,
                skipBubble: true,
                continuationSourceId: sourceBubbleId,
                bridgeLabel: decision.chipLabel
            )
        } catch {
            loadError = UserFacingError.message(for: error)
        }
    }

    @MainActor
    private func sendSessionMessage(
        session: ChatSession,
        text: String,
        skipBubble: Bool,
        continuationSourceId: String? = nil,
        bridgeLabel: String? = nil
    ) async {
        guard archivedKey == nil, !needsArchiveCheck, !appSession.isShowingCachedWorkspace else { return }
        let dispatchedKey = currentSession?.effectiveRuntimeKey ?? session.effectiveRuntimeKey
        historyLoadID = UUID()
        let continuing = continuationSourceId != nil && messages.contains { $0.id == continuationSourceId }
        if !skipBubble && !continuing {
            messages.append(Bubble(id: UUID().uuidString, role: .user, text: text, author: nil))
        }
        streaming = true
        defer { streaming = false }

        turnNotice = nil
        let assistantId: String
        if continuing, let continuationSourceId {
            assistantId = continuationSourceId
            if let bubble = messages.first(where: { $0.id == continuationSourceId }) {
                var seeded = persistedTimelineSegments(for: bubble)
                if let bridgeLabel {
                    seeded.append(SATChatContinuations.bridgeSegment(label: bridgeLabel, denied: bridgeLabel == "Denied"))
                }
                liveRun.seed(seeded)
                lastSegmentCount = seeded.count
            }
            liveAssistantId = assistantId
        } else {
            assistantId = beginLiveAssistant(author: session.agentId)
        }

        if appSession.usePreviewData {
            await simulatePreviewStream(assistantId: assistantId, agentId: session.agentId ?? "agent")
            if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
                let reply = liveRun.streamedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if continuing {
                    messages[idx].runSegments = liveRun.segments
                    if !reply.isEmpty {
                        let prior = messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
                        messages[idx].text = prior.isEmpty ? reply : "\(prior)\n\n\(reply)"
                    }
                } else if !reply.isEmpty {
                    messages[idx].text = reply
                }
            }
            liveAssistantId = nil
            liveRun.reset()
            return
        }

        guard let api = appSession.makeTenantAPI(), let base = appSession.tenantBaseURL else {
            turnNotice = "Workspace not connected."
            if !continuing { messages.removeAll { $0.id == assistantId } }
            liveAssistantId = nil
            return
        }

        do {
            let run = try await api.startChatRunDetailed(
                sessionId: session.id,
                text: text,
                supportsVisuals: true,
                model: continuing ? nil : selectedChatModel,
                continuation: continuing,
                continuationSourceMessageId: continuing ? assistantId : nil
            )
            insertImmediateMessages(run.immediateMessages, session: session, outgoingText: text, beforeAssistantId: assistantId)
            do {
                let bearer = appSession.tenantToken ?? ""
                try await ChatSSEClient.stream(
                    baseURL: base,
                    runId: run.runId,
                    bearerToken: bearer,
                    refreshBearer: { @MainActor [weak appSession] in
                        guard let appSession else { return nil }
                        return await appSession.refreshTenantAccessToken(silent: true)
                    }
                ) { ev in
                    applyRunEvent(ev, assistantId: assistantId)
                }
            } catch {
                try await pollChatRun(api: api, runId: run.runId, assistantId: assistantId)
            }

            let failure = liveRun.terminalFailure
            let refusedKey = liveRun.archiveRefused ? dispatchedKey : nil
            if let refusedKey { archivedKey = refusedKey }
            try await reloadSessionThread(session: session, refusedKey: refusedKey)
            liveAssistantId = nil
            liveRun.reset()
            if let failure {
                turnNotice = archivedKey == nil ? failure : nil
                return
            }
            celebrateCompletedRunIfNeeded()
        } catch {
            let failure = liveRun.terminalFailure
            let transportMessage = UserFacingError.message(for: error)
            let refusedKey = liveRun.archiveRefused ? dispatchedKey : nil
            if let refusedKey { archivedKey = refusedKey }
            try? await reloadSessionThread(session: session, refusedKey: refusedKey)
            if archivedKey == nil { turnNotice = failure ?? transportMessage }
            if !continuing { messages.removeAll { $0.id == assistantId } }
            liveAssistantId = nil
            liveRun.reset()
        }
    }

    @MainActor
    private func simulatePreviewStream(assistantId: String, agentId: String) async {
        _ = assistantId
        liveRun.apply(ChatRunEvent(kind: "status", at: nil, delta: nil, error: nil, ok: nil, phase: "queued", name: nil, tool: nil, message: nil, code: nil))
        try? await Task.sleep(for: .milliseconds(420))
        liveRun.apply(ChatRunEvent(kind: "status", at: nil, delta: nil, error: nil, ok: nil, phase: "connecting_gateway_ws", name: nil, tool: nil, message: nil, code: nil))
        try? await Task.sleep(for: .milliseconds(520))
        liveRun.apply(ChatRunEvent(kind: "thinking_delta", at: nil, delta: "…", error: nil, ok: nil, phase: nil, name: nil, tool: nil, message: nil, code: nil))
        try? await Task.sleep(for: .milliseconds(480))
        for chunk in ["Preview ", "mode streams ", "with thinking shimmer ", "and fluid text."] {
            liveRun.apply(ChatRunEvent(kind: "text_delta", at: nil, delta: chunk, error: nil, ok: nil, phase: nil, name: nil, tool: nil, message: nil, code: nil))
            try? await Task.sleep(for: .milliseconds(90))
        }
        liveRun.apply(ChatRunEvent(kind: "done", at: nil, delta: nil, error: nil, ok: true, phase: nil, name: nil, tool: nil, message: nil, code: nil))
        SATHaptics.success()
        _ = agentId
    }

    @MainActor
    private func sendMeetingMessage(meeting: MeetingItem, text: String, skipBubble: Bool) async {
        guard !appSession.isShowingCachedWorkspace else { return }
        historyLoadID = UUID()
        if !skipBubble {
            messages.append(Bubble(id: UUID().uuidString, role: .user, text: text, author: nil))
        }
        streaming = true
        let assistantId = beginLiveAssistant(author: "agents")
        defer {
            streaming = false
            liveAssistantId = nil
            liveRun.reset()
        }

        if appSession.usePreviewData {
            try? await Task.sleep(for: .milliseconds(700))
            liveRun.apply(ChatRunEvent(kind: "text_delta", at: nil, delta: "Agents would reply here when the meeting is in progress.", error: nil, ok: nil, phase: nil, name: nil, tool: nil, message: nil, code: nil))
            liveRun.apply(ChatRunEvent(kind: "done", at: nil, delta: nil, error: nil, ok: true, phase: nil, name: nil, tool: nil, message: nil, code: nil))
            if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
                let reply = liveRun.streamedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !reply.isEmpty { messages[idx].text = reply }
            }
            SATHaptics.success()
            return
        }

        guard let api = appSession.makeTenantAPI() else { return }

        liveRun.apply(ChatRunEvent(kind: "status", at: nil, delta: nil, error: nil, ok: nil, phase: "queued", name: nil, tool: nil, message: nil, code: nil))

        do {
            let post = try await api.postMeetingMessage(meetingId: meeting.id, content: text)
            if let runId = post.runId, !runId.isEmpty {
                liveRun.apply(ChatRunEvent(kind: "status", at: nil, delta: nil, error: nil, ok: nil, phase: "agent_run:polling", name: nil, tool: nil, message: nil, code: nil))
                var cursor = 0
                var networkLossRetries = 0

                for _ in 0..<120 {
                    do {
                        let poll = try await api.pollMeetingRun(runId: runId, cursor: cursor)
                        cursor = poll.cursor ?? cursor
                        networkLossRetries = 0
                        for ev in poll.events ?? [] {
                            applyRunEvent(ev, assistantId: assistantId)
                        }
                        if poll.done == true { break }
                    } catch {
                        let msg = UserFacingError.message(for: error)
                        if msg.contains("connection was lost") || msg.contains("offline") {
                            networkLossRetries += 1
                            if networkLossRetries > 12 { throw error }
                            try? await Task.sleep(for: .seconds(1))
                            continue
                        }
                        throw error
                    }
                    try await Task.sleep(for: .milliseconds(500))
                }
            }
            liveAssistantId = nil
            liveRun.reset()
            celebrateCompletedRunIfNeeded()
            SATHaptics.success()
        } catch {
            // Try to recover the meeting state
            try? await Task.sleep(for: .seconds(0.5))
            if let fresh = try? await api.fetchMeeting(id: meeting.id) {
                let freshMessages = (fresh.messages ?? []).map { meetingBubble($0) }
                if freshMessages.count > messages.count {
                    messages = freshMessages
                    liveAssistantId = nil
                    liveRun.reset()
                    celebrateCompletedRunIfNeeded()
                    return
                }
            }

            if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
                messages[idx].text = UserFacingError.message(for: error)
            }
            liveAssistantId = nil
            liveRun.reset()
        }
    }

    @MainActor
    private func applyRunEvent(_ ev: ChatRunEvent, assistantId: String) {
        guard messages.contains(where: { $0.id == assistantId }) else { return }
        liveRun.apply(ev)
        if ev.kind == "done", ev.ok != false, liveRun.terminalFailure == nil {
            SATHaptics.success()
        }
        if ev.kind == "error" {
            SATHaptics.light()
        }
    }

    @MainActor
    private func pollChatRun(api: TenantAPI, runId: String, assistantId: String) async throws {
        liveRun.apply(ChatRunEvent(kind: "status", at: nil, delta: nil, error: nil, ok: nil, phase: "polling_fallback", name: nil, tool: nil, message: nil, code: nil))
        var cursor = 0
        var networkLossRetries = 0

        for _ in 0..<120 {
            do {
                let poll = try await api.pollRun(runId: runId, cursor: cursor)
                guard poll.ok, poll.runId == runId else { throw APIError.decode }
                cursor = poll.cursor ?? cursor
                networkLossRetries = 0
                for ev in poll.events ?? [] {
                    applyRunEvent(ev, assistantId: assistantId)
                }
                if let terminal = poll.terminalEvent {
                    if !(poll.events ?? []).contains(where: { $0.kind == "error" || $0.kind == "done" }) {
                        applyRunEvent(terminal, assistantId: assistantId)
                    }
                    return
                }
            } catch {
                let msg = UserFacingError.message(for: error)
                if msg.contains("connection was lost") || msg.contains("offline") {
                    networkLossRetries += 1
                    if networkLossRetries > 12 { throw error }
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                throw error
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw ChatDeliveryError.unconfirmed
    }

    @MainActor
    private func celebrateCompletedRunIfNeeded() {
        guard let last = messages.last(where: { $0.role == .assistant }) else { return }
        let parsed = SATAgentRichContent.parse(last.text)
        let summary: String?
        if let plan = parsed.actionPlan {
            var parts: [String] = []
            let creates = plan.creates?.count ?? 0
            let wake = (plan.wakeAgents ?? []).filter { !$0.agentId.isEmpty }.count
            if creates > 0 { parts.append("\(creates) task\(creates == 1 ? "" : "s") created") }
            if wake > 0 { parts.append("\(wake) agent\(wake == 1 ? "" : "s") woken") }
            summary = parts.isEmpty ? "Action plan ready" : parts.joined(separator: " · ")
        } else if let counts = parsed.appliedCounts, counts.creates > 0 || counts.wakeAgents > 0 {
            summary = counts.summary
        } else {
            summary = nil
        }
        guard let summary, !summary.isEmpty else { return }

        withAnimation(SATMotion.springSnappy) {
            planCelebrationSummary = summary
        }
        SATAppNavigation.celebrateChatRun(summary: summary)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.2))
            withAnimation(SATMotion.easeOut) {
                if planCelebrationSummary == summary {
                    planCelebrationSummary = nil
                }
            }
        }
    }

    @MainActor
    private func togglePin(_ sessionToPin: ChatSession) async {
        guard let api = appSession.makeTenantAPI() else { return }
        let current = sessionToPin.isPinned ?? false
        do {
            _ = try await api.patchChatSession(id: sessionToPin.id, isPinned: !current)
            withAnimation(SATMotion.springSnappy) {
                pinnedOverride = !current
            }
            SATHaptics.success()
        } catch {
            loadError = "Failed to pin: \(UserFacingError.message(for: error))"
            SATHaptics.error()
        }
    }

    @MainActor
    private func loadTalkCapability() async {
        guard let session = currentSession, session.isDirectDM else {
            talkCapability = nil
            return
        }
        if appSession.usePreviewData {
            talkCapability = SATTalkCapability(
                enabled: true,
                providers: [
                    SATTalkProvider(id: "preview", transports: [.gatewayRelay], model: nil),
                ],
                reason: nil,
                transports: [.gatewayRelay]
            )
            return
        }
        guard let api = appSession.makeTenantAPI() else { return }
        do {
            talkCapability = try await api.fetchTalkCapability()
        } catch {
            // Talk is an additive capability. Keep chat clean when an older tenant lacks it.
            talkCapability = nil
        }
    }

    private func expandTalk() {
        talkPresentation.appeared()
        showTalkCall = true
    }

    private func preserveTalkCaptions(_ call: SATTalkSessionController) {
        appSession.retainTalkCaptions(call, identity: talkOwnerIdentity)
    }

    @MainActor
    private func startTalk(session: ChatSession) {
        guard agentStartup?.blocksExecution != true, canStartTalk, let authority = appSession.makeTalkAuthorization() else { return }
        historyLoadID = UUID()
        let agentID = normalizedAgentId(session.agentId)
        let agent = agents.first(where: { $0.id.caseInsensitiveCompare(agentID) == .orderedSame })
            ?? AgentSummary(id: agentID, name: session.title, connected: true)
        inputFocused = false
        SATHaptics.medium()
        talkOwnerIdentity = appSession.voiceSessionIdentity
        talkController = SATTalkSessionController(
            agent: agent,
            chatSessionID: session.id,
            baseURL: authority.baseURL,
            bearerToken: authority.bearerToken,
            preview: appSession.usePreviewData,
            isAuthorized: authority.isCurrent,
            prepareBearer: authority.prepare,
            refreshBearer: authority.refresh
        )
        talkController?.startIfNeeded()
    }
}


struct SystemBubbleView: View {
    let bubble: ChatThreadView.Bubble
    let theme: SATTheme
    let addAction: ChatThreadView.ChannelNonMemberAddAction?
    let isAdding: Bool
    let onAddAgent: (ChatThreadView.ChannelNonMemberAddAction) -> Void
    @State private var isExpanded = false

    var body: some View {
        let p = theme.palette
        let lines = bubble.text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let headline = String(lines.first ?? "System")
        let detail = lines.count > 1 ? String(lines[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        VStack(alignment: .center, spacing: 0) {
            DisclosureGroup(isExpanded: $isExpanded) {
                if !detail.isEmpty {
                    SATChatMarkdownText(markdown: detail, style: .assistant, linkAgentMentions: true)
                        .font(.satCaption2)
                        .padding(.top, 8)
                }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(.orange)
                        .frame(width: 8, height: 8)
                    Text(headline)
                        .font(.satCaption.weight(.bold))
                        .foregroundStyle(p.text)
                        .textCase(.uppercase)
                    Spacer()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(p.surfaceMuted.opacity(0.8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(p.border.opacity(0.2), lineWidth: 1)
                    )
            )
            if let addAction {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                        .overlay(p.border.opacity(0.35))
                    Button {
                        onAddAgent(addAction)
                    } label: {
                        HStack(spacing: 8) {
                            if isAdding {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .font(.satCaption.weight(.semibold))
                            }
                            Text(isAdding ? "Adding..." : addButtonTitle(addAction))
                                .font(.satCaption.weight(.bold))
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [p.primary, p.primaryStrong],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isAdding)

                    Text("They can reply here right away after being added.")
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 16)
    }

    private func addButtonTitle(_ action: ChatThreadView.ChannelNonMemberAddAction) -> String {
        let names = action.agentIds.map { "@\($0)" }.joined(separator: ", ")
        return "Add \(names) to #\(action.channelName)"
    }
}
