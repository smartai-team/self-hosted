import SwiftUI

struct ArtifactsListView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var artifacts: [ArtifactItem] = []
    @State private var loading = true
    @State private var error: String?
    #if targetEnvironment(macCatalyst)
    @Environment(MacWorkspaceHistory.self) private var history: MacWorkspaceHistory?
    #endif
    @State private var selectedArtifact: ArtifactItem?

    private var visible: [ArtifactItem] {
        artifacts.filter { !$0.isArchived }
    }

    var body: some View {
        VStack(spacing: 0) {
            SATTabScreenHeader(title: "Artifacts")

            Group {
                if loading {
                    SATShimmerStack(rows: 5).padding(.top, 4)
                } else if let error {
                    SATEmptyState(
                        icon: "square.stack.3d.up",
                        title: "Artifacts unavailable",
                        message: error,
                        actionTitle: "Retry",
                        action: { Task { await load() } }
                    )
                } else if visible.isEmpty {
                    SATEmptyState(
                        icon: "square.stack.3d.up",
                        title: "No artifacts yet",
                        message: "Agents publish sites, docs, and demos here when work is ready to share."
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, artifact in
                                Button {
                                    openArtifact(artifact)
                                } label: {
                                    artifactRow(artifact)
                                }
                                .buttonStyle(.plain)
                                .satStaggeredAppear(index: min(index, 8))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .satFloatingTabBarContentInset(extra: 12)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await load() }
        .task { await load() }
        .fullScreenCover(item: $selectedArtifact) { artifact in
            NavigationStack {
                ArtifactViewerView(artifact: artifact, onClose: { selectedArtifact = nil })
            }
        }
    }

    @ViewBuilder
    private func artifactRow(_ artifact: ArtifactItem) -> some View {
        let p = theme.palette
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(p.primarySoft.opacity(0.65))
                    .frame(width: 48, height: 48)
                Image(systemName: iconForKind(artifact.kind))
                    .font(.title3)
                    .foregroundStyle(p.primaryStrong)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(artifact.title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(artifact.kindLabel)
                        .font(.satCaption2.weight(.semibold))
                        .foregroundStyle(p.primaryStrong)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(p.primarySoft.opacity(0.5)))

                    if let agentId = artifact.agentId, !agentId.isEmpty {
                        Text("@\(agentId)")
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                    }

                    if artifact.isPublic {
                        Label("Public", systemImage: "globe")
                            .font(.satCaption2)
                            .foregroundStyle(p.success)
                    }
                }

                if let desc = artifact.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                    Text(desc)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if let relative = SATRelativeTime.string(fromISO: artifact.updatedAt) {
                    Text(relative)
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.textMuted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surface.opacity(0.92))
                .shadow(color: p.shadowSoft, radius: 8, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(p.border.opacity(0.35), lineWidth: 1)
        )
        .opacity(artifact.isArchived ? 0.72 : 1)
    }

    private func openArtifact(_ artifact: ArtifactItem) {
        SATHaptics.light()
        #if targetEnvironment(macCatalyst)
        if let history { history.open(.artifact(artifact)); return }
        #endif
        selectedArtifact = artifact
    }

    private func iconForKind(_ kind: String?) -> String {
        switch (kind ?? "").lowercased() {
        case "site", "html": "globe"
        case "doc", "document": "doc.text"
        case "image": "photo"
        default: "doc.richtext"
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }

        if session.usePreviewData {
            artifacts = PreviewData.artifacts
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            artifacts = try await api.fetchArtifacts(includeArchived: true)
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

enum ArtifactURLBuilder {
    static func viewerURL(for artifact: ArtifactItem, tenantBaseURL: URL?) -> URL? {
        if let publicUrl = artifact.publicUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: publicUrl), url.scheme != nil {
            return url
        }
        if let direct = artifact.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: direct), url.scheme != nil {
            return url
        }
        guard let base = tenantBaseURL else { return nil }
        let agentId = (artifact.agentId ?? "main").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "main"
        let path = (artifact.path ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if path.isEmpty { return nil }

        if path.lowercased().hasSuffix(".html") || path.lowercased().hasSuffix(".htm") {
            let folder = (path as NSString).deletingLastPathComponent
            let encoded = folder.split(separator: "/").map { segment in
                String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
            }.joined(separator: "/")
            return URL(string: "/api/fs/\(agentId)/preview/\(encoded)/", relativeTo: base)
        }

        if !path.contains(".") || path.hasSuffix("/") {
            let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let encoded = trimmed.split(separator: "/").map { segment in
                String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
            }.joined(separator: "/")
            return URL(string: "/api/fs/\(agentId)/preview/\(encoded)/", relativeTo: base)
        }

        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        return URL(string: "/api/fs/\(agentId)?op=raw&p=\(encodedPath)", relativeTo: base)
    }
}

enum SATRelativeTime {
    static func string(fromISO iso: String?) -> String? {
        guard let iso, let date = SATDateFormat.parseISO(iso) else { return nil }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86_400 { return "\(seconds / 3600)h ago" }
        if seconds < 2_592_000 { return "\(seconds / 86_400)d ago" }
        return SATDateFormat.mediumDate(date)
    }
}
