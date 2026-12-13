import Foundation

enum AppConfig {
    /// Control plane base URL. Scheme env: `SAT_CONTROL_PLANE_URL`
    static var controlPlaneBaseURL: URL {
        if let raw = ProcessInfo.processInfo.environment["SAT_CONTROL_PLANE_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: raw) {
            return url
        }
        #if DEBUG
        if let local = UserDefaults.standard.string(forKey: Keys.debugControlPlaneURL),
           let url = URL(string: local) {
            return url
        }
        #endif
        return URL(string: "https://app.smartaiteam.com")!
    }

    static var clientVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    static var clientBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var clientHeader: String {
        "ios/\(clientVersion) (\(clientBuild))"
    }

    static let urlScheme = "smartaiteam"
    static let biometricLockDefaultsKey = "sat.biometricLockEnabled"
    static let biometricLockTimeoutDefaultsKey = "sat.biometricLockTimeoutSeconds"
    static let colorPresetStorageKey = "mc.design.colorPreset.v1"
    static let colorSchemeStorageKey = "sat.design.colorScheme.v1"
    static let requestTimeoutSeconds: TimeInterval = 60
    static let resourceTimeoutSeconds: TimeInterval = 120

    enum Keys {
        static let selectedWorkspaceId = "sat.selectedWorkspaceId"
        static let tenantBaseURL = "sat.tenantBaseURL"
        static let debugControlPlaneURL = "sat.debug.controlPlaneURL"
    }

    #if DEBUG
    static let isProductionBuild = false
    #else
    static let isProductionBuild = true
    #endif
}