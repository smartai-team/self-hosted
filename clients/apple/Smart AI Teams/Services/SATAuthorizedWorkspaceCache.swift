import CryptoKit
import Foundation

/// Previously authorized reads only. This cache never grants permission to send
/// work, rotate credentials, or call a provider while authorization is pending.
@MainActor
final class SATAuthorizedWorkspaceCache {
    static let shared = SATAuthorizedWorkspaceCache()
    struct Entry: Codable, Equatable {
        let user: SATUser
        let workspaces: [WorkspaceRecord]
        let selectedWorkspaceID: String
        let tenantOrigin: String
    }
    struct Scope: Hashable {
        fileprivate let account: String
        fileprivate let directory: String
    }
    private struct Record: Codable {
        let version: Int
        let savedAt: Date
        let data: Data
    }
    private let root: URL
    private let now: () -> Date
    private let maximumAge: TimeInterval = 7 * 24 * 3600
    private let maximumRecordBytes = 2 * 1024 * 1024
    private let maximumAccountBytes = 16 * 1024 * 1024
    private var invalidAccounts: Set<String> = []
    private var generations: [Scope: Int] = [:]

    // Explicit teardown avoids the synthesized actor teardown defect also
    // handled by AppSession (swift#88036); no actor-bound cleanup is necessary.
    deinit {}

    init(root: URL? = nil, now: @escaping () -> Date = Date.init) {
        self.root = root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SATAuthorizedWorkspace", isDirectory: true)
        self.now = now
    }

    private func digest(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func account(_ token: String) -> String { digest("sat-cache-v1\u{0}" + token) }

    func scope(token: String, workspaceID: String, origin: URL) -> Scope? {
        guard !token.isEmpty, !workspaceID.isEmpty, origin.scheme == "https",
              let host = origin.host?.lowercased(), origin.user == nil, origin.password == nil,
              origin.port == nil || origin.port == 443 else { return nil }
        let key = account(token)
        return Scope(account: key, directory: digest(workspaceID + "\u{0}https://" + host))
    }

    func loadEntry(token: String) -> Entry? {
        let key = account(token)
        guard !invalidAccounts.contains(key), let bytes = read(account: key, directory: "", key: "entry"),
              let entry = try? JSONDecoder().decode(Entry.self, from: bytes),
              entry.workspaces.contains(where: { $0.id == entry.selectedWorkspaceID && $0.status == "active" }) else { return nil }
        return entry
    }

    /// Only call after both control-plane membership and tenant session validation.
    func saveEntry(_ entry: Entry, token: String) {
        let key = account(token)
        guard !invalidAccounts.contains(key), let bytes = try? JSONEncoder().encode(entry) else { return }
        write(bytes, account: key, directory: "", key: "entry")
    }

    func read(_ path: String, scope: Scope) -> Data? {
        guard Self.permits(path), !invalidAccounts.contains(scope.account) else { return nil }
        return read(account: scope.account, directory: scope.directory, key: path)
    }

    func generation(for scope: Scope) -> Int { generations[scope, default: 0] }

    func save(_ data: Data, path: String, scope: Scope, expectedGeneration: Int? = nil) {
        guard Self.permits(path), !invalidAccounts.contains(scope.account),
              expectedGeneration == nil || expectedGeneration == generation(for: scope) else { return }
        write(data, account: scope.account, directory: scope.directory, key: path)
    }

    func reject(_ path: String, scope: Scope) {
        guard Self.permits(path) else { return }
        generations[scope, default: 0] += 1
        // A denied conversation can also appear in list snippets. Purge this
        // workspace's reads together, retaining other accounts/workspaces.
        try? FileManager.default.removeItem(at: root.appendingPathComponent(scope.account).appendingPathComponent(scope.directory))
    }

    func removeEntry(token: String) {
        try? FileManager.default.removeItem(at: file(account: account(token), directory: "", key: "entry"))
    }

    func invalidate(token: String) {
        let key = account(token)
        // Fence outstanding requests before removing files. A late network result
        // cannot recreate a signed-out account's cached conversations.
        invalidAccounts.insert(key)
        try? FileManager.default.removeItem(at: root.appendingPathComponent(key))
    }

    static func permits(_ path: String) -> Bool {
        if ["/api/chat/sessions", "/api/agents", "/api/tasks", "/api/projects", "/api/meetings"].contains(path) { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        return parts.count == 4 && parts[0] == "api" && parts[1] == "chat" && parts[2] == "sessions"
            && !parts[3].contains("?") && !parts[3].contains("%") && parts[3] != "." && parts[3] != ".."
    }

    private func file(account: String, directory: String, key: String) -> URL {
        root.appendingPathComponent(account).appendingPathComponent(directory)
            .appendingPathComponent(digest(key) + ".json")
    }

    private func read(account: String, directory: String, key: String) -> Data? {
        let url = file(account: account, directory: directory, key: key)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximumRecordBytes * 2,
              let bytes = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: bytes), record.version == 1,
              record.data.count <= maximumRecordBytes else { return nil }
        let age = now().timeIntervalSince(record.savedAt)
        guard age >= 0, age <= maximumAge else {
            try? FileManager.default.removeItem(at: url); return nil
        }
        return record.data
    }

    private func write(_ data: Data, account: String, directory: String, key: String) {
        guard data.count <= maximumRecordBytes else { return }
        let url = file(account: account, directory: directory, key: key)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete])
            var accountURL = root.appendingPathComponent(account)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try accountURL.setResourceValues(values)
            let record = Record(version: 1, savedAt: now(), data: data)
            try JSONEncoder().encode(record).write(to: url, options: [.atomic, .completeFileProtection])
            // Bounded local storage, including stale records. Never log payloads.
            let files = FileManager.default.enumerator(at: accountURL, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" } ?? []
            let ordered = files.sorted {
                ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                    < ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
            var total = ordered.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            for old in ordered where total > maximumAccountBytes {
                total -= (try? old.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                try? FileManager.default.removeItem(at: old)
            }
        } catch {
            SATLog.debug("workspace_cache outcome=unavailable")
        }
    }
}

/// Captures account/workspace generation, never the credential in a disk record.
@MainActor
struct SATAuthorizedCacheAccess {
    let cache: SATAuthorizedWorkspaceCache
    let scope: SATAuthorizedWorkspaceCache.Scope
    let isCurrent: () -> Bool
    let canUseNetwork: () -> Bool
}
