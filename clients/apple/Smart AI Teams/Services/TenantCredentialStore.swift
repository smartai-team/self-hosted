import Foundation

struct TenantCredentials: Codable, Equatable {
    let workspaceId: String
    let tenantBaseURL: String
    let accessToken: String
    let refreshToken: String
    let ownerEmail: String?

    init(workspaceId: String, tenantBaseURL: String, accessToken: String, refreshToken: String, ownerEmail: String? = nil) {
        self.workspaceId = workspaceId; self.tenantBaseURL = tenantBaseURL
        self.accessToken = accessToken; self.refreshToken = refreshToken
        self.ownerEmail = ownerEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

enum TenantCredentialStore {
    private static let servicePrefix = "com.smartaiteam.tenant"

    private static func service(for workspaceId: String) -> String {
        "\(servicePrefix).\(workspaceId)"
    }

    static func save(_ creds: TenantCredentials) throws {
        // One Keychain update binds the principal, origin and both tokens. A
        // partial save cannot combine one person's access token with another's.
        let record = try JSONEncoder().encode(creds).base64EncodedString()
        try SessionCredentialStore.save(key: "credentials-v2", value: record, service: service(for: creds.workspaceId))
        UserDefaults.standard.set(creds.tenantBaseURL, forKey: AppConfig.Keys.tenantBaseURL)
        UserDefaults.standard.set(creds.workspaceId, forKey: AppConfig.Keys.selectedWorkspaceId)
    }

    static func load(workspaceId: String) -> TenantCredentials? {
        let svc = service(for: workspaceId)
        if let record = SessionCredentialStore.load(key: "credentials-v2", service: svc) {
            guard let data = Data(base64Encoded: record), let credentials = try? JSONDecoder().decode(TenantCredentials.self, from: data),
                  credentials.workspaceId == workspaceId else { return nil }
            return credentials
        }
        guard let access = SessionCredentialStore.load(key: "access", service: svc),
              let refresh = SessionCredentialStore.load(key: "refresh", service: svc),
              let base = SessionCredentialStore.load(key: "origin", service: svc) ?? legacySelectedOrigin(workspaceId: workspaceId),
              !access.isEmpty, !refresh.isEmpty
        else { return nil }
        return TenantCredentials(
            workspaceId: workspaceId,
            tenantBaseURL: base,
            accessToken: access,
            refreshToken: refresh,
            ownerEmail: SessionCredentialStore.load(key: "owner", service: svc)
        )
    }

    private static func legacySelectedOrigin(workspaceId: String) -> String? {
        // The old global origin belongs only to the selected workspace. Never
        // combine a different workspace's credentials with that host.
        guard UserDefaults.standard.string(forKey: AppConfig.Keys.selectedWorkspaceId) == workspaceId else { return nil }
        return UserDefaults.standard.string(forKey: AppConfig.Keys.tenantBaseURL)
    }

    static func clear(workspaceId: String) {
        let svc = service(for: workspaceId)
        SessionCredentialStore.delete(key: "access", service: svc)
        SessionCredentialStore.delete(key: "refresh", service: svc)
        SessionCredentialStore.delete(key: "origin", service: svc)
        SessionCredentialStore.delete(key: "owner", service: svc)
        SessionCredentialStore.delete(key: "credentials-v2", service: svc)
    }

    static func clearAll() {
        if let wsId = UserDefaults.standard.string(forKey: AppConfig.Keys.selectedWorkspaceId) {
            clear(workspaceId: wsId)
        }
        UserDefaults.standard.removeObject(forKey: AppConfig.Keys.tenantBaseURL)
    }
}
