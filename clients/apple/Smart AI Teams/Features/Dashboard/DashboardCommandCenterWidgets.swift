import SwiftUI

struct DashboardCommandCenterWidget: View {
    @Environment(\.satTheme) private var theme
    @Bindable var model: DashboardViewModel
    let kind: CommandCenterWidgetKind
    let action: () -> Void

    private var content: CommandCenterWidgetContent {
        DashboardCommandCenterLogic.content(for: kind, summary: model.commandCenter)
    }

    var body: some View {
        DashboardWidgetShell(title: content.title, subtitle: content.eyebrow) {
            if model.loadingCommandCenter {
                RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.75))
                    .frame(height: 120)
                    .satShimmer()
            } else if content.needsSetup {
                setupBody
            } else {
                metricBody
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            SATHaptics.light()
            action()
        }
    }

    @ViewBuilder
    private var metricBody: some View {
        let p = theme.palette
        VStack(spacing: 8) {
            ForEach(content.rows) { row in
                HStack {
                    Text(row.label)
                        .font(.subheadline)
                        .foregroundStyle(p.textMuted)
                    Spacer(minLength: 8)
                    Text(row.value)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(p.surfaceMuted.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var setupBody: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                if let title = content.setupTitle {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(p.text)
                }
                if let detail = content.setupDetail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(p.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.primarySoft.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            if !content.setupSteps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(content.setupSteps.enumerated()), id: \.offset) { index, step in
                        HStack(spacing: 8) {
                            Text("\(index + 1)")
                                .font(.caption2.weight(.black))
                                .foregroundStyle(p.primaryStrong)
                                .frame(width: 20, height: 20)
                                .background(p.surface)
                                .clipShape(Circle())
                            Text(step)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(p.textMuted)
                        }
                    }
                }
            }

            if let cta = content.setupCTA {
                Text("\(cta) →")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.primaryStrong)
            }
        }
    }
}

struct DashboardAiBriefWidget: View {
    @Environment(\.satTheme) private var theme
    @Environment(AppSession.self) private var session
    let item: HomeLayoutItem
    var fallbackBrief: String?

    @State private var runtime: DashboardAiWidgetRuntime?
    @State private var loading = true
    @State private var error: String?

    private var title: String {
        let custom = item.payload?.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !custom.isEmpty { return custom }
        return item.widgetType == .customPrompt ? "Custom prompt" : "Daily brief"
    }

    var body: some View {
        DashboardWidgetShell(title: title, subtitle: aiSubtitle) {
            if loading {
                RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.75))
                    .frame(height: 100)
                    .satShimmer()
            } else if runtime?.running == true {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Agent is drafting your brief…")
                        .font(.subheadline)
                        .foregroundStyle(theme.palette.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            } else if let text = displayedText, !text.isEmpty {
                Text(text)
                    .font(.satBody)
                    .foregroundStyle(theme.palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(theme.palette.danger)
            } else {
                Text("Configure this AI widget on the web dashboard to schedule automated briefs.")
                    .font(.caption)
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
        .task(id: item.id) { await loadRuntime() }
    }

    private var aiSubtitle: String {
        if let agent = runtime?.config?.agentId, !agent.isEmpty {
            return "@\(agent) · AI summary"
        }
        return "AI summary"
    }

    private var displayedText: String? {
        if let content = runtime?.content?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty {
            return content
        }
        if let brief = fallbackBrief?.trimmingCharacters(in: .whitespacesAndNewlines), !brief.isEmpty {
            return brief
        }
        return nil
    }

    private func loadRuntime() async {
        loading = true
        defer { loading = false }
        if session.usePreviewData {
            runtime = DashboardAiWidgetRuntime(
                widgetInstanceId: item.i,
                config: DashboardAiWidgetConfig(kind: "daily_brief", agentId: "main", model: nil, intervalId: nil, scheduleExpr: nil, scheduleTz: nil, customPrompt: nil, label: nil),
                content: fallbackBrief ?? "Your team shipped onboarding work, has 3 open tasks, and 2 agents online. Review approvals and pulse the main agent for the next move.",
                running: false,
                lastRunAt: nil,
                lastFinishedAt: nil,
                lastOutcome: "ok",
                lastError: nil,
                updatedAt: nil
            )
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Session unavailable."
            return
        }
        do {
            runtime = try await api.fetchDashboardAiWidget(id: item.i)
            error = nil
        } catch {
            runtime = nil
            self.error = nil
        }
    }
}
