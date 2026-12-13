import SwiftUI

struct ArtifactViewerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.openURL) private var openURL
    let artifact: ArtifactItem
    var onClose: () -> Void = {}

    @State private var loading = true
    @State private var loadError: String?
    @State private var webReloadToken = UUID()

    private var viewerURL: URL? {
        ArtifactURLBuilder.viewerURL(for: artifact, tenantBaseURL: session.tenantBaseURL)
    }

    var body: some View {
        let p = theme.palette
        ZStack {
            SATBackground()
            if session.usePreviewData {
                previewPlaceholder(palette: p)
            } else if let loadError {
                SATEmptyState(
                    icon: "exclamationmark.triangle",
                    title: "Could not open artifact",
                    message: loadError,
                    actionTitle: "Retry",
                    action: { retryLoad() }
                )
            } else if let url = viewerURL, !session.isShowingCachedWorkspace {
                SATAuthenticatedWebView(
                    url: url,
                    accessToken: session.tenantToken,
                    credentialOrigin: session.tenantBaseURL,
                    onLoadFinished: {
                        loading = false
                        loadError = nil
                    },
                    onLoadFailed: { message in
                        loading = false
                        loadError = message
                    }
                )
                .id(webReloadToken)
            } else {
                SATEmptyState(
                    icon: "link.badge.plus",
                    title: "No preview URL",
                    message: "This artifact does not have a path or public link yet."
                )
            }

            if loading, viewerURL != nil, loadError == nil, !session.usePreviewData {
                ProgressView()
                    .tint(p.primary)
                    .scaleEffect(1.1)
            }
        }
        .navigationBarBackButtonHidden(true)
        .navigationTitle(artifact.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    SATHaptics.light()
                    onClose()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                        Text("Artifacts")
                            .font(.satSubheadline.weight(.semibold))
                    }
                }
                .accessibilityLabel("Back to artifacts")
            }
            if let url = viewerURL {
                ToolbarItem(placement: .topBarTrailing) {
                    SATPopupIconMenu(accessibilityLabel: "Artifact actions", items: [
                        SATPopupActionItem(id: "copy", title: "Copy link", systemImage: "link") {
                            UIPasteboard.general.url = url
                            SATHaptics.success()
                        },
                        SATPopupActionItem(id: "safari", title: "Open in Safari", systemImage: "safari") {
                            openURL(url)
                        },
                    ]) {
                        Image(systemName: "ellipsis.circle")
                            .font(.body.weight(.semibold))
                    }
                }
            }
        }
        .toolbar(.visible, for: .navigationBar)
    }

    @ViewBuilder
    private func previewPlaceholder(palette p: SATThemePalette) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "globe")
                .font(.system(size: 48))
                .foregroundStyle(p.primaryStrong)
            Text("Artifact preview")
                .font(.satTitle3)
                .foregroundStyle(p.text)
            Text("Connect a workspace to open live artifact previews in the app.")
                .font(.satBody)
                .foregroundStyle(p.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func retryLoad() {
        loading = true
        loadError = nil
        webReloadToken = UUID()
    }
}
