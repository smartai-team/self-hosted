import SwiftUI

struct RootView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(SATSubscriptionStore.self) private var subscriptionStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppConfig.biometricLockDefaultsKey) private var appLockEnabled = SATBiometricLock.defaultEnabled
    @State private var foregroundPush: SATInAppPushNotification?
    @State private var foregroundPushDismissTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .top) {
            SATBackground()
            Group {
                switch session.phase {
                case .loading:
                    LoadingGateView()
                case .signedOut:
                    SignInView()
                case .pickingWorkspace:
                    WorkspacePickerView()
                case .active:
                    MainTabView()
                        .id("\(session.activeWorkspace?.id ?? "")-\(session.cpUser?.email ?? "")")
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.98)), removal: .opacity))
                }
            }


            VStack(spacing: 8) {
                if let foregroundPush {
                    SATInAppPushBanner(notification: foregroundPush) {
                        SATPushNotifications.routeFromPushPayload(foregroundPush.userInfo)
                        dismissForegroundPush()
                    } onDismiss: {
                        dismissForegroundPush()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if SATNetworkMonitor.shared.isOffline {
                    SATBanner(
                        message: "You're offline. Some actions will resume when connectivity returns.",
                        isError: false,
                        onDismiss: {}
                    )
                    .allowsHitTesting(false)
                } else if let banner = session.bannerMessage {
                    SATBanner(
                        message: banner,
                        isError: session.bannerIsError,
                        onDismiss: { session.clearBanner() }
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.top, 8)
            .zIndex(30)
        }
        .background {
            SATAppLockGate(
                locked: session.isBiometricLocked,
                concealed: scenePhase != .active && appLockEnabled && session.cpToken != nil && !session.usePreviewData,
                session: session, theme: theme
            ).allowsHitTesting(false)
        }
        .preferredColorScheme(theme.colorScheme)
        .animation(SATMotion.spring, value: session.phase)
        .animation(SATMotion.spring, value: session.bannerMessage)
        .animation(SATMotion.spring, value: session.isBiometricLocked)
        .animation(SATMotion.spring, value: foregroundPush?.id)
        .satSubscriptionPaywall(store: subscriptionStore)
        .onReceive(NotificationCenter.default.publisher(for: .satPresentSubscription)) { note in
            guard let raw = note.userInfo?["variant"] as? String,
                  let variant = SATSubscriptionVariant(rawValue: raw)
            else { return }
            let plan = (note.userInfo?["plan"] as? String).flatMap(SATPaidPlanId.init(rawValue:))
            subscriptionStore.present(variant, preferredPlan: plan)
        }
        .onReceive(NotificationCenter.default.publisher(for: .satForegroundPushReceived)) { note in
            presentForegroundPush(from: note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willEnterForegroundNotification)) { _ in
            // Enforce the deadline while the privacy cover is still present.
            session.checkAppLockOnForeground()
        }
        .task {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--sat-test-demo-workspace") {
                session.enterPreviewMode()
                return
            }
            #endif
            await session.bootstrap()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                session.lockForBackgroundIfNeeded()
            case .inactive:
                #if targetEnvironment(macCatalyst)
                session.lockOnMacDeactivation()
                #else
                break
                #endif
            case .active:
                // Evaluate synchronously before resumed content or asynchronous refresh work.
                session.checkAppLockOnForeground()
                Task {
                    await session.refreshActiveSessionIfNeeded()
                    await SATPushNotifications.syncRegisteredDevice(with: session)
                    NotificationCenter.default.post(name: .satDashboardSilentRefresh, object: nil)
                }
            @unknown default:
                break
            }
        }
    }

    private func presentForegroundPush(from note: Notification) {
        let title = cleanPushText(note.userInfo?["title"] as? String)
        let subtitle = cleanPushText(note.userInfo?["subtitle"] as? String)
        let body = cleanPushText(note.userInfo?["body"] as? String)
        let payload = note.userInfo?["payload"] as? [AnyHashable: Any] ?? [:]
        let displayTitle = title ?? subtitle ?? "Smart AI Team"
        let displayBody = body ?? (title == nil ? nil : subtitle)

        foregroundPushDismissTask?.cancel()
        foregroundPush = SATInAppPushNotification(
            title: displayTitle,
            body: displayBody,
            userInfo: payload
        )
        foregroundPushDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            dismissForegroundPush()
        }
    }

    private func dismissForegroundPush() {
        foregroundPushDismissTask?.cancel()
        foregroundPushDismissTask = nil
        foregroundPush = nil
    }

    private func cleanPushText(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct SATInAppPushNotification: Identifiable {
    let id = UUID()
    let title: String
    let body: String?
    let userInfo: [AnyHashable: Any]
}

private struct SATInAppPushBanner: View {
    @Environment(\.satTheme) private var theme
    let notification: SATInAppPushNotification
    let onTap: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let p = theme.palette
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bell.badge.fill")
                .font(.headline)
                .foregroundStyle(p.primaryStrong)
                .frame(width: 26, height: 26)
                .background(Circle().fill(p.primarySoft.opacity(0.65)))

            VStack(alignment: .leading, spacing: 3) {
                Text(notification.title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                if let body = notification.body, !body.isEmpty {
                    Text(body)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.textMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notification")
        }
        .padding(14)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(p.surface.opacity(0.97))
                .shadow(color: p.shadowSoft, radius: 14, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(p.primary.opacity(0.3), lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(notification.body.map { "Notification, \(notification.title), \($0)" } ?? "Notification, \(notification.title)")
    }
}

private struct LoadingGateView: View {
    @Environment(\.satTheme) private var theme
    @State private var appeared = false

    var body: some View {
        let p = theme.palette
        VStack(spacing: 24) {
            SATBrandMark(size: 88)
                .scaleEffect(appeared ? 1 : 0.88)
                .opacity(appeared ? 1 : 0)
            VStack(spacing: 8) {
                Text("Smart AI Teams")
                    .font(.satTitle2)
                    .foregroundStyle(p.text)
                Text("Waking Mission Control…")
                    .font(.satSubheadline)
                    .foregroundStyle(p.textMuted)
            }
            .opacity(appeared ? 1 : 0)
            ProgressView()
                .tint(p.primary)
                .scaleEffect(1.1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading Smart AI Teams")
        .onAppear {
            withAnimation(SATMotion.spring) { appeared = true }
        }
    }
}
