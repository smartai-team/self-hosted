import SwiftUI

struct SATChatRecordedPlan: Identifiable, Equatable {
    let id: String
    let author: String?
    let plan: SATActionPlanData

    var authorLabel: String? {
        let name = author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty, name.lowercased() != "system" else { return nil }
        return name.hasPrefix("@") ? name : "@\(name)"
    }
}

struct ChatInfoSheet: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let target: ChatThreadTarget
    let agents: [AgentSummary]
    var agentPlan: SATChatTaskList?
    var actionPlans: [SATChatRecordedPlan] = []

    var onReset: () -> Void
    var onSummarize: () -> Void
    var onAgentClick: (AgentSummary) -> Void

    var body: some View {
        let p = theme.palette
        NavigationStack {
            List {
                Section("Context") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(targetTitle)
                            .font(.satHeadline)
                        if let subtitle = targetSubtitle {
                            Text(subtitle)
                                .font(.satCaption)
                                .foregroundStyle(p.textMuted)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let agentPlan {
                    Section {
                        SATChatTaskListCard(list: agentPlan)
                            .padding(.vertical, 4)
                    }
                }

                if !actionPlans.isEmpty {
                    Section("Action plans") {
                        ForEach(actionPlans) { entry in
                            VStack(alignment: .leading, spacing: 8) {
                                if let author = entry.authorLabel {
                                    Text(author)
                                        .font(.satCaption.weight(.semibold))
                                        .foregroundStyle(p.textMuted)
                                }
                                SATActionPlanPanel(data: entry.plan, defaultAgentId: entry.author)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Actions") {
                    Button(action: {
                        dismiss()
                        onSummarize()
                    }) {
                        Label("Summarize Chat", systemImage: "text.quote")
                    }

                    Button(role: .destructive, action: {
                        dismiss()
                        onReset()
                    }) {
                        Label("Reset Session", systemImage: "trash")
                    }
                }

                if !participants.isEmpty {
                    Section("Agents in this chat") {
                        ForEach(participants) { agent in
                            Button {
                                onAgentClick(agent)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    agentAvatar(agent)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(agent.displayName)
                                            .font(.satSubheadline.weight(.semibold))
                                            .foregroundStyle(p.text)
                                        if let role = agent.role {
                                            Text(role)
                                                .font(.satCaption2)
                                                .foregroundStyle(p.textMuted)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(p.textMuted)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Chat Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var targetTitle: String {
        switch target {
        case .session(let s): s.displayTitle
        case .meeting(let m): m.title
        }
    }

    private var targetSubtitle: String? {
        switch target {
        case .session(let s): s.subtitle
        case .meeting(let m): m.displayStatus
        }
    }

    private var participants: [AgentSummary] {
        let ids: [String]
        switch target {
        case .session(let s):
            ids = s.agentId != nil ? [s.agentId!] : []
        case .meeting(let m):
            ids = m.participantIds ?? []
        }
        // Filter out 'human' if it exists in participantIds
        let filteredIds = ids.filter { $0.lowercased() != "human" }
        return agents.filter { filteredIds.contains($0.id) }
    }

    @ViewBuilder
    private func agentAvatar(_ agent: AgentSummary) -> some View {
        SATAgentAvatar(agent: agent, size: .medium)
    }
}
