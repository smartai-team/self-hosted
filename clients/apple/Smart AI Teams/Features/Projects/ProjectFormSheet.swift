import SwiftUI

struct ProjectFormSheet: View {
    enum Mode: Identifiable {
        case create
        case edit(ProjectItem)

        var id: String {
            switch self {
            case .create: "create"
            case .edit(let p): p.id
            }
        }

        var title: String {
            switch self {
            case .create: "New project"
            case .edit: "Edit project"
            }
        }
    }

    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    var onSaved: (ProjectItem) -> Void

    @State private var name = ""
    @State private var colorHex = SATProjectColors.defaultHex
    @State private var prompt = ""
    @State private var working = false
    @State private var error: String?

    private let presetColors = ["#6366f1", "#0ea5e9", "#10b981", "#f59e0b", "#ef4444", "#64748b"]

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        fieldLabel("Name", palette: p)
                        TextField("Project name", text: $name)
                            .padding(12)
                            .background(fieldBackground(p))

                        fieldLabel("Color", palette: p)
                        colorPicker

                        fieldLabel("Context for agents", palette: p)
                        TextField("Optional prompt or description…", text: $prompt, axis: .vertical)
                            .lineLimit(3...8)
                            .padding(12)
                            .background(fieldBackground(p))

                        SATButton(title: mode.title == "New project" ? "Create project" : "Save project", systemImage: "checkmark.circle.fill", isLoading: working) {
                            Task { await save() }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if let error {
                            Text(error).font(.satFootnote).foregroundStyle(p.danger)
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear(perform: seed)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    @ViewBuilder
    private var colorPicker: some View {
        let p = theme.palette
        HStack(spacing: 10) {
            ForEach(presetColors, id: \.self) { hex in
                let selected = colorHex.lowercased() == hex.lowercased()
                Button {
                    SATHaptics.selection()
                    colorHex = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 32, height: 32)
                        .overlay(
                            Circle().stroke(selected ? p.primary : Color.clear, lineWidth: 3)
                        )
                }
            }
        }
    }

    private func fieldLabel(_ text: String, palette p: SATThemePalette) -> some View {
        Text(text).font(.satSubheadline).foregroundStyle(p.textMuted)
    }

    private func fieldBackground(_ p: SATThemePalette) -> some View {
        RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
            .fill(p.surfaceMuted.opacity(0.55))
    }

    private func seed() {
        guard case .edit(let project) = mode else { return }
        name = project.name
        colorHex = SATProjectColors.normalizedHex(project.color)
        prompt = project.prompt ?? project.description ?? ""
    }

    @MainActor
    private func save() async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let color = SATProjectColors.normalizedHex(colorHex)
        let context = prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        working = true
        error = nil
        defer { working = false }

        if session.usePreviewData {
            let id: String = {
                if case .edit(let p) = mode { return p.id }
                return "preview-\(Int.random(in: 1000...9999))"
            }()
            let item = ProjectItem(
                id: id,
                name: trimmed,
                color: color,
                prompt: context.isEmpty ? nil : context,
                description: context.isEmpty ? nil : context,
                teamIds: [],
                updatedAt: nil
            )
            onSaved(item)
            dismiss()
            SATHaptics.success()
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let saved: ProjectItem
            switch mode {
            case .create:
                saved = try await api.createProject(name: trimmed, color: color, prompt: context)
            case .edit(let project):
                saved = try await api.updateProject(
                    id: project.id,
                    name: trimmed,
                    color: color,
                    prompt: context,
                    teamIds: project.teamIds ?? []
                )
            }
            SATHaptics.success()
            onSaved(saved)
            dismiss()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}
