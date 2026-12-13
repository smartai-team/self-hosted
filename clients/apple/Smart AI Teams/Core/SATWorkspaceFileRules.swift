import Foundation

enum SATWorkspaceFileRules {
    /// Keep in sync with `WriteBody.content` max in multi-tenant-mclite/server/routes/fs/index.ts.
    static let maxWriteCharacters = 512_000
    private static let userFacingSnapshotRoot = "workspace"

    /// Strip legacy `workspace/` prefixes returned before server chroot rollout.
    static func normalizeBrowsePath(_ path: String) -> String {
        var normalized = path.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalized == userFacingSnapshotRoot { return "" }
        if normalized.hasPrefix("\(userFacingSnapshotRoot)/") {
            normalized = String(normalized.dropFirst("\(userFacingSnapshotRoot)/".count))
        }
        return normalized
    }

    /// The snapshot API stores user-visible files under `workspace/`; mobile displays that folder as `Workspace`.
    static func snapshotRequestPath(forBrowsePath path: String) -> String {
        let browsePath = normalizeBrowsePath(path)
        guard !browsePath.isEmpty else { return userFacingSnapshotRoot }
        return "\(userFacingSnapshotRoot)/\(browsePath)"
    }

    private static let editableTextExtensionPattern =
        #"\.(md|txt|text|json|jsonl|ndjson|ya?ml|toml|ini|cfg|conf|env|log|csv|tsv|xml|html?|css|scss|less|js|mjs|cjs|ts|tsx|jsx|sh|bash|zsh|py|rb|go|rs|java|kt|swift|php|c|cc|cpp|h|hpp|sql|graphql|gql)$"#

    private static let editableBasenames: Set<String> = [
        "dockerfile",
        "makefile",
        "readme",
        "license",
        "gitignore",
        "gitattributes",
        "npmrc",
        "editorconfig",
    ]

    private static let reservedBasenames: Set<String> = [
        "openclaw.json",
        "auth-profiles.json",
        "agents.md",
        "secrets",
    ]

    static func isMarkdownPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".md") || lower.hasSuffix(".markdown")
    }

    static func isEditableTextPath(_ path: String) -> Bool {
        let normalized = normalizeBrowsePath(path)
        guard !normalized.isEmpty else { return false }

        let lower = normalized.lowercased()
        if lower.hasPrefix("secrets/") || lower == "secrets" { return false }

        let name = (normalized.split(separator: "/").last.map(String.init) ?? normalized).lowercased()
        guard !name.isEmpty else { return false }
        if reservedBasenames.contains(name) { return false }

        if normalized.range(of: editableTextExtensionPattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if editableBasenames.contains(name) { return true }
        if name.hasPrefix("."), editableBasenames.contains(String(name.dropFirst())) { return true }
        return false
    }

    static func canEditWorkspaceFile(path: String, content: String?, serverCanWrite: Bool?) -> Bool {
        let normalized = normalizeBrowsePath(path)
        guard serverCanWrite == true else { return false }
        guard isEditableTextPath(normalized) else { return false }
        guard let content else { return false }
        return !isUnreadablePlaceholder(content)
    }

    static func isUnreadablePlaceholder(_ content: String) -> Bool {
        content == "(Binary or unreadable file)"
    }
}
