import SwiftUI
import Observation

@Observable
final class SATChatComposerState {
    var text = ""
    var caret = 0
    var commandMode: SATComposerCommandKind?
    var commandQuery = ""
    var commandStart = -1
    var commandIndex = 0

    // Avoid the synthesized isolated-deinit runtime crash on older iOS versions
    // when SwiftUI releases this state inside task-local storage (swiftlang/swift#88036).
    // This value-only model has no actor-bound cleanup.
    deinit {}

    func clear() {
        text = ""
        caret = 0
        closeCommands()
    }

    func closeCommands() {
        commandMode = nil
        commandQuery = ""
        commandStart = -1
        commandIndex = 0
    }
}

/// Draft and selection changes invalidate this child, leaving the transcript and toolbar alone.
struct SATChatComposerBar<Attachments: View, Uploads: View>: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.satAgentStartup) private var agentStartup
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: SATChatComposerState
    @Binding var inputFocused: Bool
    var composerPlaceholder: String
    var streaming: Bool
    var hasQueuedMessages: Bool
    var uploadingFiles: Bool
    var showTalkCall: Bool
    var voiceAvailable: Bool = false
    var canUseVoice: Bool = false
    var canSubmit: Bool = true
    var submitDisabledHint = "Reconnect to send. You can keep writing your draft."
    var onVoice: () -> Void = {}
    var hasPendingUploads: Bool
    var uploadError: String?
    var agentIdsForCommands: [String]
    var projects: [ProjectItem]
    var teams: [TeamItem]
    var scopedSkillAgentIds: [String]
    var skillsByAgent: [String: [String]]
    var onSend: () async -> Void
    var onInspectSkill: (SkillDetailContext) -> Void
    @ViewBuilder var attachments: () -> Attachments
    @ViewBuilder var uploads: () -> Uploads

    private var composerCommandCandidates: [SATComposerCommandOption] {
        guard let mode = state.commandMode else { return [] }
        return SATComposerCommands.candidates(
            mode: mode,
            query: state.commandQuery,
            agentIds: agentIdsForCommands,
            projects: projects,
            teams: teams,
            scopedAgentIds: scopedSkillAgentIds,
            skillsByAgent: skillsByAgent
        )
    }

    private var canSendDraft: Bool {
        canSubmit && agentStartup?.blocksExecution != true && !showTalkCall && !uploadingFiles && (!state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasPendingUploads)
    }

    @ViewBuilder
    var body: some View {
        let p = theme.palette
        VStack(spacing: 8) {
            if state.commandMode != nil {
                SATComposerCommandMenu(
                    mode: state.commandMode ?? .skill,
                    options: composerCommandCandidates,
                    highlightedIndex: min(state.commandIndex, max(composerCommandCandidates.count - 1, 0))
                ) { option in
                    insertComposerCommand(option)
                } onInspectSkill: { option in
                    let label = option.meta?.split(separator: "|").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    onInspectSkill(SkillDetailContext(
                        skillId: option.token,
                        name: (label?.isEmpty == false ? label! : option.token),
                        variant: .registered
                    ))
                    closeComposerCommandMenu()
                }
            }

            if hasPendingUploads {
                uploads()
            }

            if let uploadError {
                Text(uploadError)
                    .font(.satCaption2)
                    .foregroundStyle(p.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .bottom, spacing: 10) {
                attachments()

                SATGrowingTextView(
                    text: $state.text,
                    caretLocation: $state.caret,
                    isFocused: Binding(
                        get: { inputFocused },
                        set: { inputFocused = $0 }
                    ),
                    placeholder: composerPlaceholder,
                    onTextChange: { _, caret in
                        updateComposerCommandFromDraft(caret: caret)
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(minHeight: 38, maxHeight: 120)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(p.surfaceMuted.opacity(0.9))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(inputFocused ? p.primary.opacity(0.45) : p.border.opacity(0.35), lineWidth: inputFocused ? 2 : 1)
                        )
                )

                let action = SATComposerPrimaryAction.resolve(text: state.text, hasUploads: hasPendingUploads,
                                                              voiceAvailable: voiceAvailable,
                                                              busy: streaming || hasQueuedMessages)
                Button {
                    if action == .voice { onVoice() }
                    else { Task { await onSend() } }
                } label: {
                    Image(systemName: action == .voice ? "waveform" : action == .queuedSend ? "ellipsis" : "arrow.up")
                        .font(.system(size: 21, weight: .semibold))
                        .id(action)
                        .transition(.opacity)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(p.primary, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(action == .voice ? !canUseVoice : !canSendDraft)
                .opacity((action == .voice ? canUseVoice : canSendDraft) ? 1 : 0.45)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: action)
                .accessibilityLabel(action == .voice ? "Open voice chat" : "Send message")
                .accessibilityHint(!canSubmit ? submitDisabledHint : showTalkCall && action != .voice ? "End voice to send your typed message" : "")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func closeComposerCommandMenu() {
        state.closeCommands()
    }

    private func updateComposerCommandFromDraft(caret: Int, preserveIndex: Bool = false) {
        state.caret = caret
        guard let match = SATComposerCommands.findCommandAtCaret(draft: state.text, caret: caret) else {
            closeComposerCommandMenu()
            return
        }
        state.commandMode = match.kind
        state.commandQuery = match.query
        state.commandStart = match.start
        if !preserveIndex { state.commandIndex = 0 }
        let count = composerCommandCandidates.count
        if count == 0 {
            state.commandIndex = 0
        } else {
            state.commandIndex = min(state.commandIndex, count - 1)
        }
    }

    private func insertComposerCommand(_ option: SATComposerCommandOption) {
        let inserted = SATComposerCommands.insertCommand(
            draft: state.text,
            option: option,
            start: state.commandStart,
            query: state.commandQuery,
            caret: state.caret
        )
        state.text = inserted.text
        state.caret = inserted.caret
        closeComposerCommandMenu()
        inputFocused = true
    }

}

/// Shared by the real composer and qualification; attachments must always select Send.
enum SATComposerPrimaryAction: Equatable {
    case voice, send, queuedSend
    static func resolve(text: String, hasUploads: Bool, voiceAvailable: Bool, busy: Bool) -> Self {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasUploads && voiceAvailable && !busy { return .voice }
        return busy ? .queuedSend : .send
    }
}
