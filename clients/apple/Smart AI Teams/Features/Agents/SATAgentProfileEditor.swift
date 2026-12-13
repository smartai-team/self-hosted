import SwiftUI
import UIKit

struct SATAgentProfileEditor: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let agent: AgentSummary
    let onSaved: (AgentSummary) -> Void
    @State private var draft: SATAgentProfileDraft
    @State private var baseline: SATAgentProfileDraft
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    @State private var requiresReload = false

    init(agent: AgentSummary, onSaved: @escaping (AgentSummary) -> Void) {
        self.agent = agent
        self.onSaved = onSaved
        let value = SATAgentProfileDraft(name: agent.displayName, iconId: agent.iconId, colorId: agent.iconColorId)
        _draft = State(initialValue: value)
        _baseline = State(initialValue: value)
    }

    private var preview: AgentSummary {
        agent.applyingProfile(name: draft.normalizedName, iconId: draft.iconId, iconColorId: draft.colorId)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 16) {
                        SATAgentAvatar(agent: preview, size: .hero, resolveFromDirectory: false)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(draft.normalizedName.isEmpty ? agent.displayName : draft.normalizedName).font(.satTitle3)
                            Text("@\(agent.id)").font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        }
                    }
                    if loading { ProgressView("Loading saved profile…") }
                    if let error {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error).font(.satFootnote).foregroundStyle(theme.palette.danger)
                            if requiresReload { Button("Reload profile") { Task { await load() } } }
                        }
                        .accessibilityElement(children: .contain)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Display name").font(.satHeadline)
                        TextField("Display name", text: $draft.name)
                            .font(.satBody)
                            .padding(12)
                            .background(theme.palette.surfaceMuted, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("agent-profile-name")
                        if !draft.isValid {
                            Text("Use a name between 1 and 64 characters.").font(.satCaption).foregroundStyle(theme.palette.danger)
                        }
                    }
                    section("Team agents") {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(SATProfileIcon.AgentCharacter.allCases, id: \.rawValue) { character in
                                choice(label: character.rawValue.capitalized, selected: draft.character == character) {
                                    draft.pickCharacter(character)
                                } content: {
                                    avatar(icon: SATAgentProfileDraft.variant(character, hex: draft.bodyHex), color: draft.colorId)
                                }
                            }
                        }
                    }
                    if draft.character != nil {
                        section("Character color") {
                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(SATAgentProfileDraft.bodyColors, id: \.hex) { color in
                                    choice(label: "\(color.name) character", selected: draft.bodyHex == color.hex) {
                                        draft.pickBodyColor(color.hex)
                                    } content: {
                                        Circle().fill(Color(hex: color.hex)).frame(width: 36, height: 36)
                                            .overlay(Circle().stroke(theme.palette.border, lineWidth: 1))
                                    }
                                }
                            }
                        }
                    }
                    section("Marks") {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(SATAgentProfileDraft.marks, id: \.self) { icon in
                                choice(label: icon.capitalized, selected: isSelectedMark(icon)) {
                                    draft.iconId = icon
                                } content: { avatar(icon: icon, color: draft.colorId) }
                            }
                        }
                    }
                    section("Background color") {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(SATAgentProfileDraft.backgrounds, id: \.self) { color in
                                choice(label: "\(color.capitalized) background", selected: draft.colorId == color) {
                                    draft.pickBackground(color)
                                } content: { avatar(icon: draft.backgroundPreviewIcon, color: color) }
                            }
                        }
                        ColorPicker("Custom background", selection: backgroundColor, supportsOpacity: false)
                            .font(.satBody)
                            .padding(.top, 8)
                    }
                }
                .padding(20)
                .foregroundStyle(theme.palette.text)
                .disabled(loading || saving)
            }
            .background(SATBackground())
            .navigationTitle("Edit agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .disabled(loading || saving || requiresReload || !draft.isValid || draft == baseline)
                        .accessibilityIdentifier("agent-profile-save")
                }
            }
            .interactiveDismissDisabled(saving)
            .task { await load() }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 48), spacing: 8)]

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.satHeadline)
            content()
        }
    }

    private func avatar(icon: String, color: String) -> some View {
        SATAgentAvatar(agentId: agent.id, displayName: draft.normalizedName, iconId: icon,
                       iconColorId: color, size: .medium, resolveFromDirectory: false)
    }

    private func choice<Content: View>(label: String, selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content().frame(width: 48, height: 48)
                .background(selected ? theme.palette.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? theme.palette.primary : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func isSelectedMark(_ icon: String) -> Bool {
        if icon == "initials", case .initials = SATProfileIcon.visual(iconId: draft.iconId, colorId: draft.colorId)?.glyph { return true }
        return draft.iconId == icon
    }

    private var backgroundColor: Binding<Color> {
        Binding(get: {
            Color(hex: SATProfileIcon.visual(iconId: draft.iconId, colorId: draft.colorId)?.fillHex ?? "#4f46e5")
        }, set: { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            draft.pickBackground(String(format: "#%02x%02x%02x", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())))
        })
    }

    @MainActor private func load() async {
        loading = true
        error = nil
        requiresReload = false
        defer { loading = false }
        var current = agent
        if !session.usePreviewData {
            guard let api = session.makeTenantAPI() else {
                error = "Connect a workspace to load this profile."
                requiresReload = true
                return
            }
            do {
                let detail = try await api.fetchAgent(id: agent.id)
                let saved = detail.savedProfile
                current = agent.applyingProfile(name: detail.name, iconId: saved.iconId, iconColorId: saved.colorId)
            } catch {
                self.error = UserFacingError.message(for: error)
                requiresReload = true
                return
            }
        }
        draft = SATAgentProfileDraft(name: current.displayName, iconId: current.iconId, colorId: current.iconColorId)
        baseline = draft
    }

    @MainActor private func save() async {
        guard draft.isValid, draft != baseline, !saving, !requiresReload else { return }
        saving = true
        error = nil
        defer { saving = false }
        if session.usePreviewData {
            let saved = agent.applyingProfile(name: draft.normalizedName, iconId: draft.iconId, iconColorId: draft.colorId)
            SATAgentIdentityDirectory.shared.remember(id: agent.id, name: saved.name, iconId: saved.iconId,
                iconColorId: saved.iconColorId, authoritative: true)
            onSaved(saved)
            dismiss()
            return
        }
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected."; return }
        let workspace = session.activeWorkspace?.id
        do {
            let saved = try await api.updateAgentProfile(id: agent.id, draft: draft)
            guard session.activeWorkspace?.id == workspace else { dismiss(); return }
            onSaved(agent.applyingProfile(name: saved.name, iconId: saved.iconId, iconColorId: saved.iconColorId))
            dismiss()
        } catch {
            self.error = "Couldn’t confirm the save. Reload this profile before trying again."
            requiresReload = true
        }
    }
}
