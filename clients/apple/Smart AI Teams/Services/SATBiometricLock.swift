import Foundation
import LocalAuthentication

enum SATAppLockTimeout: Int, CaseIterable, Identifiable {
    case always = 0
    case after15Minutes = 900
    case after30Minutes = 1800
    case after1Hour = 3600
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .always: return "Always"
        case .after15Minutes: return "After 15 minutes"
        case .after30Minutes: return "After 30 minutes"
        case .after1Hour: return "After 1 hour"
        }
    }
    static func stored(in defaults: UserDefaults = .standard) -> Self {
        guard defaults.object(forKey: AppConfig.biometricLockTimeoutDefaultsKey) != nil else { return .after30Minutes }
        // A malformed stored value must not silently weaken a chosen policy.
        return Self(rawValue: defaults.integer(forKey: AppConfig.biometricLockTimeoutDefaultsKey)) ?? .always
    }
    func hasExpired(since start: ContinuousClock.Instant, at now: ContinuousClock.Instant) -> Bool {
        now < start || start.duration(to: now) >= .seconds(rawValue)
    }
}

enum SATBiometricLock {
    static let defaultEnabled = false

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: AppConfig.biometricLockDefaultsKey) as? Bool) ?? defaultEnabled
    }

    static var isEnabled: Bool {
        get {
            isEnabled(in: .standard)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: AppConfig.biometricLockDefaultsKey)
        }
    }

    /// True when the device can prompt for passcode and/or biometrics.
    static var canUseDeviceAuthentication: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    static var canEvaluate: Bool {
        canUseDeviceAuthentication
    }

    @MainActor
    static func unlock(reason: String? = nil) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var authError: NSError?
        let policy: LAPolicy = .deviceOwnerAuthentication
        guard context.canEvaluatePolicy(policy, error: &authError) else {
            throw authError ?? NSError(domain: "SATBiometricLock", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Unlock is not available on this device.",
            ])
        }
        let prompt = reason ?? "Unlock your workspace"
        let success = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let success = try await context.evaluatePolicy(policy, localizedReason: prompt)
            try Task.checkCancellation()
            return success
        } onCancel: {
            context.invalidate()
        }
        guard success else {
            throw NSError(domain: "SATBiometricLock", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Unlock was cancelled.",
            ])
        }
    }
}
