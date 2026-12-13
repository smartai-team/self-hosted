import SwiftUI

struct NewMeetingSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let agents: [AgentSummary]
    var onCreated: (MeetingItem) -> Void

    @State private var title = ""
    @State private var participantIds: Set<String> = []
    @State private var startNow = true
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Schedule a multi-agent meeting thread. Pick who joins and open the room when you are ready.")
                            .font(.satFootnote)
                            .foregroundStyle(p.textMuted)

                        Text("Title")
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                        TextField("e.g. Launch sync", text: $title)
                            .padding(12)
                            .background(fieldBackground(p))

                        Text("Participants")
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                        if agents.isEmpty {
                            Text("No agents available in this workspace.")
                                .font(.satCaption)
                                .foregroundStyle(p.textMuted)
                        } else {
                            MeetingParticipantChipLayout(spacing: 8) {
                                ForEach(agents) { agent in
                                    let selected = participantIds.contains(agent.id)
                                    Button {
                                        SATHaptics.selection()
                                        if selected { participantIds.remove(agent.id) }
                                        else { participantIds.insert(agent.id) }
                                    } label: {
                                        HStack(spacing: 6) {
                                            SATAgentAvatar(agent: agent, size: .xs, content: .emojiOrInitial)
                                            Text(agent.displayName)
                                                .font(.satCaption)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .foregroundStyle(selected ? Color.white : p.text)
                                        .background(
                                            Capsule().fill(selected ? p.primary : p.surfaceMuted.opacity(0.7))
                                        )
                                    }
                                }
                            }
                        }

                        Toggle("Start now", isOn: $startNow)
                            .font(.satSubheadline)
                            .tint(p.primary)

                        if let error {
                            Text(error)
                                .font(.satFootnote)
                                .foregroundStyle(p.danger)
                        }

                        SATButton(
                            title: startNow ? "Start meeting" : "Schedule meeting",
                            systemImage: "person.3.fill",
                            isLoading: working
                        ) {
                            Task { await create() }
                        }
                        .disabled(
                            title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || participantIds.isEmpty
                        )
                    }
                    .padding(20)
                }
            }
            .navigationTitle("New meeting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if participantIds.isEmpty, let first = agents.first?.id {
                    participantIds = [first]
                }
            }
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    private func fieldBackground(_ p: SATThemePalette) -> some View {
        RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
            .fill(p.surfaceMuted.opacity(0.55))
    }

    @MainActor
    private func create() async {
        let meetingTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !meetingTitle.isEmpty, !participantIds.isEmpty else { return }
        let ids = Array(participantIds).sorted()
        working = true
        error = nil
        defer { working = false }

        if session.usePreviewData {
            let item = MeetingItem(
                id: "mtg-\(Int.random(in: 1000...9999))",
                teamId: "_adhoc",
                title: meetingTitle,
                scheduledAt: SATDateFormat.encodeISO(Date()),
                status: startNow ? "in_progress" : "scheduled",
                type: "text",
                participantIds: ids,
                messages: [],
                createdAt: nil,
                updatedAt: nil
            )
            onCreated(item)
            dismiss()
            SATHaptics.success()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            let created = try await api.createMeeting(
                title: meetingTitle,
                participantIds: ids,
                status: startNow ? "in_progress" : "scheduled"
            )
            SATHaptics.success()
            onCreated(created)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

/// Wrapping chip row for meeting participants (matches task assignee chips).
private struct MeetingParticipantChipLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: .unspecified
            )
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var frames: [CGRect] = []

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: y + rowHeight), frames)
    }
}
