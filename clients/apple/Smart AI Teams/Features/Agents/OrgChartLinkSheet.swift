import SwiftUI

struct OrgChartLinkSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let agents: [AgentSummary]
    let doc: SATOrgChart.Document
    let agentIDs: [String]
    var onSaved: (SATOrgChart.Document) -> Void

    @State private var agentId: String = ""
    @State private var parentId: String = SATOrgChart.humanID
    @State private var working = false
    @State private var error: String?

    private var activeAgents: [AgentSummary] {
        agents.filter { $0.disabled != true && $0.id != SATOrgChart.humanID }
    }

    private var agentOptions: [SATPopupMenuItem] {
        activeAgents.map { agent in
            SATPopupMenuItem(id: agent.id, title: agent.displayName, subtitle: "@\(agent.id)", agent: agent)
        }
    }

    private var parentOptions: [SATPopupMenuItem] {
        [SATPopupMenuItem(id: SATOrgChart.humanID, title: "You (top level)", systemImage: "person")] + agentOptions
    }

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                Form {
                    Section("Agent") {
                        SATPopupSelectField(placeholder: "Choose agent", items: agentOptions, selection: $agentId)
                    }
                    Section("Supervisor") {
                        SATPopupSelectField(placeholder: "Choose supervisor", items: parentOptions, selection: $parentId)
                    }
                    if let error {
                        Section {
                            Text(error).foregroundStyle(p.danger).font(.satCaption)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Add to org chart")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(working || agentId.isEmpty)
                }
            }
            .onAppear {
                if agentId.isEmpty { agentId = activeAgents.first?.id ?? "" }
            }
        }
    }

    @MainActor
    private func save() async {
        working = true
        error = nil
        defer { working = false }
        let parent = parentId == SATOrgChart.humanID ? SATOrgChart.humanID : parentId
        guard let result = SATOrgChart.setParent(doc: doc, agentId: agentId, parent: parent, agentIDs: agentIDs) else { return }
        if let err = result.error {
            error = err
            return
        }
        let overlay = SATOrgChart.formatOverlay(doc: result.doc)

        if session.usePreviewData {
            SATHaptics.success()
            onSaved(result.doc)
            dismiss()
            return
        }
        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }
        do {
            try await api.saveAgentsMdOverlay(overlay)
            SATHaptics.success()
            onSaved(result.doc)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}
