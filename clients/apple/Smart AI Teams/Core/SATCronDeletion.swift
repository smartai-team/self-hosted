import Foundation
import Observation

enum SATCronDeletionError: LocalizedError {
    case disableUnconfirmed, deleteUnconfirmed
    var errorDescription: String? {
        switch self {
        case .disableUnconfirmed: "Couldn’t confirm this job was disabled. Deletion was not attempted. Refresh before trying again."
        case .deleteUnconfirmed: "The job was disabled, but deletion could not be confirmed. Refresh before trying again."
        }
    }
}

@MainActor @Observable
final class SATCronDeletion {
    private(set) var isWorking = false
    private(set) var requiresRefresh = false
    private var epoch = UUID()
    struct RefreshToken {
        fileprivate let epoch: UUID
        fileprivate let settled: Bool
    }
    deinit {}
    func beginRefresh() -> RefreshToken { .init(epoch: epoch, settled: !isWorking) }
    @discardableResult func didRefresh(_ token: RefreshToken) -> Bool {
        guard token.epoch == epoch, token.settled, !isWorking else { return false }
        requiresRefresh = false
        return true
    }
    func delete(jobID: String, api: TenantAPI, current: @MainActor () -> Bool) async throws -> Bool {
        guard !isWorking, !requiresRefresh, current(), !Task.isCancelled else { return false }
        epoch = UUID(); isWorking = true; requiresRefresh = true
        defer { isWorking = false }
        try await api.disableAndDeleteCronJob(jobId: jobID, current: current)
        return true
    }
}
