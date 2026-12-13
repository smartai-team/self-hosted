import Foundation

/// Scope both view identity and cached rows to the signed-in account and tenant.
struct SATWorkspaceScope: Hashable {
    let workspaceID: String?
    let baseURL: URL?
    let account: String?
    let preview: Bool

    init(session: AppSession) {
        workspaceID = session.activeWorkspace?.id
        baseURL = session.tenantBaseURL
        account = session.cpUser?.email.lowercased()
        preview = session.usePreviewData
    }

    init(workspaceID: String?, baseURL: URL?, account: String?, preview: Bool = false) {
        self.workspaceID = workspaceID
        self.baseURL = baseURL
        self.account = account?.lowercased()
        self.preview = preview
    }
}
