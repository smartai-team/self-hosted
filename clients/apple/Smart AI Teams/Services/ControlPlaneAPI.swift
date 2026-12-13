import Foundation

struct ControlPlaneAPI {
    let client: APIClient

    init(token: String? = nil, urlSession: URLSession = SATURLSession.shared) {
        client = APIClient(
            baseURL: AppConfig.controlPlaneBaseURL,
            bearerToken: token,
            urlSession: urlSession,
            bodyEncoder: .camelCase
        )
    }

    func fetchUser() async throws -> SATUser {
        struct Resp: Decodable {
            let ok: Bool
            let user: SATUser
        }
        let resp: Resp = try await client.request("/auth/user")
        return resp.user
    }

    func fetchWorkspaces() async throws -> MobileWorkspacesResponse {
        // Listing authorized workspaces must not probe or wake every computer.
        struct Body: Encodable { let includeRuntimeHealth: Bool = false }
        return try await client.request("/api/platform/mobile/workspaces", method: "POST", body: Body())
    }

    func issueTenantLaunchToken(workspaceId: String, diagnosticID: String? = nil, timeout: TimeInterval = 15) async throws -> TenantLaunchTokenResponse {
        struct Body: Encodable { let workspaceId: String }
        return try await client.request("/api/platform/mobile/tenant-launch-token", method: "POST", body: Body(workspaceId: workspaceId), diagnosticID: diagnosticID, timeout: timeout)
    }

    func fetchMobileConfig() async throws -> MobileConfigResponse {
        try await client.request("/api/platform/mobile/config")
    }
}
