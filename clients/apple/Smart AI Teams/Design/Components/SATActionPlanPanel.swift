import SwiftUI

struct SATActionPlanPanel: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let data: SATActionPlanData
    var defaultAgentId: String?
    var revealIndex: Int = 0

    @State private var expanded = false
    @State private var showRaw = false

    private var creates: [SATActionPlanCreate] { data.creates ?? [] }
    private var wakeAgents: [SATActionPlanWakeAgent] {
        (data.wakeAgents ?? []).filter { !$0.agentId.isEmpty }
    }
    private var updates: [SATActionPlanData.SATActionPlanUpdate] { data.updates ?? [] }
    private var comments: [SATActionPlanData.SATActionPlanComment] { data.comments ?? [] }

    private var summaryLine: String {
        var parts: [String] = []
        if !creates.isEmpty {
            parts.append("\(creates.count) task\(creates.count == 1 ? "" : "s") created")
        }
        if !wakeAgents.isEmpty {
            parts.append("\(wakeAgents.count) agent\(wakeAgents.count == 1 ? "" : "s") woken")
        }
        if !updates.isEmpty {
            parts.append("\(updates.count) update\(updates.count == 1 ? "" : "s")")
        }
        if !comments.isEmpty {
            parts.append("\(comments.count) comment\(comments.count == 1 ? "" : "s")")
        }
        return parts.isEmpty ? "Plan ready" : parts.joined(separator: " · ")
    }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 0) {
            Button {
                SATHaptics.light()
                withAnimation(SATMotion.springSnappy) { expanded.toggle() }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(p.primarySoft.opacity(0.75))
                            .frame(width: 36, height: 36)
                        Image(systemName: "list.bullet.rectangle.portrait.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(p.primaryStrong)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Action plan")
                            .font(.satSubheadline.weight(.bold))
                            .foregroundStyle(p.text)
                        Text(summaryLine)
                            .font(.satCaption)
                            .foregroundStyle(p.textMuted)
                            .multilineTextAlignment(.leading)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.textMuted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Action plan")
            .accessibilityValue(summaryLine)
            .accessibilityHint(expanded ? "Collapse details" : "Expand to view tasks and agents")

            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Button(showRaw ? "Summary" : "Raw JSON") {
                            withAnimation(SATMotion.springSnappy) { showRaw.toggle() }
                        }
                        .font(.satCaption2.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(p.primary)
                        .accessibilityLabel(showRaw ? "Show summary" : "Show raw JSON")
                    }
                    .padding(.top, 12)

                    if showRaw {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(rawJSON)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(p.text)
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(p.surfaceMuted.opacity(0.65)))
                    } else {
                        if !creates.isEmpty {
                            sectionTitle("Creates", palette: p)
                            ForEach(Array(creates.enumerated()), id: \.offset) { index, create in
                                createRow(create, palette: p)
                                    .satStaggeredAppear(index: index)
                            }
                        }

                        if !wakeAgents.isEmpty {
                            sectionTitle("Wake agents", palette: p)
                            ForEach(Array(wakeAgents.enumerated()), id: \.element.id) { index, wake in
                                wakeRow(wake, palette: p)
                                    .satStaggeredAppear(index: index)
                            }
                        }

                        if !updates.isEmpty {
                            sectionTitle("Updates", palette: p)
                            ForEach(Array(updates.enumerated()), id: \.offset) { index, update in
                                updateRow(update, palette: p)
                                    .satStaggeredAppear(index: index)
                            }
                        }

                        if !comments.isEmpty {
                            sectionTitle("Comments", palette: p)
                            ForEach(Array(comments.enumerated()), id: \.offset) { _, comment in
                                commentRow(comment, palette: p)
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(p.primarySoft.opacity(theme.colorScheme == .dark ? 0.22 : 0.42))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(p.primary.opacity(0.22), lineWidth: 1)
                )
        )
        .satStaggeredAppear(index: revealIndex)
    }

    private var rawJSON: String {
        guard let data = try? JSONEncoder().encode(data),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    @ViewBuilder
    private func sectionTitle(_ title: String, palette p: SATThemePalette) -> some View {
        Text(title.uppercased())
            .font(.satCaption2.weight(.bold))
            .tracking(0.1)
            .foregroundStyle(p.textMuted)
            .padding(.top, 2)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func createRow(_ create: SATActionPlanCreate, palette p: SATThemePalette) -> some View {
        Button {
            SATHaptics.light()
            if let title = create.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                SATAppNavigation.navigateToTask(matchingTitle: title)
            }
        } label: {
            rowChrome(palette: p) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(create.title ?? "Untitled")
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if let priority = create.priority, !priority.isEmpty {
                        Text(priority.uppercased())
                            .font(.satCaption2.weight(.bold))
                            .foregroundStyle(p.primaryStrong)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(p.primarySoft.opacity(0.7)))
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                }
                if let description = create.description, !description.isEmpty {
                    Text(description)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let assignees = create.assigneeIds, !assignees.isEmpty {
                    Text(assignees.map { "@\($0)" }.joined(separator: ", "))
                        .font(.satCaption2)
                        .foregroundStyle(p.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(createAccessibilityLabel(create))
        .accessibilityHint("Opens matching task in Tasks")
    }

    @ViewBuilder
    private func wakeRow(_ wake: SATActionPlanWakeAgent, palette p: SATThemePalette) -> some View {
        Button {
            SATHaptics.light()
            SATAppNavigation.navigateToAgent(id: wake.agentId)
        } label: {
            rowChrome(palette: p) {
                HStack {
                    Text("@\(wake.agentId)")
                        .font(.satCaption.weight(.semibold))
                        .foregroundStyle(p.primaryStrong)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                }
                if !wake.message.isEmpty {
                    Text(wake.message)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Agent \(wake.agentId)")
        .accessibilityHint("Opens agent profile")
    }

    @ViewBuilder
    private func updateRow(_ update: SATActionPlanData.SATActionPlanUpdate, palette p: SATThemePalette) -> some View {
        let label = updateSummary(update)
        if let taskId = update.taskId, !taskId.isEmpty {
            Button {
                SATHaptics.light()
                SATAppNavigation.navigateToTask(id: taskId)
            } label: {
                rowChrome(palette: p) {
                    HStack {
                        Text(label)
                            .font(.satCaption)
                            .foregroundStyle(p.text)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(p.textMuted)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Task update, \(label)")
            .accessibilityHint("Opens task detail")
        } else {
            Text(label)
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func commentRow(_ comment: SATActionPlanData.SATActionPlanComment, palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let author = comment.author, !author.isEmpty {
                Text("@\(author)")
                    .font(.satCaption2.weight(.semibold))
                    .foregroundStyle(p.primaryStrong)
            }
            if let content = comment.content, !content.isEmpty {
                SATChatMarkdownText(markdown: content, style: .assistant, alreadyPrepared: false)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surfaceMuted.opacity(0.55)))
    }

    @ViewBuilder
    private func rowChrome(palette p: SATThemePalette, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface.opacity(0.9)))
    }

    private func createAccessibilityLabel(_ create: SATActionPlanCreate) -> String {
        var parts = [create.title ?? "Untitled task"]
        if let priority = create.priority, !priority.isEmpty { parts.append("priority \(priority)") }
        if let assignees = create.assigneeIds, !assignees.isEmpty {
            parts.append("assigned to \(assignees.joined(separator: ", "))")
        }
        return parts.joined(separator: ", ")
    }

    private func updateSummary(_ update: SATActionPlanData.SATActionPlanUpdate) -> String {
        var parts: [String] = []
        if let taskId = update.taskId { parts.append(taskId) }
        if let status = update.status { parts.append("→ \(status)") }
        if let title = update.title, !title.isEmpty { parts.append("(\(title))") }
        return parts.joined(separator: " ")
    }
}
