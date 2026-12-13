import SwiftUI

struct SettingsIOSAutomationsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    var body: some View {
        let p = theme.palette
        ZStack {
            SATBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    automationsHero(palette: p)
                    prerequisitesCard(palette: p)
                    shortcutActionsSection(palette: p)
                    recipesSection(palette: p)
                    openShortcutsSection(palette: p)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("iOS Automations")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func automationsHero(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        LinearGradient(
                            colors: [p.primary, p.primaryStrong],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Shortcuts + AI on device")
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                    Text("Run agents, pings, and task summaries from Siri, the Action button, widgets, and automations—without opening the app.")
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("These actions appear as first-class steps in the Shortcuts app, like premium Action Set apps—chained with Calendar, Focus, location, and more.")
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(p.surface.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(p.border.opacity(0.45), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func prerequisitesCard(palette p: SATThemePalette) -> some View {
        SettingsSectionHeader(title: "Before you automate")
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                prerequisiteRow(
                    icon: "person.crop.circle.badge.checkmark",
                    title: "Signed in",
                    ok: session.phase == .active && !session.usePreviewData,
                    detail: session.usePreviewData ? "Demo mode cannot call Shortcuts APIs." : (session.phase == .active ? "Ready" : "Open the app and connect a workspace."),
                    palette: p
                )
                SettingsDivider()
                prerequisiteRow(
                    icon: "building.2.fill",
                    title: "Workspace connected",
                    ok: session.activeWorkspace != nil && !session.usePreviewData,
                    detail: session.activeWorkspace?.displayName ?? "Pick a workspace in Settings.",
                    palette: p
                )
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func prerequisiteRow(icon: String, title: String, ok: Bool, detail: String, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ok ? Color(red: 0.12, green: 0.72, blue: 0.45) : p.textMuted)
                .font(.body.weight(.semibold))
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: icon)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(detail)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func shortcutActionsSection(palette p: SATThemePalette) -> some View {
        SettingsSectionHeader(title: "App actions in Shortcuts")
        SettingsCard {
            shortcutActionRow(
                icon: "sparkles",
                title: "Ask Agent",
                detail: "Send a message and get reply text for the next step (email, note, notification).",
                palette: p
            )
            SettingsDivider()
            shortcutActionRow(
                icon: "bolt.fill",
                title: "Ping Agent",
                detail: "Wake an agent with an optional note—great after Focus or location triggers.",
                palette: p
            )
            SettingsDivider()
            shortcutActionRow(
                icon: "checklist",
                title: "List Open Tasks",
                detail: "Returns a text summary you can pass to another agent or share.",
                palette: p
            )
            SettingsDivider()
            shortcutActionRow(
                icon: "app.badge",
                title: "Open Smart AI Teams",
                detail: "Jump to Chat, Tasks, Agents, or other tabs from any automation.",
                palette: p
            )
        }
        Text("In Shortcuts, tap + → search **Smart AI Teams**, or find **App Shortcuts** under the app name.")
            .font(.satCaption)
            .foregroundStyle(p.textMuted)
            .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func shortcutActionRow(icon: String, title: String, detail: String, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(p.primaryStrong)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(detail)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func recipesSection(palette p: SATThemePalette) -> some View {
        SettingsSectionHeader(title: "Example automations")
        VStack(spacing: 10) {
            recipeCard(
                title: "Morning brief",
                steps: "6:30 AM → List Open Tasks → Ask Agent to summarize priorities → Show notification",
                palette: p
            )
            recipeCard(
                title: "After a meeting",
                steps: "Back Tap → Ask Agent to draft follow-ups from clipboard → Open Mail draft",
                palette: p
            )
            recipeCard(
                title: "Focus mode handoff",
                steps: "Focus ends → Ping your lead agent → Open Chat tab",
                palette: p
            )
        }
    }

    @ViewBuilder
    private func recipeCard(title: String, steps: String, palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(p.text)
            Text(steps)
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.surfaceMuted.opacity(0.35))
        )
    }

    @ViewBuilder
    private func openShortcutsSection(palette p: SATThemePalette) -> some View {
        SettingsSectionHeader(title: "Get started")
        VStack(spacing: 12) {
            SATButton(title: "Open Shortcuts app", systemImage: "arrow.up.forward.app", kind: .primary) {
                SATHaptics.light()
                openShortcutsApp()
            }
            SATButton(title: "Copy deep link: Chat", systemImage: "link", kind: .secondary) {
                UIPasteboard.general.string = "smartaiteam://chat"
                SATHaptics.success()
            }
        }
        Text("Web Mission Control cannot run on-device automations. This section is iPhone-only and uses Apple’s App Intents so your workspace stays authenticated via the app.")
            .font(.satCaption2)
            .foregroundStyle(p.textMuted)
            .padding(.top, 4)
    }

    private func openShortcutsApp() {
        guard let url = URL(string: "shortcuts://") else { return }
        UIApplication.shared.open(url)
    }
}
