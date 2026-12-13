import SwiftUI

struct AgentsTeamsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    let agents: [AgentSummary]
    var onRequestCreateTeam: () -> Void = {}

    @State private var teams: [TeamItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selectedTeam: TeamItem?

    private var agentByID: [String: AgentSummary] {
        Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0) })
    }

    var body: some View {
        Group {
            if loading {
                SATShimmerStack(rows: 4).padding(.top, 8)
            } else if let error {
                SATEmptyState(
                    icon: "person.2",
                    title: "Teams unavailable",
                    message: error,
                    actionTitle: "Retry",
                    action: { Task { await load() } }
                )
            } else if teams.isEmpty {
                SATEmptyState(
                    icon: "person.2",
                    title: "No teams yet",
                    message: "Group agents into teams for meetings, rules, and coordinated work.",
                    actionTitle: "Create team",
                    action: onRequestCreateTeam
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                            teamCard(team)
                                .contentShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
                                .onTapGesture {
                                    SATHaptics.light()
                                    selectedTeam = team
                                }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint("Opens team configuration")
                                .satStaggeredAppear(index: min(index, 8))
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
            guard note.userInfo?["area"] as? String == AgentsAreaMode.teams.rawValue else { return }
            Task { await load() }
        }
        .sheet(item: $selectedTeam) { team in
            CreateTeamSheet(agents: agents, team: team) { saved in
                upsertTeam(saved)
            }
            .satModalEnvironments(session: session, theme: theme)
        }
    }

    @ViewBuilder
    private func teamCard(_ team: TeamItem) -> some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(team.displayName).font(.satHeadline).foregroundStyle(p.text)
                    Text("\(team.members.count) member\(team.members.count == 1 ? "" : "s")")
                        .font(.satCaption).foregroundStyle(p.textMuted)
                }
                Spacer(minLength: 0)
                if let lead = team.lead, !lead.isEmpty {
                    SATLabelPill(text: "Lead: \(displayName(for: lead))", tone: .accent)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.textMuted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(team.members, id: \.self) { memberID in
                        memberChip(memberID, isLead: memberID == team.lead)
                    }
                }
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        let p = theme.palette
        return RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
            .fill(p.surface.opacity(0.94))
            .shadow(color: p.shadowSoft, radius: 10, y: 5)
            .overlay(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous).stroke(p.border.opacity(0.35), lineWidth: 1))
    }

    @ViewBuilder
    private func memberChip(_ memberID: String, isLead: Bool) -> some View {
        let p = theme.palette
        let agent = agentByID[memberID]
        HStack(spacing: 6) {
            if let agent {
                SATAgentAvatar(agent: agent, size: .xs, content: .emojiOrInitial)
            } else {
                SATAgentAvatar(agentId: memberID, size: .xs)
            }
            Text(displayName(for: memberID)).font(.satCaption.weight(.semibold)).foregroundStyle(p.text)
            if isLead {
                Image(systemName: "star.fill").font(.caption2).foregroundStyle(p.primary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(
            Capsule().fill(isLead ? p.primarySoft.opacity(0.55) : p.surfaceMuted.opacity(0.65))
                .overlay(Capsule().stroke(p.border.opacity(0.35), lineWidth: 1))
        )
    }

    private func displayName(for id: String) -> String {
        agentByID[id]?.displayName ?? id
    }

    private func upsertTeam(_ team: TeamItem) {
        withAnimation(SATMotion.spring) {
            if let index = teams.firstIndex(where: { $0.id == team.id }) {
                teams[index] = team
            } else {
                teams.insert(team, at: 0)
            }
            teams.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        if session.usePreviewData { teams = PreviewData.teams; return }
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected"; return }
        do { teams = try await api.fetchTeams() }
        catch let err { error = UserFacingError.message(for: err) }
    }
}
