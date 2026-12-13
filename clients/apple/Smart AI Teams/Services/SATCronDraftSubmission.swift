import Foundation
import Observation

/// Retain confirmed writes across an explicit retry; never overwrite an existing job.
@MainActor @Observable
final class SATCronDraftSubmission {
    private(set) var drafts: [SATCronCreationDraft]?
    private(set) var confirmedJobs: [String: CronJobItem] = [:]
    private(set) var needsReconciliation = false
    var hasStarted: Bool { drafts != nil }
    deinit {}

    func submit(_ proposed: [SATCronCreationDraft], api: TenantAPI, current: @MainActor () -> Bool) async throws -> CronJobItem {
        guard current(), let primary = (drafts ?? proposed).first else { throw CancellationError() }
        var work = drafts ?? proposed
        if work.contains(where: { $0.schedule.kind == "cron" && $0.schedule.tz?.isEmpty != false }) {
            let setting = try await api.fetchSettingsTimezone()
            guard setting.ok == true, let timezone = setting.timezone, !timezone.isEmpty else { throw APIError.decode }
            guard current(), !Task.isCancelled else { throw CancellationError() }
            work = work.map { $0.withTimezone(timezone) }
        }
        drafts = work
        let wasReconciling = needsReconciliation
        var attemptedCreate = false
        do {
            for draft in work {
                guard current(), !Task.isCancelled else { throw CancellationError() }
                if confirmedJobs[draft.jobId] != nil { continue }
                if needsReconciliation {
                    let response = try await api.fetchCronJobs()
                    guard response.ok else { throw APIError.decode }
                    guard current(), !Task.isCancelled else { throw CancellationError() }
                    if let existing = response.jobs.first(where: { $0.jobId == draft.jobId }) {
                        guard draft.matches(existing) else {
                            throw APIError.http(status: 409, message: "An automation with this ID already exists. Close and review it before creating another.", code: nil)
                        }
                        confirmedJobs[draft.jobId] = existing
                        continue
                    }
                }
                attemptedCreate = true
                let job = try await api.createCronJob(jobId: draft.jobId, name: draft.name, schedule: draft.schedule,
                    message: draft.message, agentId: draft.agentId, enabled: draft.enabled, deliver: draft.deliver, timeoutSeconds: draft.timeoutSeconds, model: draft.model)
                guard current(), !Task.isCancelled else { throw CancellationError() }
                confirmedJobs[draft.jobId] = job
            }
            guard current(), let job = confirmedJobs[primary.jobId] else { throw CancellationError() }
            return job
        } catch {
            let status = (error as? APIError)?.statusCode
            if !wasReconciling, attemptedCreate, confirmedJobs.isEmpty, let status, (400..<500).contains(status), status != 408 {
                // Only a fresh POST rejection proves no write. Failed reconciliation
                // must retain the earlier unknown outcome and original IDs.
                drafts = nil
                needsReconciliation = false
            } else { needsReconciliation = true }
            throw error
        }
    }
}
