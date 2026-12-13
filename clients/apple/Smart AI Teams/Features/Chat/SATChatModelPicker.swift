import SwiftUI

/// Per-message selection, using SAT's existing model/routing contract. Voice is separate.
struct SATChatModelPicker: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedModel: String?
    @State private var models: [String] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    option("Agent default", id: nil)
                    option("Auto", id: SATChatModels.workspaceAutoToken)
                } footer: {
                    Text("Applies to typed messages in this chat. Auto uses your workspace’s routing and connected providers. Voice keeps its own audio model.")
                }
                if loading { ProgressView("Loading available models…") }
                if let error {
                    Section {
                        Text(error).foregroundStyle(theme.palette.textMuted)
                        Button("Retry model list") { Task { await load() } }
                    }
                }
                Section("Models") {
                    ForEach(models, id: \.self) { id in option(SATChatModels.displayTitle(for: id), id: id) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.palette.bg)
            .navigationTitle("Chat model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .onChange(of: session.voiceSessionIdentity) { _, _ in dismiss() }
            .task { await load() }
        }
    }

    private func option(_ title: String, id: String?) -> some View {
        Button {
            selectedModel = id
            dismiss()
        } label: {
            HStack {
                Text(title).foregroundStyle(theme.palette.text)
                Spacer()
                if selectedModel == id { Image(systemName: "checkmark").foregroundStyle(theme.palette.primaryStrong) }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selectedModel == id ? [.isSelected] : [])
    }

    @MainActor private func load() async {
        loading = true; error = nil
        defer { loading = false }
        if session.usePreviewData { models = SATChatModels.characteristicModelIDs; return }
        let identity = session.voiceSessionIdentity
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected"; return }
        let catalog = api.fetchSupportedModelCatalog()
        guard identity == session.voiceSessionIdentity, !Task.isCancelled else { return }
        // Supported choices are public display data. Funding and actual provider
        // availability remain enforced when the workspace accepts a message.
        models = Array(Set(catalog.models ?? [])).sorted { SATChatModels.displayTitle(for: $0) < SATChatModels.displayTitle(for: $1) }
    }
}
