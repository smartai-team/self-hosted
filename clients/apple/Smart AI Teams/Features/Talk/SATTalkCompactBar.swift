import SwiftUI

/// Presentation only: expanding/collapsing never creates or retires a voice session.
struct SATTalkCompactBar: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    var controller: SATTalkSessionController
    var onExpand: () -> Void
    var onEnd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Button(action: onExpand) {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(theme.palette.primaryStrong)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(controller.agent.displayName).font(.satSubheadline.weight(.semibold))
                            Text(status).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        }
                        .multilineTextAlignment(.leading)
                        if !dynamicType.isAccessibilitySize {
                            Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .foregroundStyle(theme.palette.text)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Expand voice, \(status)")
                Button { controller.toggleMute() } label: {
                    Image(systemName: controller.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(theme.palette.text)
                        .frame(width: 44, height: 44)
                        .background(theme.palette.surfaceMuted, in: Circle())
                }
                .disabled(!controller.phase.isActive)
                .accessibilityLabel(controller.isMuted ? "Unmute microphone" : "Mute microphone")
                if controller.canStopReply {
                    Button { controller.stopReply() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.palette.text)
                            .frame(width: 44, height: 44)
                            .background(theme.palette.surfaceMuted, in: Circle())
                    }
                    .accessibilityLabel("Stop reply")
                }
                Button(action: onEnd) {
                    Image(systemName: controller.phase == .ended ? "xmark" : "phone.down.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(theme.palette.danger, in: Circle())
                }
                .accessibilityLabel(controller.phase == .ended ? "Close voice controls" : "End voice call")
            }
            if case .failed(let message) = controller.phase {
                Text(message).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                Button("Try voice again") { controller.retry() }
                    .font(.satSubheadline.weight(.semibold)).frame(minHeight: 44)
            }
            if controller.hasSaveWarning {
                Button("Captions haven’t saved. Retry saving") { controller.retrySaving() }
                    .font(.satCaption).foregroundStyle(theme.palette.danger).frame(minHeight: 44)
            } else if controller.savingCount > 0 {
                Label("Saving conversation…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
            } else if controller.callMarkerUnconfirmed {
                Label("Call history markers couldn’t be confirmed.", systemImage: "exclamationmark.circle")
                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
            } else if controller.historySyncFailed {
                Label("Chat saved; agent history sync interrupted", systemImage: "exclamationmark.circle")
                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
            }
        }
        .buttonStyle(.plain)
        .padding(12)
        .background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(theme.palette.border.opacity(0.6)))
        .padding(.horizontal, 14).padding(.top, 8)
    }

    private var status: String {
        if let recovery = controller.replyStatus { return recovery }
        return switch controller.phase {
        case .idle, .requestingPermission, .connecting: "Connecting voice…"
        case .listening: controller.isMuted ? "Microphone muted" : "Listening · voice is on"
        case .thinking: controller.isMuted ? "Thinking · microphone muted" : "Thinking…"
        case .speaking: controller.isMuted ? "Speaking · microphone muted" : "Speaking…"
        case .reconnecting: "Reconnecting audio…"
        case .failed: "Voice disconnected"
        case .ended: "Voice ended"
        }
    }
}

/// Live captions use the same ids as durable chat rows. History wins after reload.
enum SATTalkChatProjection {
    static func containsFinalCaptions(_ captions: [SATTalkTranscriptEntry], in history: [ChatThreadView.Bubble]) -> Bool {
        let saved = Set(history.map(\.id))
        return captions.allSatisfy { !$0.isFinal || $0.text.isEmpty || saved.contains($0.id) }
    }


    static func isLegacyVoiceRow(_ id: String) -> Bool {
        id.range(of: #"^voice-[0-9a-f]{24}-(user|assistant)-"#, options: .regularExpression) != nil
    }

    static func merge(history: [ChatThreadView.Bubble], captions: [SATTalkTranscriptEntry], agentID: String?,
                      startMarkerID: String? = nil) -> [ChatThreadView.Bubble] {
        var rows = history
        if let startMarkerID, !rows.contains(where: { $0.id == startMarkerID }) {
            rows.append(.init(id: startMarkerID, role: .system, text: SATTalkCallEvent.started.label,
                              voiceCallEvent: .started))
        }
        let captions = captions.filter { !$0.text.isEmpty }
        for (index, caption) in captions.enumerated() where !rows.contains(where: { $0.id == caption.id }) {
            let row = ChatThreadView.Bubble(id: caption.id, role: caption.role == .user ? .user : .assistant,
                                            text: caption.text, author: caption.role == .user ? nil : agentID,
                                            isVoiceTranscript: true)
            // Saves may complete independently. Insert relative to known caption anchors,
            // rather than moving a missing middle turn after its already-saved successor.
            let nextIDs = Set(captions.dropFirst(index + 1).map(\.id))
            if let next = rows.firstIndex(where: { nextIDs.contains($0.id) }) {
                rows.insert(row, at: next)
            } else {
                let previousIDs = Set(captions.prefix(index).map(\.id))
                if let previous = rows.lastIndex(where: { previousIDs.contains($0.id) }) { rows.insert(row, at: previous + 1) }
                else { rows.append(row) }
            }
        }
        return rows
    }
}
