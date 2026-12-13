import SwiftUI

struct NativeSkillsDiscoverPanel: View {
    @Environment(\.satTheme) private var theme

    @Binding var searchQuery: String
    let repositories: [SkillRepositoryItem]
    let candidates: [SkillDiscoverCandidate]
    let installedIds: Set<String>
    let loading: Bool
    let installingId: String?
    let onRefresh: () -> Void
    let onInstall: (SkillDiscoverCandidate) -> Void
    let onSelect: (SkillDiscoverCandidate) -> Void
    let onImportFile: () -> Void
    let onOpenWeb: () -> Void

    private var filtered: [SkillDiscoverCandidate] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return candidates }
        return candidates.filter {
            $0.id.lowercased().contains(q)
                || $0.name.lowercased().contains(q)
                || ($0.sourceRepo?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                importHero

                HStack(spacing: 8) {
                    SATLabelPill(text: "\(repositories.count) repos", tone: .neutral)
                    SATLabelPill(text: "\(candidates.count) skills", tone: .accent)
                    Spacer()
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(.body.weight(.semibold))
                    }
                    .disabled(loading)
                }

                searchBar

                if loading, candidates.isEmpty {
                    SATShimmerStack(rows: 5)
                } else if filtered.isEmpty {
                    SATEmptyState(
                        icon: "sparkle.magnifyingglass",
                        title: searchQuery.isEmpty ? "No skills found" : "No matches",
                        message: searchQuery.isEmpty
                            ? "Pull to refresh or add a repository on web."
                            : "Try another search term."
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, skill in
                            discoverRow(skill)
                                .satStaggeredAppear(index: min(index, 8))
                        }
                    }
                }

                SkillsWebCTA(
                    title: "Advanced marketplace",
                    message: "Add custom GitHub repos, safety scans, and bulk install on Mission Control web.",
                    actionTitle: "Open on web",
                    action: onOpenWeb
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private var importHero: some View {
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.title2)
                        .foregroundStyle(theme.palette.primaryStrong)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Import SKILL.md")
                            .font(.satHeadline)
                        Text("Share a playbook from Files, Shortcuts, or another app.")
                            .font(.satCaption)
                            .foregroundStyle(theme.palette.textMuted)
                    }
                }
                SATButton(title: "Choose file", systemImage: "doc.badge.plus", kind: .secondary, action: onImportFile)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.palette.textMuted)
            TextField("Search discover catalog", text: $searchQuery)
                .font(.satSubheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.palette.surface.opacity(0.92))
        )
    }

    private func discoverRow(_ skill: SkillDiscoverCandidate) -> some View {
        let installed = installedIds.contains(skill.id)
        let isInstalling = installingId == skill.id

        return SATCard(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    SATHaptics.light()
                    onSelect(skill)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(skill.displayName)
                            .font(.satSubheadline.weight(.semibold))
                            .foregroundStyle(theme.palette.text)
                        Text("/\(skill.id)")
                            .font(.satCaption.monospaced())
                            .foregroundStyle(theme.palette.textMuted)
                            .lineLimit(1)
                        if let repo = skill.sourceRepo {
                            Text(repoDisplayName(repo))
                                .font(.satCaption2)
                                .foregroundStyle(theme.palette.textMuted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)
                if installed {
                    SATLabelPill(text: "Installed", tone: .success)
                } else {
                    Button {
                        SATHaptics.light()
                        onInstall(skill)
                    } label: {
                        Group {
                            if isInstalling {
                                ProgressView()
                            } else {
                                Text("Install")
                                    .font(.satCaption.weight(.bold))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(theme.palette.primary))
                    }
                    .buttonStyle(SATPressStyle())
                    .disabled(isInstalling || installingId != nil)
                }
            }
        }
    }

    private func repoDisplayName(_ url: String) -> String {
        url
            .replacingOccurrences(of: "https://github.com/", with: "")
            .replacingOccurrences(of: "http://github.com/", with: "")
    }
}

private struct SkillsWebCTA: View {
    @Environment(\.satTheme) private var theme
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.satSubheadline.weight(.semibold))
            Text(message).font(.satCaption).foregroundStyle(theme.palette.textMuted)
            SATButton(title: actionTitle, systemImage: "safari", kind: .secondary, action: action)
        }
        .padding(.top, 8)
    }
}
