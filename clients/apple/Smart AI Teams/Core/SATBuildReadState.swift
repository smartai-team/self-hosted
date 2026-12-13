import SwiftUI

@MainActor
struct SATBuildReadContext {
    let scope: SATWorkspaceScope
    let api: () -> SATStudioAPI?
    let allowed: () -> Bool
    let denied: () -> Void
    var current: Bool { !Task.isCancelled && allowed() }
    /// Captured sheet contexts retain this live status check through dismissal/revalidation.
    func requiringStatus(_ status: SATBuildReadState<SATBuildSQLStatus>) -> Self {
        Self(scope: scope, api: api, allowed: {
            allowed() && !status.loading && status.error == nil && !status.planRequired && status.value?.entitled == true
        }, denied: denied)
    }
    func read<Value>(preview: @autoclosure () -> Value, operation: (SATStudioAPI) async throws -> Value) async throws -> Value {
        guard current else { throw CancellationError() }
        if scope.preview { return preview() }
        guard let api = api() else { throw APIError.http(status: 409, message: "Workspace not connected.", code: nil) }
        return try await operation(api)
    }
}

/// Each panel owns a bounded result; stale, cancelled or denied reads cannot populate it.
@MainActor @Observable
final class SATBuildReadState<Value> {
    var value: Value?
    var loading = true
    var error: String?
    var planRequired = false
    private var request = UUID()
    deinit {}
    func load(_ context: SATBuildReadContext, stage: String, preserveValue: Bool = false, operation: () async throws -> Value) async {
        guard context.current else { return }
        let id = UUID(); request = id
        let began = ContinuousClock.now
        if !preserveValue { value = nil }
        error = nil; planRequired = false; loading = true
        defer { if request == id { loading = false } }
        await trace(context, stage: stage, outcome: "start", id: id, began: began)
        guard context.current, request == id else { return }
        do {
            let result = try await operation()
            guard context.current, request == id else { return }
            value = result
            await trace(context, stage: stage, outcome: "success", id: id, began: began)
        } catch {
            guard context.current, request == id else { return }
            if error is CancellationError { return }
            let status = (error as? APIError)?.statusCode
            if !preserveValue || status == 402 || status == 403 { value = nil }
            if status == 402 { planRequired = true }
            else {
                self.error = UserFacingError.message(for: error)
                if (error as? APIError)?.statusCode == 403 { context.denied() }
            }
            await trace(context, stage: stage, outcome: "failure", id: id, began: began, code: SATAgentProfileDiagnostics.errorCode(error))
        }
    }
    private func trace(_ context: SATBuildReadContext, stage: String, outcome: String, id: UUID, began: ContinuousClock.Instant, code: String = "none") async {
        guard let url = context.scope.baseURL else { return }
        await SATAgentProfileDiagnostics.shared.record(stage: stage, outcome: outcome, request: id.uuidString, scope: SATAgentProfileDiagnostics.scope(url), elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": code])
    }
}

/// Representative local data only; entering preview never calls workspace APIs.
enum SATBuildBrowsePreview {
    static let status = SATBuildSQLStatus(ok: true, entitled: true, plan: "pro", limits: .init(queriesPerHour: 1000, storageBytes: 1_073_741_824, backupsEnabled: true), queriesThisHour: 12, storageBytes: 524_288)
    static let apps = [SATBuildLiveApp(slug: "launch-page", title: "Launch page", status: "live", publicUrl: nil, apiUrl: nil, usage7d: metrics)]
    static let metrics = SATBuildUsageMetrics(pageVisits: 128, apiHits: 42, apiErrors: 1, uniqueVisitors: 84)
    static let tables = [SATBuildSQLTable(name: "leads", rowEstimate: 2)]
    static func page(search: String = "") -> SATBuildTablePage {
        let rows = [SATBuildTablePage.Row(rowId: "one", values: ["name": .string("Alex Rivera"), "company": .string("North Studio"), "active": .bool(true)]), SATBuildTablePage.Row(rowId: "two", values: ["name": .string("Sam Lee"), "company": .string("Calm Works"), "active": .bool(false)])]
            .filter { search.isEmpty || $0.values.values.contains { SATBuildCellDisplay.text($0).localizedCaseInsensitiveContains(search) } }
        return SATBuildTablePage(ok: true, table: "leads", columns: [.init(name: "name", label: "Name", kind: "text"), .init(name: "company", label: "Company", kind: "text"), .init(name: "active", label: "Active", kind: "yesno")], rows: rows, total: rows.count, limit: 50, offset: 0)
    }
    static let usage = SATBuildUsageSummary(ok: true, totals: metrics, apps: [.init(slug: "launch-page", pageVisits: 128, apiHits: 42, apiErrors: 1, uniqueVisitors: 84, series: [.init(day: "2026-10-24", pageVisits: 52, apiHits: 18, apiErrors: 0), .init(day: "2026-10-25", pageVisits: 76, apiHits: 24, apiErrors: 1)])])
}
