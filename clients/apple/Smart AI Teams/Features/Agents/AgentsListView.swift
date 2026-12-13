import SwiftUI

struct AgentsListView: View {
    @Environment(\.satTheme) private var theme
    @Binding var agents: [AgentSummary]
    let loading: Bool
    let error: String?
    let onRetry: () -> Void
    let onCreate: () -> Void
    let onPing: (AgentSummary) -> Void
    let onEdit: (AgentSummary) -> Void

    var body: some View {
        Group {
            if loading {
                SATShimmerStack(rows: 5).padding(.top, 12)
            } else if let error {
                SATEmptyState(
                    icon: "person.3",
                    title: "Agents unavailable",
                    message: error,
                    actionTitle: "Retry",
                    action: onRetry
                )
            } else if agents.isEmpty {
                SATEmptyState(
                    icon: "person.3",
                    title: "No agents yet",
                    message: "Add specialists to your team. Each agent gets its own workspace files and chat thread.",
                    actionTitle: "Create agent",
                    action: onCreate
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
                            ZStack(alignment: .trailing) {
                                NavigationLink(value: agent) {
                                    HStack(spacing: 12) {
                                        agentInfo(agent)
                                        Color.clear
                                            .frame(width: 96, height: 44)
                                            .accessibilityHidden(true)
                                    }
                                    .padding(16)
                                    .background { agentCardBackground }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("agent.profile.\(agent.id)")

                                HStack(spacing: 8) {
                                    Menu {
                                        Button { onEdit(agent) } label: {
                                            Label("Edit agent", systemImage: "person.crop.circle.badge.pencil")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(theme.palette.text)
                                            .frame(width: 44, height: 44)
                                            .background(theme.palette.surfaceMuted, in: Circle())
                                    }
                                    .accessibilityLabel("Actions for \(agent.displayName)")
                                    pingButton(agent)
                                }
                                .padding(.trailing, 16)
                            }
                            .satStaggeredAppear(index: min(index, 8))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .satFloatingTabBarContentInset(extra: 12)
                }
            }
        }
    }

    @ViewBuilder
    private func agentInfo(_ agent: AgentSummary) -> some View {
        let p = theme.palette
        HStack(spacing: 16) {
            SATAgentAvatar(agent: agent, size: .large)

            VStack(alignment: .leading, spacing: 4) {
                Text(agent.displayName)
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
                Text(agent.role ?? agent.id)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
            }
            .opacity(agent.disabled == true ? 0.55 : 1)

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted.opacity(0.7))
        }
    }

    @ViewBuilder
    private func pingButton(_ agent: AgentSummary) -> some View {
        Button {
            onPing(agent)
        } label: {
            Image(systemName: "bolt.fill")
                .font(.body.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(
                    LinearGradient(
                        colors: [Color(hex: "#059669"), Color(hex: "#0891b2")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(Circle())
                .shadow(color: Color(hex: "#059669").opacity(0.35), radius: 8, y: 4)
        }
        .buttonStyle(SATPressStyle())
        .accessibilityLabel("Ping \(agent.displayName)")
    }

    private var agentCardBackground: some View {
        let p = theme.palette
        return RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
            .fill(p.surface.opacity(0.94))
            .shadow(color: p.shadowSoft, radius: 10, y: 5)
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(p.border.opacity(0.35), lineWidth: 1)
            )
    }
}
