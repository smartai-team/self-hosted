import SwiftUI

struct NewChannelSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let agents: [AgentSummary]
    var onCreated: (ChatSession) -> Void

    @State private var channelName = ""
    @State private var agentId = "main"
    @State private var working = false
    @State private var error: String?

    private var agentMenuItems: [SATPopupMenuItem] {
        agents.map { agent in
            SATPopupMenuItem(
                id: agent.id,
                title: agent.displayName,
                subtitle: "@\(agent.id)",
                agent: agent
            )
        }
    }

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Channel")
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                        TextField("Name (e.g. launch)", text: $channelName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(fieldBackground(p))

                        SATPopupSelectField(
                            label: "Primary agent",
                            placeholder: "Choose agent",
                            items: agentMenuItems,
                            selection: $agentId,
                            searchable: agents.count > 8,
                            searchPlaceholder: "Search agents…"
                        )

                        if let error {
                            Text(error)
                                .font(.satFootnote)
                                .foregroundStyle(p.danger)
                        }

                        SATButton(title: "Create channel", systemImage: "number", isLoading: working) {
                            Task { await create() }
                        }
                        .disabled(channelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("New channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if let first = agents.first?.id { agentId = first }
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
        let name = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^#+", with: "", options: .regularExpression)
        guard !name.isEmpty else { return }
        working = true
        error = nil
        defer { working = false }

        if session.usePreviewData {
            let item = ChatSession(
                id: "ch-\(name)",
                agentId: agentId,
                title: "#\(name)",
                sessionKey: nil,
                channelId: "channel-\(name)",
                channelName: name,
                mode: "custom",
                lastMessageAt: nil,
                lastSnippet: nil,
                updatedAt: nil,
                createdAt: nil,
                isPinned: nil,
                isUnread: nil
            )
            onCreated(item)
            dismiss()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            let created = try await api.createChatSession(agentId: agentId, channelName: name)
            SATHaptics.success()
            onCreated(created)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

struct NewSubchatSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let agentId: String
    var onCreated: (ChatSession) -> Void

    @State private var title = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Subchat name", text: $title)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                                    .fill(p.surfaceMuted.opacity(0.55))
                            )
                        Text("Creates a separate thread with @\(agentId) without replacing the main DM.")
                            .font(.satFootnote)
                            .foregroundStyle(p.textMuted)
                        if let error {
                            Text(error).font(.satFootnote).foregroundStyle(.red)
                        }
                        SATButton(title: "Create subchat", systemImage: "bubble.left.and.bubble.right", isLoading: working) {
                            Task { await create() }
                        }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("New subchat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    @MainActor
    private func create() async {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        working = true
        error = nil
        defer { working = false }

        if session.usePreviewData {
            let item = ChatSession(
                id: "sub-\(Int.random(in: 1000...9999))",
                agentId: agentId,
                title: name,
                sessionKey: nil,
                channelId: nil,
                channelName: nil,
                mode: "custom",
                lastMessageAt: nil,
                lastSnippet: nil,
                updatedAt: nil,
                createdAt: nil,
                isPinned: nil,
                isUnread: nil
            )
            onCreated(item)
            dismiss()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            let created = try await api.createChatSession(agentId: agentId, mode: "custom", title: name)
            SATHaptics.success()
            onCreated(created)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}
