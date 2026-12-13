import Foundation

enum SATBuildSection: String, CaseIterable, Identifiable {
    case studio, live, data
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum SATBuildDataSection: String, CaseIterable, Identifiable {
    case tables, usage
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct SATBuildSQLStatus: Decodable {
    struct Limits: Decodable {
        let queriesPerHour: Int
        let storageBytes: Int64
        let backupsEnabled: Bool
    }
    let ok: Bool
    let entitled: Bool
    let plan: String
    let limits: Limits
    let queriesThisHour: Int
    let storageBytes: Int64?
}

struct SATBuildUsageMetrics: Decodable {
    let pageVisits: Int
    let apiHits: Int
    let apiErrors: Int?
    let uniqueVisitors: Int
    var errors: Int { apiErrors ?? 0 }
}

struct SATBuildUsagePoint: Decodable, Identifiable {
    let day: String
    let pageVisits: Int
    let apiHits: Int
    let apiErrors: Int?
    var id: String { day }
}

struct SATBuildLiveApp: Decodable, Identifiable {
    let slug: String
    let title: String
    let status: String
    let publicUrl: String?
    let apiUrl: String?
    let usage7d: SATBuildUsageMetrics?
    var id: String { slug }
    var statusLabel: String {
        switch status {
        case "live": "Live"
        case "archived": "Archived"
        default: "Unpublished"
        }
    }
    /// Public destinations never receive the tenant client's bearer credentials.
    var shareURL: URL? {
        guard let raw = publicUrl ?? apiUrl, let url = URL(string: raw),
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct SATBuildAppsResponse: Decodable { let ok: Bool; let apps: [SATBuildLiveApp] }
struct SATBuildTablesResponse: Decodable { let ok: Bool; let tables: [SATBuildSQLTable] }
struct SATBuildSQLTable: Decodable, Identifiable, Hashable {
    let name: String
    let rowEstimate: Int?
    var id: String { name }
    var title: String { name.replacingOccurrences(of: "_", with: " ").capitalized }
}
struct SATBuildTablePage: Decodable {
    struct Column: Decodable, Identifiable {
        let name: String
        let label: String
        let kind: String
        var id: String { name }
    }
    struct Row: Decodable, Identifiable {
        let rowId: String
        let values: [String: SATJSONValue]
        var id: String { rowId }
    }
    let ok: Bool
    let table: String
    let columns: [Column]
    let rows: [Row]
    let total: Int
    let limit: Int
    let offset: Int
    var hasNext: Bool { !rows.isEmpty && offset + rows.count < total }
    var rangeLabel: String { rows.isEmpty ? "0 of \(total) rows" : "\(offset + 1)–\(offset + rows.count) of \(total) rows" }
}
struct SATBuildUsageSummary: Decodable {
    struct App: Decodable, Identifiable {
        let slug: String
        let pageVisits: Int
        let apiHits: Int
        let apiErrors: Int?
        let uniqueVisitors: Int
        let series: [SATBuildUsagePoint]
        var id: String { slug }
    }
    let ok: Bool
    let totals: SATBuildUsageMetrics
    let apps: [App]
}

enum SATBuildCellDisplay {
    static func text(_ value: SATJSONValue?) -> String {
        guard let value else { return "—" }
        switch value {
        case .null: return "—"
        case .string(let text): return text
        case .bool(let flag): return flag ? "Yes" : "No"
        case .number(let number): return number.formatted(.number.precision(.significantDigits(1...16)))
        case .array, .object:
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "—"
        }
    }
}

extension SATStudioAPI {
    func buildStatus() async throws -> SATBuildSQLStatus {
        let result: SATBuildSQLStatus = try await client.request("/api/workspace-sql/status")
        guard result.ok else { throw APIError.decode }; return result
    }
    func liveApps() async throws -> [SATBuildLiveApp] {
        let result: SATBuildAppsResponse = try await client.request("/api/workspace-apps")
        guard result.ok else { throw APIError.decode }; return result.apps
    }
    func buildTables() async throws -> [SATBuildSQLTable] {
        let result: SATBuildTablesResponse = try await client.request("/api/workspace-sql/tables")
        guard result.ok else { throw APIError.decode }; return result.tables
    }
    func buildTable(_ table: String, search: String, offset: Int) async throws -> SATBuildTablePage {
        guard !table.isEmpty, table.utf8.count <= 63, table.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_").contains($0) }), offset >= 0, search.count <= 500 else { throw APIError.invalidURL }
        let path = "/api/workspace-sql/tables/" + SATPathEncoding.encodePathComponent(table)
            + "?limit=50&offset=\(offset)&search=" + SATBuildPaths.query(search)
        let result: SATBuildTablePage = try await client.request(path)
        guard result.ok, result.table == table else { throw APIError.decode }; return result
    }
    func buildUsage(range: String, slug: String) async throws -> SATBuildUsageSummary {
        guard ["7d", "30d", "90d"].contains(range) else { throw APIError.invalidURL }
        let path = "/api/workspace-apps/usage?range=" + range + (slug.isEmpty ? "" : "&slug=" + SATBuildPaths.query(slug))
        let result: SATBuildUsageSummary = try await client.request(path)
        guard result.ok else { throw APIError.decode }; return result
    }
}
