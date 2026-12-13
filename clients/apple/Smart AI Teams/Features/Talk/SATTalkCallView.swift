import AVKit
import SwiftUI

struct SATTalkCallView: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State var controller: SATTalkSessionController
    let continueInText: () -> Void
    var onUnexpectedExit: () -> Void = {}
    @State var presentation = SATTalkCallPresentation()

    var body: some View {
        let p = theme.palette
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 24) {
                    header
                    Spacer(minLength: 0)
                    identity
                    orb
                        .padding(.vertical, 8)
                    VStack(spacing: 10) {
                        Text(phaseLabel)
                            .font(.satTitle2.weight(.semibold))
                            .foregroundStyle(p.text)
                            .contentTransition(.opacity)
                        Text(phaseHint)
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    saveStatus
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(0, geometry.size.height - 36))
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
        }
        .background(theme.palette.bg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .interactiveDismissDisabled(controller.phase.isActive || controller.savingCount > 0 || controller.hasSaveWarning)
        .task { controller.startIfNeeded() }
        .onDisappear {
            guard presentation.shouldEndOnDisappear else { return }
            onUnexpectedExit()
            Task { if controller.phase != .ended { await controller.end() } }
        }

    }

    private var header: some View {
        HStack {
            Label("Voice", systemImage: "waveform")
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(theme.palette.text)
            Spacer()
            if let date = controller.connectedAt, controller.phase.isActive {
                Text(date, style: .timer)
                    .monospacedDigit()
                    .font(.satFootnote)
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize()
                    .accessibilityLabel("Call duration")
            }
            Button { presentation.collapse(continueInText) } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(theme.palette.text)
                    .frame(width: 44, height: 44)
                    .background(theme.palette.surface, in: Circle())
            }
            .accessibilityLabel("Collapse voice into chat")
            .accessibilityHint("Voice stays connected while you read the conversation")
        }
    }

    private var identity: some View {
        VStack(spacing: 6) {
            Text(controller.agent.displayName)
                .font(.satHeadline.weight(.semibold))
                .foregroundStyle(theme.palette.text)
            Text("Your AI teammate")
                .font(.satSubheadline)
                .foregroundStyle(theme.palette.textMuted)
        }
    }

    private var orb: some View {
        let p = theme.palette
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [p.primary.opacity(0.2), p.bg.opacity(0)], center: .center,
                                     startRadius: 45, endRadius: 120))
                .frame(width: 232, height: 232)
                .scaleEffect(reduceMotion ? 1 : 1 + CGFloat(controller.micLevel) * 0.12)
            Circle()
                .fill(p.surface)
                .frame(width: 156, height: 156)
                .overlay(Circle().strokeBorder(p.primary.opacity(0.24), lineWidth: 1))
                .shadow(color: p.primary.opacity(0.12), radius: 26, y: 8)
            SATAgentAvatar(agent: controller.agent, size: .hero, content: .emojiOrInitial)
                .scaleEffect(reduceMotion ? 1 : 1 + CGFloat(controller.micLevel) * 0.08)
            if controller.phase == .connecting || controller.phase == .requestingPermission || controller.phase == .reconnecting {
                ProgressView()
                    .tint(p.primaryStrong)
                    .offset(y: 101)
            }
        }
        .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: controller.micLevel)
        .accessibilityHidden(true)
    }

    private var saveStatus: some View {
        VStack(spacing: 8) {
            if controller.unsavedCount > 0 {
                Button("Some captions couldn’t save. Retry saving") { controller.retrySaving() }
                    .foregroundStyle(theme.palette.danger)
            } else if controller.savingCount > 0 {
                Label("Saving conversation…", systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(theme.palette.textMuted)
            } else if controller.callMarkerUnconfirmed {
                Label("Call history markers couldn’t be confirmed.", systemImage: "exclamationmark.circle")
                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
            } else if controller.historySyncFailed {
                Label("Chat saved; agent history sync interrupted", systemImage: "exclamationmark.circle")
                    .foregroundStyle(theme.palette.textMuted)
            } else if controller.hasSavedTranscripts {
                Label("Saved to this chat", systemImage: "checkmark.circle")
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
        .font(.satCaption)
        .multilineTextAlignment(.center)
    }

    private var controls: some View {
        VStack(spacing: 18) {
            if case .failed(let message) = controller.phase {
                Text(message)
                    .font(.satSubheadline)
                    .foregroundStyle(theme.palette.textMuted)
                    .multilineTextAlignment(.center)
                Button("Try voice again") { controller.retry() }
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(theme.palette.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.palette.border))
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                    count: dynamicType.isAccessibilitySize ? 2 : 4), alignment: .center, spacing: 18) {
                control(controller.isMuted ? "Unmute" : "Mute",
                        symbol: controller.isMuted ? "mic.slash.fill" : "mic.fill",
                        selected: controller.isMuted, disabled: !controller.phase.isActive) { controller.toggleMute() }
                VStack(spacing: 8) {
                    SATRoutePicker(tint: UIColor(theme.palette.text))
                        .frame(width: 56, height: 56)
                        .background(theme.palette.surface, in: Circle())
                    Text(controller.route.label).font(.satCaption)
                        .foregroundStyle(theme.palette.textMuted)
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Audio output, \(controller.route.label)")
                if controller.canStopReply {
                    control("Stop reply", symbol: "stop.fill") { controller.stopReply() }
                }
                control(controller.phase == .ended ? "Done" : "End", symbol: "phone.down.fill", destructive: true) {
                    Task {
                        await controller.end()
                        dismiss()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 16)
        .background(theme.palette.bg)
    }

    private func control(_ title: String, symbol: String, selected: Bool = false, destructive: Bool = false,
                         disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 56, height: 56)
                    .foregroundStyle(destructive || selected ? Color.white : theme.palette.text)
                    .background(destructive ? theme.palette.danger : selected ? theme.palette.primaryStrong : theme.palette.surface, in: Circle())
                Text(title).font(.satCaption).foregroundStyle(theme.palette.textMuted)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var phaseLabel: String {
        if let recovery = controller.replyStatus { return recovery }
        return switch controller.phase {
        case .idle: "Ready when you are"
        case .requestingPermission: "Checking microphone"
        case .connecting: "Connecting"
        case .listening: controller.isMuted ? "Microphone muted" : "I’m listening"
        case .thinking: "Thinking it through"
        case .speaking: "\(controller.agent.displayName) is speaking"
        case .reconnecting: "Reconnecting audio"
        case .failed: "Let’s reconnect"
        case .ended: "Conversation ended"
        }
    }

    private var phaseHint: String {
        if controller.isMuted { return "Tap Unmute whenever you’re ready." }
        switch controller.phase {
        case .listening, .speaking: return "Speak naturally. You can interrupt."
        case .thinking: return "Your teammate is working on your response."
        case .connecting, .requestingPermission: return "Getting your voice connection ready."
        case .reconnecting: return "Trying to restore this call’s audio connection."
        case .failed: return "You can retry or continue in chat."
        case .ended: return "Pick up where you left off in chat."
        case .idle: return "A little conversation. A lot off your plate."
        }
    }
}

private struct SATRoutePicker: UIViewRepresentable {
    let tint: UIColor
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.activeTintColor = tint
        picker.tintColor = tint
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
        uiView.activeTintColor = tint
    }
}

/// Only an explicit Collapse action may keep audio alive after this presentation leaves.
@Observable @MainActor
final class SATTalkCallPresentation {
    private var isCollapsing = false
    deinit {}
    var shouldEndOnDisappear: Bool { !isCollapsing }
    func appeared() { isCollapsing = false }
    func collapse(_ action: () -> Void) { isCollapsing = true; action() }
}
