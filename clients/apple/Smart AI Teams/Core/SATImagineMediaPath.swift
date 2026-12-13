import Foundation

enum SATImagineMediaPath {
    static func valid(_ path: String) -> Bool {
        guard !path.contains("%"), !path.contains("?"), !path.contains("#"), !path.contains("\\"), !path.contains("..") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0].isEmpty, parts[1] == "api", parts[2] == "imagine", ["assets", "uploads"].contains(String(parts[3])) else { return false }
        return !parts[4].isEmpty && parts[4].utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }
    static func path(id: String, uploaded: Bool = false) -> String { "/api/imagine/" + (uploaded ? "uploads/" : "assets/") + SATPathEncoding.encodePathComponent(id) }
}
