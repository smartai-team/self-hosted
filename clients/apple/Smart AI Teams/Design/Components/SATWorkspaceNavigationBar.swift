import SwiftUI

/// Apply to a NavigationStack's root content so its bar travels with that page.
private struct SATWorkspaceNavigationBar: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var showSettings = false
    @State private var showSearch = false

    private var actionTint: Color {
        theme.colorScheme == .dark ? theme.palette.text : theme.palette.primaryStrong
    }

    func body(content: Content) -> some View {
        content
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    workspaceButton
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .tint(actionTint)
                    .accessibilityLabel("Search workspace")

                    Button {
                        NotificationCenter.default.post(name: .satOpenAlerts, object: nil)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "bell.fill")
                            if session.unreadNotificationCount > 0 {
                                Text(session.unreadNotificationCount > 99 ? "99+" : "\(session.unreadNotificationCount)")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .frame(minWidth: 16, minHeight: 16)
                                    .background(Color.red, in: Capsule())
                                    .offset(x: 8, y: -8)
                            }
                        }
                    }
                    .tint(actionTint)
                    .accessibilityLabel("Alerts")

                    Button {
                        NotificationCenter.default.post(name: .satOpenArtifactsSheet, object: nil)
                    } label: {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                    }
                    .tint(actionTint)
                    .accessibilityLabel("Open artifacts")
                }
            }
            .tint(theme.palette.primaryStrong)
            .toolbarBackground(theme.palette.surface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .satModalEnvironments(session: session, theme: theme)
            }
            .sheet(isPresented: $showSearch) {
                SATWorkspaceSearchSheet()
                    .satModalEnvironments(session: session, theme: theme)
            }
            .onReceive(NotificationCenter.default.publisher(for: .satOpenSettings)) { _ in
                showSettings = true
            }
    }

    private var workspaceButton: some View {
        Button {
            SATHaptics.light()
            showSettings = true
        } label: {
            HStack(spacing: 8) {
                Image("SATLogo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.activeWorkspace?.displayName ?? "Workspace")
                        .font(.satSubheadline)
                        .foregroundStyle(theme.palette.text)
                        .lineLimit(1)
                    if session.usePreviewData {
                        Text("Demo")
                            .font(.satCaption2)
                            .foregroundStyle(theme.palette.textMuted)
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(theme.palette.textMuted)
            }
            .frame(maxWidth: 160, alignment: .leading)
        }
        .accessibilityLabel("Open settings")
        .accessibilityValue(session.activeWorkspace?.displayName ?? "Workspace")
    }
}

extension View {
    func satWorkspaceNavigationBar() -> some View {
        modifier(SATWorkspaceNavigationBar())
    }
}
