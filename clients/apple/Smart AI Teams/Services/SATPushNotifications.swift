import Foundation
import UIKit
import UserNotifications

/// APNs registration + tenant device sync for mobile push alerts.
enum SATPushNotifications {
    private static let deviceTokenDefaultsKey = "sat.apns.deviceTokenHex"
    private static let registeredDeviceIdKey = "sat.apns.registeredDeviceId"
    private static let backendAvailableKey = "sat.apns.backendAvailable"

    static var isPushBackendAvailable: Bool {
        UserDefaults.standard.bool(forKey: backendAvailableKey)
    }

    static var deviceTokenHex: String? {
        UserDefaults.standard.string(forKey: deviceTokenDefaultsKey)
    }

    private static var registeredDeviceId: String? {
        get { UserDefaults.standard.string(forKey: registeredDeviceIdKey) }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: registeredDeviceIdKey)
            } else {
                UserDefaults.standard.removeObject(forKey: registeredDeviceIdKey)
            }
        }
    }

    private static var apnsEnvironment: String {
        #if DEBUG
        return AppConfig.isProductionBuild ? "production" : "sandbox"
        #else
        return "production"
        #endif
    }

    @MainActor
    static func configure() {
        UNUserNotificationCenter.current().delegate = PushNotificationDelegate.shared
    }

    @MainActor
    static func requestAuthorizationIfNeeded() async {
        #if !(targetEnvironment(macCatalyst) && SAT_LOCAL_MAC)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
        default:
            break
        }
        await MainActor.run {
            UIApplication.shared.registerForRemoteNotifications()
        }
        #endif
    }

    static func storeDeviceToken(_ tokenData: Data) {
        let hex = tokenData.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: deviceTokenDefaultsKey)
        SATLog.debug("APNs device token captured (\(hex.prefix(12))…)")
    }

    /// Sync token with the active tenant after sign-in / workspace connect / foreground refresh.
    @MainActor
    static func syncRegisteredDevice(with session: AppSession) async {
        guard !session.usePreviewData,
              let api = session.makeTenantAPI(),
              let token = deviceTokenHex,
              !token.isEmpty
        else { return }

        do {
            let status = try await api.fetchPushStatus()
            let available = status.registrationAvailable == true || status.enabled == true
            UserDefaults.standard.set(available, forKey: backendAvailableKey)
            guard available else { return }

            let bundleId = Bundle.main.bundleIdentifier ?? "app.smartaiteam.com.Smart-AI-Teams"
            let deviceName = UIDevice.current.name
            let deviceId = try await api.registerPushDevice(
                apnsToken: token,
                bundleId: bundleId,
                environment: apnsEnvironment,
                deviceName: deviceName
            )
            registeredDeviceId = deviceId
            SATLog.debug("APNs device registered with tenant (\(deviceId.prefix(12))…)")
        } catch let err as APIError {
            if case .http(let status, _, let code) = err, status == 503 || code == "PUSH_NOT_CONFIGURED" {
                UserDefaults.standard.set(false, forKey: backendAvailableKey)
                return
            }
            SATLog.debug("APNs tenant registration failed: \(UserFacingError.message(for: err))")
        } catch {
            SATLog.debug("APNs tenant registration failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    static func revokeRegisteredDevice(using session: AppSession) async {
        guard let api = session.makeTenantAPI(),
              let deviceId = registeredDeviceId,
              !deviceId.isEmpty
        else {
            registeredDeviceId = nil
            return
        }
        do {
            try await api.revokePushDevice(deviceId: deviceId)
        } catch {
            SATLog.debug("APNs device revoke failed: \(error.localizedDescription)")
        }
        registeredDeviceId = nil
    }

    static func handleNotificationResponse(_ response: UNNotificationResponse) {
        let userInfo = response.notification.request.content.userInfo
        routeFromPushPayload(userInfo)
    }

    static func routeFromPushPayload(_ userInfo: [AnyHashable: Any]) {
        func string(_ key: String) -> String? {
            if let raw = userInfo[key] as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if let sat = userInfo["sat"] as? [AnyHashable: Any], let raw = sat[key] as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            return nil
        }

        let agentId = string("agentId") ?? string("agent_id")
        let sessionId = string("sessionId") ?? string("chatSessionId") ?? string("session_id") ?? string("chat_session_id")

        if let routeRaw = string("route"), let route = SATAppRoute(rawValue: routeRaw) {
            SATAppNavigation.setPending(route: route, agentId: agentId)
        } else if string("taskId") != nil {
            SATAppNavigation.setPending(route: .tasks)
        } else if agentId != nil || sessionId != nil {
            SATAppNavigation.setPending(route: .chat, agentId: agentId)
        } else {
            SATAppNavigation.setPending(route: .alerts)
        }

        if let taskId = string("taskId") {
            SATAppNavigation.setPendingTaskOpen(taskId: taskId)
        }
        if let sessionId {
            SATAppNavigation.setPendingChatSession(sessionId: sessionId)
        }
        NotificationCenter.default.post(name: .satNavigationPending, object: nil)
    }
}

@MainActor
final class PushNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        NotificationCenter.default.post(
            name: .satForegroundPushReceived,
            object: nil,
            userInfo: [
                "title": content.title,
                "subtitle": content.subtitle,
                "body": content.body,
                "payload": content.userInfo,
            ]
        )
        return []
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        SATPushNotifications.handleNotificationResponse(response)
    }
}

/// Bridges UIKit push callbacks into SwiftUI app lifecycle.
final class SATAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Task { @MainActor in
            SATPushNotifications.configure()
            await NativeAuthService.prefetchConfig()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        SATPushNotifications.storeDeviceToken(deviceToken)
        NotificationCenter.default.post(name: .satApnsTokenUpdated, object: nil)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        SATLog.debug("APNs registration failed: \(error.localizedDescription)")
    }
}

extension Notification.Name {
    static let satApnsTokenUpdated = Notification.Name("sat.apnsTokenUpdated")
    static let satOpenChatSession = Notification.Name("sat.openChatSession")
    static let satForegroundPushReceived = Notification.Name("sat.foregroundPushReceived")
}
