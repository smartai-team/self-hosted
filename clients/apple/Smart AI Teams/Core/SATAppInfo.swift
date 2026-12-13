import Foundation

enum SATAppInfo {
    static let displayName: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "Smart AI Teams"
    }()

    static let version: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }()

    static let build: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }()

    static var versionBuildLine: String {
        "Version \(version) (\(build))"
    }

    static let supportEmail = "support@smartaiteams.com"
}
