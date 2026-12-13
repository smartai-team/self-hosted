import SwiftUI

struct AgentsReportsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    let agents: [AgentSummary]
    let onOpenAgent: (String) -> Void

    @State private var runs: [PulseRunRecord] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selectedRun: PulseRunRecord?

    private var agentByID: [String: AgentSummary] {
        Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0) })
    }

    var body: some View {
        Group {
            if loading {
                SATShimmerStack(rows: 5).padding(.top, 8)
            } else if let error {
                SATEmptyState(icon: "chart.bar.doc.horizontal", title: "Reports unavailable", message: error, actionTitle: "Retry", action: { Task { await load() } })
            } else if runs.isEmpty {
                SATEmptyState(icon: "chart.bar.doc.horizontal", title: "No pulse reports yet", message: "When agents complete pulses, summaries appear here for review.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(runs.enumerated()), id: \.element.id) { index, run in
                            reportCard(run).satStaggeredAppear(index: min(index, 8))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .satFloatingTabBarContentInset(extra: 12)
                }
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .satAgentsAreaRefresh)) { note in
            guard note.userInfo?["area"] as? String == AgentsAreaMode.reports.rawValue else { return }
            Task { await load() }
        }
        .fullScreenCover(item: $selectedRun) { run in
            NavigationStack {
                AgentReportDetailView(
                    run: run,
                    agent: agentByID[run.agentId ?? "main"],
                    onOpenAgent: onOpenAgent,
                    onClose: { selectedRun = nil }
                )
            }
        }
    }

    @ViewBuilder
    private func reportCard(_ run: PulseRunRecord) -> some View {
        let p = theme.palette
        let agentID = run.agentId ?? "main"
        let agent = agentByID[agentID]
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SATLabelPill(text: run.succeeded ? "OK" : "Error", tone: run.succeeded ? .success : .danger)
                Spacer()
                Text(formatTimestamp(run.finishedAt ?? run.createdAt)).font(.satCaption).foregroundStyle(p.textMuted)
            }
            Text(run.name ?? run.jobId ?? "Pulse run").font(.satHeadline).foregroundStyle(p.text)
            Button { onOpenAgent(agentID) } label: {
                HStack(spacing: 8) {
                    if let agent {
                        SATAgentAvatar(agent: agent, size: .xs, content: .emojiOrInitial)
                    } else {
                        SATAgentAvatar(agentId: agentID, size: .xs)
                    }
                    Text(agent?.displayName ?? agentID).font(.satCaption.weight(.semibold)).foregroundStyle(p.primary)
                }
            }
            .buttonStyle(.plain)
            if let summary = run.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                reportMarkdownPreview(summary, palette: p)
            } else if let err = run.error?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
                Text(err).font(.satSubheadline).foregroundStyle(.red.opacity(0.85)).lineLimit(3)
            }
        }
        .padding(16)
        .contentShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surface.opacity(0.94))
                .shadow(color: p.shadowSoft, radius: 10, y: 5)
                .overlay(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous).stroke(p.border.opacity(0.35), lineWidth: 1))
        )
        .onTapGesture {
            SATHaptics.light()
            selectedRun = run
        }
    }

    private func reportMarkdownPreview(_ markdown: String, palette p: SATThemePalette) -> some View {
        Text(SATChatMarkdown.attributedString(from: markdown, style: .assistant, palette: p))
            .font(.satSubheadline)
            .foregroundStyle(p.text)
            .lineLimit(3)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formatTimestamp(_ raw: String?) -> String {
        guard let raw, let date = SATDateFormat.parseISO(raw) else { return "—" }
        return SATDateFormat.mediumDateTime(date)
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData { runs = PreviewData.pulseRuns; return }
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected"; return }
        do { runs = try await api.fetchPulseRuns() }
        catch let err { error = UserFacingError.message(for: err) }
    }
}

private struct AgentReportDetailView: View {
    @Environment(\.satTheme) private var theme
    let run: PulseRunRecord
    let agent: AgentSummary?
    let onOpenAgent: (String) -> Void
    let onClose: () -> Void

    private var agentID: String { run.agentId ?? "main" }

    private var title: String {
        run.name ?? run.jobId ?? "Pulse report"
    }

    private var reportMarkdown: String? {
        guard let summary = run.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else {
            return nil
        }
        return summary
    }

    private var errorText: String? {
        guard let error = run.error?.trimmingCharacters(in: .whitespacesAndNewlines), !error.isEmpty else {
            return nil
        }
        return error
    }

    var body: some View {
        let p = theme.palette
        ZStack {
            SATBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    reportHeader(palette: p)

                    SATCard {
                        VStack(alignment: .leading, spacing: 14) {
                            if let reportMarkdown {
                                SATChatMarkdownText(markdown: reportMarkdown, style: .assistant)
                            } else if let errorText {
                                Text(errorText)
                                    .font(.satBody)
                                    .foregroundStyle(.red.opacity(0.9))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Text("No report content was returned for this run.")
                                    .font(.satBody)
                                    .foregroundStyle(p.textMuted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
        }
        .navigationBarBackButtonHidden(true)
        .navigationTitle("Report")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    SATHaptics.light()
                    onClose()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                        Text("Reports")
                            .font(.satSubheadline.weight(.semibold))
                    }
                }
                .accessibilityLabel("Back to reports")
            }
        }
        .toolbar(.visible, for: .navigationBar)
    }

    private func reportHeader(palette p: SATThemePalette) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SATLabelPill(text: run.succeeded ? "OK" : "Error", tone: run.succeeded ? .success : .danger)
                    Spacer()
                    Text(formatTimestamp(run.finishedAt ?? run.createdAt))
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                }

                Text(title)
                    .font(.satTitle3.weight(.semibold))
                    .foregroundStyle(p.text)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    SATHaptics.light()
                    onClose()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        onOpenAgent(agentID)
                    }
                } label: {
                    HStack(spacing: 8) {
                        if let agent {
                            SATAgentAvatar(agent: agent, size: .xs, content: .emojiOrInitial)
                        } else {
                            SATAgentAvatar(agentId: agentID, size: .xs)
                        }
                        Text(agent?.displayName ?? agentID)
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(p.primary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func formatTimestamp(_ raw: String?) -> String {
        guard let raw, let date = SATDateFormat.parseISO(raw) else { return "—" }
        return SATDateFormat.mediumDateTime(date)
    }
}
