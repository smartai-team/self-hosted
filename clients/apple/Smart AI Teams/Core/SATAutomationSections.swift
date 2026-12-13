import Foundation

enum SATAutomationSection: String, Identifiable, CaseIterable {
    case pulses, scheduledJobs, workflows, factories
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pulses: "Pulses"
        case .scheduledJobs: "Scheduled Jobs"
        case .workflows: "Workflows"
        case .factories: "Factories"
        }
    }

    var createTitle: String {
        switch self {
        case .pulses: "Create pulse"
        case .scheduledJobs: "Create scheduled job"
        case .workflows: "Create workflow"
        case .factories: "New factory"
        }
    }

    static func available(workflowsEnabled: Bool?, factoriesEnabled: Bool = false) -> [Self] {
        var sections: [Self] = [.pulses, .scheduledJobs]
        if workflowsEnabled == true { sections.append(.workflows) }
        if factoriesEnabled { sections.append(.factories) }
        return sections
    }

    func canCreate(paidPlanAutomation: Bool?) -> Bool {
        self == .pulses || (self == .scheduledJobs && paidPlanAutomation == true)
    }

    func resolved(workflowsEnabled: Bool?, factoriesEnabled: Bool = false) -> Self {
        Self.available(workflowsEnabled: workflowsEnabled, factoriesEnabled: factoriesEnabled).contains(self) ? self : .pulses
    }

    func includes(_ job: CronJobItem) -> Bool {
        switch self {
        case .pulses: job.isPulse
        case .scheduledJobs: !job.isPulse
        case .workflows, .factories: false
        }
    }

    /// Scheduled-job status exposes its latest run, rather than a full pulse ledger.
    static func scheduledHistory(jobs: [CronJobItem], heartbeats: [String: AutomationHeartbeat], now: Date = Date()) -> [SATAutomationHistorySample] {
        jobs.filter { !$0.isPulse }.compactMap { job in
            guard let beat = heartbeats[job.jobId] else { return nil }
            if beat.running || beat.queued {
                return SATAutomationHistorySample(jobId: job.jobId, at: SATDateFormat.encodeISO(now), outcome: "running")
            }
            guard let at = beat.lastFinishedAt, let outcome = beat.lastOutcome else { return nil }
            return SATAutomationHistorySample(jobId: job.jobId, at: at, outcome: outcome)
        }
    }

    func runs(_ runs: [PulseRunRecord], jobs: [CronJobItem]) -> [PulseRunRecord] {
        let ids = Set(jobs.filter(includes).map(\.jobId))
        return runs.filter { $0.jobId.map(ids.contains) == true }
    }
}

typealias SATAutomationWorkspaceScope = SATWorkspaceScope

/// Observe each concurrent read's authorization failure as soon as it arrives.
@MainActor
enum SATWorkflowAccessRead {
    static func result<Value>(
        operation: @MainActor () async throws -> Value,
        onDenied: @MainActor () -> Void
    ) async -> Result<Value, Error> {
        do { return .success(try await operation()) }
        catch {
            if (error as? APIError)?.statusCode == 403 { onDenied() }
            return .failure(error)
        }
    }
}
