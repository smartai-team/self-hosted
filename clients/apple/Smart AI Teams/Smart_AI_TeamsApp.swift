//
//  Smart_AI_TeamsApp.swift
//  Smart AI Teams
//

import SwiftUI

@main
struct Smart_AI_TeamsApp: App {
    @UIApplicationDelegateAdaptor(SATAppDelegate.self) private var appDelegate
    @State private var theme = SATTheme()
    @State private var session = AppSession()

    var body: some Scene {
        WindowGroup {
            appContent
                .environment(session)
                .environment(\.satTheme, theme)
                .environment(session.subscriptionStore)
                .satThemePaletteSync()
                .satTypography()
                .onOpenURL { url in
                    if NativeAuthService.handleOpenURL(url) { return }
                    if url.isFileURL {
                        handleImportedSkillFile(url)
                        return
                    }
                    handleDeepLink(url)
                }
        }
    }

    @ViewBuilder private var appContent: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-chat-visuals") {
            SATChatVisualPreview()
        } else { RootView() }
        #else
        RootView()
        #endif
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == AppConfig.urlScheme else { return }
        if let outcome = SATConnectorOAuthService.parseDeepLink(url) {
            switch outcome {
            case .success(let connectorId, _):
                NotificationCenter.default.post(
                    name: .satConnectorOAuthFinished,
                    object: nil,
                    userInfo: ["connectorId": connectorId]
                )
            default:
                break
            }
            return
        }
        if SATAppNavigation.handleURL(url) {
            NotificationCenter.default.post(name: .satNavigationPending, object: nil)
            return
        }
        // Mac signs in through the native form or provider callback. A URL
        // opened by another Mac app must never replace the current account.
        #if !targetEnvironment(macCatalyst)
        guard url.host == "auth",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let token = components.queryItems?.first(where: { $0.name == "token" })?.value
        else { return }
        Task { @MainActor in
            do {
                try session.storeControlPlaneToken(token)
                let api = ControlPlaneAPI(token: token)
                session.cpUser = try await api.fetchUser()
                try await session.reloadWorkspaces()
                session.phase = .pickingWorkspace
                if session.workspaces.isEmpty {
                    session.lastError = "No workspaces on this account yet. Create one at app.smartaiteam.com."
                }
            } catch {
                session.lastError = UserFacingError.message(for: error)
            }
        }
        #endif
    }

    @MainActor
    private func handleImportedSkillFile(_ url: URL) {
        do {
            let draft = try SATSkillImport.loadFile(url: url)
            SATSkillImport.stage(content: draft.content, suggestedFilename: draft.suggestedFilename)
            UserDefaults.standard.set(true, forKey: "sat.settings.openSkills")
            NotificationCenter.default.post(name: .satOpenSettings, object: nil)
        } catch {
            session.lastError = UserFacingError.message(for: error)
        }
    }
}
