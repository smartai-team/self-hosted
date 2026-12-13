import SwiftUI

struct SATAgentRichContentView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let text: String
    var style: SATChatMarkdown.BubbleStyle = .assistant
    var defaultAgentId: String?
    var includePartialArtifacts: Bool = true
    var interactiveDisabled: Bool = false
    var isStreaming: Bool = false
    var onInteractiveSubmit: ((String) -> Void)?

    @State private var revealStructured = false

    private var parsed: ParsedAgentMessage {
        SATAgentRichContent.parse(text, includePartialArtifacts: includePartialArtifacts, isStreaming: isStreaming)
    }

    var body: some View {
        let p = theme.palette
        VStack(alignment: style == .user ? .trailing : .leading, spacing: 12) {
            if !parsed.cleanMarkdown.isEmpty {
                if style == .assistant {
                    SATChatVisualReply(markdown: parsed.cleanMarkdown, streaming: isStreaming)
                } else {
                    SATChatMarkdownText(
                    markdown: parsed.cleanMarkdown,
                    style: style,
                    alreadyPrepared: true,
                    linkAgentMentions: true
                )
                .accessibilityLabel(markdownAccessibilityLabel)
                }
            }

            if shouldRevealStructured {
                structuredContent(palette: p)
            }
        }
        .frame(maxWidth: .infinity, alignment: style == .user ? .trailing : .leading)
        .onAppear {
            guard !revealStructured else { return }
            scheduleStructuredReveal(immediate: !isStreaming)
        }
        .onChange(of: isStreaming) { wasStreaming, streaming in
            if streaming {
                revealStructured = false
            } else if wasStreaming {
                scheduleStructuredReveal(immediate: false)
            }
        }
    }

    private var markdownAccessibilityLabel: String {
        let plain = parsed.cleanMarkdown
            .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
        return style == .user ? "You said: \(plain)" : "Assistant message: \(plain)"
    }

    private var shouldRevealStructured: Bool {
        revealStructured && (
            parsed.interactiveQuestions != nil
                || !parsed.media.isEmpty
        )
    }

    @ViewBuilder
    private func structuredContent(palette p: SATThemePalette) -> some View {
        if style == .assistant, let interactive = parsed.interactiveQuestions {
            SATInteractiveQuestionsPanel(payload: interactive, disabled: interactiveDisabled) { message, _ in
                onInteractiveSubmit?(message)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }

        if !parsed.media.isEmpty, let tenantBase = session.tenantBaseURL {
            VStack(alignment: .leading, spacing: 10) {
                Text("Artifacts")
                    .font(.satCaption2.weight(.bold))
                    .foregroundStyle(p.textMuted)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(parsed.media.enumerated()), id: \.offset) { index, path in
                    if let url = SATChatMedia.mediaURL(tenantBase: tenantBase, displayPath: path) {
                        SATChatMediaArtifactCard(
                            path: path,
                            mediaURL: url,
                            accessToken: session.tenantToken,
                            isUser: style == .user
                        )
                        .satStaggeredAppear(index: index)
                    }
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func scheduleStructuredReveal(immediate: Bool) {
        if isStreaming {
            revealStructured = false
            return
        }
        let delay: Duration = immediate ? .milliseconds(120) : .milliseconds(420)
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !isStreaming else { return }
            withAnimation(SATMotion.spring) {
                revealStructured = true
            }
        }
    }
}

struct SATChatTaskListCard: View {
    @Environment(\.satTheme) private var theme
    let list: SATChatTaskList

    var body: some View {
        let p = theme.palette
        let total = list.items.count
        let complete = list.completedCount
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Agent plan")
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(p.textMuted)
                Text(list.title)
                    .font(.satSubheadline.weight(.bold))
                    .foregroundStyle(p.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            progressBar(complete: complete, total: total, palette: p)
            Text("\(complete) of \(total) done")
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
            if let blocker = list.blocker, !blocker.isEmpty {
                Text(blocker)
                    .font(.satSubheadline)
                    .foregroundStyle(p.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(list.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(p.border.opacity(0.45))
                            .frame(height: 1)
                    }
                    itemRow(item, palette: p)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let rows = list.items.map { "\($0.status.label), \($0.title)" }.joined(separator: ". ")
        return "Agent plan. \(list.title). \(rows)"
    }

    private func progressBar(complete: Int, total: Int, palette p: SATThemePalette) -> some View {
        let fraction = total == 0 ? 0 : CGFloat(complete) / CGFloat(total)
        return Capsule()
            .fill(p.surfaceMuted)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(p.primary)
                    .scaleEffect(x: max(fraction, 0.04), y: 1, anchor: .leading)
            }
            .frame(height: 4)
            .accessibilityHidden(true)
    }

    private func itemRow(_ item: SATChatTaskList.Item, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(statusColor(item.status, palette: p))
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(item.status == .cancelled ? p.textMuted : p.text)
                    .strikethrough(item.status == .cancelled, color: p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = item.note, !note.isEmpty {
                    Text(note)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(item.status.label)
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(statusColor(item.status, palette: p))
        }
        .padding(.vertical, 8)
    }

    private func statusColor(_ status: SATChatTaskList.Item.Status, palette p: SATThemePalette) -> Color {
        switch status {
        case .done: p.success
        case .doing: p.primaryStrong
        case .blocked: p.danger
        case .todo, .cancelled: p.textMuted
        }
    }
}

struct SATChatPlanCelebrationBanner: View {
    @Environment(\.satTheme) private var theme
    let summary: String

    var body: some View {
        let p = theme.palette
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.body.weight(.semibold))
                .symbolEffect(.bounce, options: .nonRepeating)
                .foregroundStyle(p.primaryStrong)
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent run complete")
                    .font(.satCaption.weight(.bold))
                    .foregroundStyle(p.text)
                Text(summary)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(p.surface.opacity(0.92)))
                .shadow(color: p.shadowSoft, radius: 12, y: 6)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Agent run complete. \(summary)")
    }
}
