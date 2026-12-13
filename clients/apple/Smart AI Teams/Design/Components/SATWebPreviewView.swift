import SwiftUI

/// Authenticated in-app web preview (landing pages, artifact URLs).
struct SATWebPreviewView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.openURL) private var openURL

    let title: String
    let url: URL
    var onClose: () -> Void = {}

    @State private var loading = true
    @State private var loadError: String?
    @State private var webReloadToken = UUID()

    var body: some View {
        let p = theme.palette
        ZStack {
            SATBackground()
            if session.usePreviewData {
                previewPlaceholder(palette: p)
            } else if let loadError {
                SATEmptyState(
                    icon: "exclamationmark.triangle",
                    title: "Could not open preview",
                    message: loadError,
                    actionTitle: "Retry",
                    action: { retryLoad() }
                )
            } else {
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
            }

            if loading, loadError == nil, !session.usePreviewData {
                ProgressView()
                    .tint(p.primary)
                    .scaleEffect(1.1)
            }
        }
        .navigationBarBackButtonHidden(true)
        .navigationTitle(title)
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
                        Text("Back")
                            .font(.satSubheadline.weight(.semibold))
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                SATPopupIconMenu(accessibilityLabel: "Preview actions", items: [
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
        .toolbar(.visible, for: .navigationBar)
    }

    @ViewBuilder
    private func previewPlaceholder(palette p: SATThemePalette) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "globe")
                .font(.system(size: 48))
                .foregroundStyle(p.primaryStrong)
            Text(title)
                .font(.satTitle3)
                .foregroundStyle(p.text)
            Text("Connect a workspace to open live previews in the app.")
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
