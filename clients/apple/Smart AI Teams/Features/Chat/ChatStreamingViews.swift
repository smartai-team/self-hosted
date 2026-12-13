import SwiftUI

// MARK: - Activity / thinking chrome

struct SATChatActivityRow: View {
    @Environment(\.satTheme) private var theme
    let title: String
    let stage: String
    var item: ChatTraceItem? = nil
    var isActive: Bool = false

    private var marks: [SATActivityMark] {
        guard let item else { return [] }
        return SATActivityChips.marks(for: item)
    }

    var body: some View {
        let p = theme.palette
        HStack(spacing: 8) {
            if marks.isEmpty {
                SATChatPulseDot(isActive: isActive)
            } else {
                SATActivityMarkStack(marks: marks, isActive: isActive)
            }
            Text(title)
                .font(.satSubheadline.weight(.bold))
                .foregroundStyle(p.text)
                .lineLimit(2)
                .satThinkingShimmer(active: isActive)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stage). \(title)")
    }
}

struct SATActivityMarkStack: View {
    let marks: [SATActivityMark]
    var isActive: Bool

    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                SATActivityMarkView(mark: mark, isActive: isActive)
                    .zIndex(Double(marks.count - index))
            }
        }
        .accessibilityHidden(true)
    }
}

struct SATActivityMarkView: View {
    @Environment(\.satTheme) private var theme
    let mark: SATActivityMark
    var isActive: Bool

    var body: some View {
        let p = theme.palette
        ZStack {
            Circle()
                .fill(fill)
                .overlay(Circle().stroke(p.surface, lineWidth: 1.5))
            Text(glyph)
                .font(.system(size: markGlyphSize, weight: .black))
                .foregroundStyle(glyphColor)
        }
        .frame(width: 20, height: 20)
        .opacity(isActive ? 1 : 0.92)
    }

    private var markGlyphSize: CGFloat {
        if case .skill = mark { return 13 }
        return 10
    }

    private var glyph: String {
        switch mark {
        case .connector(let id):
            String(id.prefix(1)).uppercased()
        case .skill:
            "/"
        case .sat:
            "S"
        }
    }

    private var fill: Color {
        switch mark {
        case .connector:
            Color(red: 0.388, green: 0.4, blue: 0.945).opacity(0.16)
        case .skill:
            Color(red: 0.486, green: 0.227, blue: 0.929)
        case .sat:
            Color(red: 0.063, green: 0.725, blue: 0.506).opacity(0.16)
        }
    }

    private var glyphColor: Color {
        switch mark {
        case .connector:
            Color(red: 0.31, green: 0.27, blue: 0.9)
        case .skill:
            .white
        case .sat:
            Color(red: 0.02, green: 0.47, blue: 0.34)
        }
    }
}

struct SATChatThinkingRow: View {
    @Environment(\.satTheme) private var theme
    var isActive: Bool = false

    var body: some View {
        let p = theme.palette
        HStack(spacing: 10) {
            SATChatPulseDot(isActive: isActive)
            Text("Working through the next step")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(p.text)
                .satThinkingShimmer(active: isActive)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

struct SATChatPulseDot: View {
    @Environment(\.satTheme) private var theme
    var isActive: Bool

    var body: some View {
        let p = theme.palette
        ZStack {
            Circle()
                .fill(p.primary.opacity(0.15))
                .frame(width: 18, height: 18)
                .scaleEffect(isActive ? 1.08 : 1)
                .animation(isActive ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default, value: isActive)
            Circle()
                .fill(p.primary)
                .frame(width: 8, height: 8)
        }
        .frame(width: 22, height: 22)
    }
}

// MARK: - Live assistant run body

struct SATChatRunTimeline: View {
    @Environment(\.satTheme) private var theme
    let segments: [ChatRunSegment]
    var traces: [ChatTraceItem] = []
    var isStreaming: Bool
    var defaultAgentId: String?
    var artifactBaseURL: URL? = nil
    var onInteractiveSubmit: ((String) -> Void)?
    var settledApprovals: [String: SATApprovalDecision] = [:]
    var onApproval: ((SATConnectorApproval, SATApprovalDecision) async -> Void)?

    private var artifacts: [SATPublishedArtifact] {
        SATChatArtifacts.collect(segments: segments, traces: traces)
    }

    private var approvals: [SATConnectorApproval] {
        var seen = Set<String>()
        var found: [SATConnectorApproval] = []
        for segment in segments {
            guard case .text(_, let content) = segment else { continue }
            for approval in SATChatApprovals.extract(from: content).approvals where seen.insert(approval.id).inserted {
                found.append(approval)
            }
        }
        return found
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                let trailing = index == segments.count - 1
                segmentView(segment, isActive: isStreaming && trailing)
            }
            if !artifacts.isEmpty {
                SATChatArtifactStrip(artifacts: artifacts, baseURL: artifactBaseURL) { url in
                    SATChatLinks.present(url)
                }
            }
            if !approvals.isEmpty {
                SATChatApprovalList(
                    approvals: approvals,
                    settled: settledApprovals,
                    disabled: isStreaming,
                    onDecision: onApproval
                )
            }
            if isStreaming, segments.isEmpty {
                SATTypingIndicator(style: .inline)
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: ChatRunSegment, isActive: Bool) -> some View {
        switch segment {
        case .activity(_, let items):
            let visible = ChatActivityLabels.visibleActivityItems(items)
            if let latest = visible.last {
                SATChatActivityRow(
                    title: ChatActivityLabels.title(for: latest),
                    stage: ChatActivityLabels.stage(for: latest),
                    item: latest,
                    isActive: isActive
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        case .thinking:
            SATChatThinkingRow(isActive: isActive)
                .transition(.opacity.combined(with: .move(edge: .top)))
        case .subagent(_, _, let agentId, let status, let latestLabel, _, let responseText, let error):
            SATChatSubAgentRow(
                agentId: agentId,
                status: status,
                latestLabel: latestLabel,
                responseText: responseText,
                error: error,
                isActive: isActive || status == "queued" || status == "running"
            )
            .transition(.opacity.combined(with: .move(edge: .top)))
        case .text(_, let content):
            let visible = SATChatApprovals.extract(from: content).cleanText
            if !visible.isEmpty {
                SATAgentRichContentView(
                    text: visible,
                    style: .assistant,
                    defaultAgentId: defaultAgentId,
                    includePartialArtifacts: false,
                    interactiveDisabled: isStreaming,
                    isStreaming: isStreaming,
                    onInteractiveSubmit: onInteractiveSubmit
                )
            }
        case .ignored:
            EmptyView()
        }
    }
}

struct SATChatSubAgentRow: View {
    @Environment(\.satTheme) private var theme
    let agentId: String
    let status: String
    let latestLabel: String
    var responseText: String?
    var error: String?
    var isActive: Bool = false

    private var stage: String {
        switch status.lowercased() {
        case "done": "Done"
        case "error": "Failed"
        case "queued": "Queued"
        default: "Working"
        }
    }

    private var title: String {
        let agent = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = agent.isEmpty ? "@agent" : (agent.hasPrefix("@") ? agent : "@\(agent)")
        let label = latestLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty { return handle }
        return "\(handle) · \(label)"
    }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 6) {
            SATChatActivityRow(title: title, stage: stage, item: ChatTraceItem(
                id: "subagent-\(agentId)",
                kind: "status",
                phase: "subagent",
                name: nil,
                detail: nil,
                label: title
            ), isActive: isActive)
            if let error, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(error)
                    .font(.satCaption.weight(.medium))
                    .foregroundStyle(p.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let responseText,
                      !responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !isActive {
                Text(responseText)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SATChatArtifactStrip: View {
    @Environment(\.satTheme) private var theme
    let artifacts: [SATPublishedArtifact]
    var baseURL: URL?
    var onOpen: (URL) -> Void

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 8) {
            Text(artifacts.count == 1 ? "Published artifact" : "Published artifacts (\(artifacts.count))")
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(p.textMuted)
            ForEach(artifacts) { artifact in
                SATChatArtifactCard(artifact: artifact, baseURL: baseURL, onOpen: onOpen)
            }
        }
    }
}

struct SATChatArtifactCard: View {
    #if targetEnvironment(macCatalyst)
    @Environment(MacWorkspaceHistory.self) private var history: MacWorkspaceHistory?
    #endif
    @Environment(\.satTheme) private var theme
    let artifact: SATPublishedArtifact
    var baseURL: URL?
    var onOpen: (URL) -> Void

    private var destination: URL? {
        SATChatArtifacts.openURL(for: artifact, tenantBase: baseURL)
    }

    var body: some View {
        let p = theme.palette
        Button {
            guard let destination else { return }
            SATHaptics.light()
            #if targetEnvironment(macCatalyst)
            if let history, ["http", "https"].contains(destination.scheme?.lowercased() ?? "") {
                history.open(.published(destination, artifact.title))
                return
            }
            #endif
            onOpen(destination)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(LinearGradient(colors: [p.primary, p.primaryStrong], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(artifact.title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .multilineTextAlignment(.leading)
                    Text(meta)
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                    if destination != nil {
                        Text("Open")
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(p.primaryStrong)
                    }
                }
                Spacer(minLength: 0)
                if destination != nil {
                    Image(systemName: "arrow.up.right")
                        .font(.satCaption.weight(.bold))
                        .foregroundStyle(p.textMuted)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(p.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(p.border.opacity(0.45), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(destination == nil)
        .accessibilityLabel("Published artifact \(artifact.title)")
    }

    private var meta: String {
        [artifact.kindLabel, artifact.path].compactMap { value in
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }.joined(separator: " · ")
    }
}

struct SATChatApprovalList: View {
    let approvals: [SATConnectorApproval]
    var settled: [String: SATApprovalDecision] = [:]
    var disabled: Bool
    var onDecision: ((SATConnectorApproval, SATApprovalDecision) async -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(approvals) { approval in
                SATChatApprovalCard(
                    approval: approval,
                    settledDecision: settled[approval.id],
                    disabled: disabled
                ) { decision in
                    await onDecision?(approval, decision)
                }
            }
        }
    }
}

struct SATChatApprovalCard: View {
    @Environment(\.satTheme) private var theme
    let approval: SATConnectorApproval
    var settledDecision: SATApprovalDecision?
    var disabled: Bool
    var onDecision: (SATApprovalDecision) async -> Void

    @State private var busy: SATApprovalDecision?

    private var settled: SATApprovalDecision? {
        if let settledDecision { return settledDecision }
        switch (approval.status ?? "").lowercased() {
        case "executed": return .allow
        case "denied": return .deny
        default: return nil
        }
    }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SATActivityMarkView(mark: .connector(approval.connectorId.isEmpty ? approval.connectorTitle : approval.connectorId), isActive: false)
                Text(approval.connectorTitle)
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(p.textMuted)
                Spacer(minLength: 0)
            }
            Text(approval.cardTitle)
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)
            if let settled {
                Text(settled.chipLabel)
                    .font(.satCaption.weight(.bold))
                    .foregroundStyle(settled == .deny ? p.danger : p.success)
            } else if approval.isOpen {
                HStack(spacing: 8) {
                    allowControl
                    decisionButton("Deny", decision: .deny, prominent: false)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.surfaceMuted.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(p.border.opacity(0.4), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var allowControl: some View {
        if approval.canAlwaysAllow {
            Menu {
                Button("Allow for 1 hour") { choose(.allowWindow) }
                Button("Always allow") { choose(.alwaysAllow) }
            } label: {
                decisionLabel(busy == .allow ? "Allowing…" : "Allow", prominent: true)
            } primaryAction: {
                choose(.allow)
            }
            .disabled(disabled || busy != nil)
        } else {
            decisionButton(busy == .allow ? "Allowing…" : "Allow", decision: .allow, prominent: true)
        }
    }

    private func decisionButton(_ title: String, decision: SATApprovalDecision, prominent: Bool) -> some View {
        Button {
            choose(decision)
        } label: {
            decisionLabel(busy == decision ? (decision == .deny ? "Denying…" : "Allowing…") : title, prominent: prominent)
        }
        .buttonStyle(.plain)
        .disabled(disabled || busy != nil)
    }

    private func decisionLabel(_ title: String, prominent: Bool) -> some View {
        let p = theme.palette
        return Text(title)
            .font(.satCaption.weight(.semibold))
            .foregroundStyle(prominent ? p.primaryOn : p.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(prominent ? p.primary : p.surface)
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(prominent ? Color.clear : p.border.opacity(0.7), lineWidth: 1)
                    )
            )
    }

    private func choose(_ decision: SATApprovalDecision) {
        guard busy == nil, settled == nil else { return }
        SATHaptics.light()
        busy = decision
        Task {
            await onDecision(decision)
            busy = nil
        }
    }
}
