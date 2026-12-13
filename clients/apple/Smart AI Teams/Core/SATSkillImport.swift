import Foundation
import UniformTypeIdentifiers

struct SATSkillImportDraft: Equatable, Identifiable {
    let id = UUID()
    let content: String
    let suggestedFilename: String?
    let suggestedSkillId: String
    let suggestedName: String
}

enum SATSkillImport {
    private static let pendingContentKey = "sat.pendingSkillImportContent"
    private static let pendingFilenameKey = "sat.pendingSkillImportFilename"

    static let markdownTypes: [UTType] = [.plainText, .text, .utf8PlainText]
        + (UTType(filenameExtension: "md").map { [$0] } ?? [])

    static func stage(content: String, suggestedFilename: String?) {
        UserDefaults.standard.set(content, forKey: pendingContentKey)
        if let suggestedFilename, !suggestedFilename.isEmpty {
            UserDefaults.standard.set(suggestedFilename, forKey: pendingFilenameKey)
        } else {
            UserDefaults.standard.removeObject(forKey: pendingFilenameKey)
        }
    }

    static func consumePending() -> SATSkillImportDraft? {
        guard let content = UserDefaults.standard.string(forKey: pendingContentKey),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        UserDefaults.standard.removeObject(forKey: pendingContentKey)
        let filename = UserDefaults.standard.string(forKey: pendingFilenameKey)
        UserDefaults.standard.removeObject(forKey: pendingFilenameKey)
        return makeDraft(content: content, suggestedFilename: filename)
    }

    static func makeDraft(content: String, suggestedFilename: String?) -> SATSkillImportDraft {
        let skillId = inferSkillId(content: content, filename: suggestedFilename)
        let name = parseDisplayName(content: content, fallback: skillId)
        return SATSkillImportDraft(
            content: normalizeContent(content),
            suggestedFilename: suggestedFilename,
            suggestedSkillId: skillId,
            suggestedName: name
        )
    }

    static func loadFile(url: URL) throws -> SATSkillImportDraft {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let content = try String(contentsOf: url, encoding: .utf8)
        return makeDraft(content: content, suggestedFilename: url.lastPathComponent)
    }

    nonisolated static func inferSkillId(content: String, filename: String?) -> String {
        if let fromName = filename.flatMap(skillIdFromFilename), !fromName.isEmpty {
            return fromName
        }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            for line in lines.dropFirst() {
                if line.trimmingCharacters(in: .whitespaces) == "---" { break }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("id:") {
                    let raw = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    let normalized = normalizeSkillId(String(raw))
                    if !normalized.isEmpty { return normalized }
                }
            }
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                return normalizeSkillId(String(trimmed.dropFirst(2)))
            }
        }
        return normalizeSkillId(filename ?? "imported-skill")
    }

    nonisolated static func parseDisplayName(content: String, fallback: String) -> String {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            for line in lines.dropFirst() {
                if line.trimmingCharacters(in: .whitespaces) == "---" { break }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("name:") {
                    let name = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { return name }
                }
            }
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                return String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
        }
        return fallback
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    nonisolated static func normalizeContent(_ content: String) -> String {
        content.hasSuffix("\n") ? content : content + "\n"
    }

    nonisolated private static func skillIdFromFilename(_ filename: String) -> String? {
        let path = filename as NSString
        let stem = (path.lastPathComponent as NSString).deletingPathExtension
        let base = stem.caseInsensitiveCompare("SKILL") == .orderedSame
            ? (path.deletingLastPathComponent as NSString).lastPathComponent
            : stem
        let normalized = normalizeSkillId(base)
        return normalized.isEmpty ? nil : normalized
    }

    nonisolated private static func normalizeSkillId(_ raw: String) -> String {
        var token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while token.hasPrefix("/") { token.removeFirst() }
        token = token
            .replacingOccurrences(of: "\\s+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "[^a-z0-9/_-]+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-/"))
        return token
    }
}
