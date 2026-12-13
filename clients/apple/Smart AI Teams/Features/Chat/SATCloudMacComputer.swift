#if targetEnvironment(macCatalyst)
import Foundation

@MainActor
struct SATCloudMacComputer: Identifiable {
    let id = UUID()
    let app: AppSession
    let chat: ChatSession
    let identity: UUID

    var isCurrent: Bool {
        app.tenantSessionIdentity == identity && !app.isBiometricLocked && !app.isShowingCachedWorkspace
            && !app.usePreviewData && app.tenantToken != nil
    }

    func taskProposal(task: String, target: String, elements: [MacTaskElement], completed: [String]) async throws -> MacComputerPlan {
        do { return try await plan(task: task, target: target, elements: elements, completed: completed) }
        catch let error as APIError where error.statusCode == 404 {
            guard isCurrent, let api = app.makeTenantAPI(), !(try await api.archivedStatus(of: chat)), isCurrent else {
                throw CancellationError()
            }
            let local = try await MacTaskPlanning.local(task: task, app: target, elements: elements, completed: completed)
            return MacComputerPlan(action: local.action) {
                guard isCurrent, !(try await api.archivedStatus(of: chat)), isCurrent else { throw CancellationError() }
            }
        }
    }

    func proposal(image: Data, task: String, target: String) async throws -> MacComputerPlan {
        try await plan(task: task, target: target, elements: [], completed: [], image: image)
    }

    private func plan(task: String, target: String, elements: [MacTaskElement], completed: [String],
                      image: Data? = nil) async throws -> MacComputerPlan {
        guard isCurrent, let api = app.makeTenantAPI() else { throw MacComputerError("Reconnect to this workspace.") }
        guard !(try await api.archivedStatus(of: chat)), isCurrent else { throw MacComputerError("This chat changed. Reopen it.") }
        let action = try await api.macTaskStep(session: chat.id, task: task, app: target, elements: elements, completed: completed, image: image)
        guard isCurrent else { throw CancellationError() }
        return MacComputerPlan(action: action) {
            guard isCurrent, !(try await api.archivedStatus(of: chat)), isCurrent else { throw CancellationError() }
        }
    }
}
#endif
