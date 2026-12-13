import Foundation

enum SATChatStudioSection: String, CaseIterable, Identifiable {
    case chat, imagine, build
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    func enabled(by access: PlatformFeatureAccess?) -> Bool {
        switch self {
        case .chat: true
        case .imagine: access?.imagine == true
        case .build: access?.build == true
        }
    }
    static func available(_ access: PlatformFeatureAccess?) -> [Self] { allCases.filter { $0.enabled(by: access) } }
    func resolved(_ access: PlatformFeatureAccess?) -> Self { enabled(by: access) ? self : .chat }
}

/// Restrict all native file and preview operations to this project's subtree.
enum SATBuildPaths {
    static func validRelative(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("%") }
    }
    static func root(_ sitesPath: String) -> String? {
        guard validRelative(sitesPath) else { return nil }
        return "build/" + sitesPath
    }
    static func contains(_ path: String, root: String) -> Bool {
        validRelative(path) && (path == root || path.hasPrefix(root + "/"))
    }
    static func query(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }
    static func proposal(_ text: String) -> String? {
        let parts = text.components(separatedBy: "```")
        guard parts.count == 3, let newline = parts[1].firstIndex(of: "\n") else { return nil }
        return String(parts[1][parts[1].index(after: newline)...]).trimmingCharacters(in: .newlines)
    }
    static func canonicalSavedText(_ value: String) -> String { value.hasSuffix("\n") ? value : value + "\n" }
    static func starter(title: String) -> String {
        let escaped = title.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        return "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>\(escaped)</title><style>body{font-family:system-ui;margin:0;padding:10vh 8vw;background:#f8f7f3;color:#202820}h1{font-size:clamp(2rem,8vw,5rem)}p{font-size:1.1rem;line-height:1.6}</style></head><body><h1>\(escaped)</h1><p>Your next idea starts here.</p></body></html>"
    }
}

/// Mirrors the web preview's default CDN policy. Credentials are never embedded in project HTML.
enum SATBuildPreviewPolicy {
    static let csp: String = {
        let hosts = ["cdn.tailwindcss.com", "cdn.jsdelivr.net", "unpkg.com", "cdnjs.cloudflare.com", "esm.sh", "cdn.skypack.dev", "ga.jspm.io", "ajax.googleapis.com", "code.jquery.com", "stackpath.bootstrapcdn.com", "maxcdn.bootstrapcdn.com", "use.fontawesome.com", "kit.fontawesome.com", "static.cloudflareinsights.com", "www.gstatic.com", "fonts.googleapis.com", "fonts.gstatic.com"]
        let cdns = hosts.map { "https://" + $0 }.joined(separator: " ")
        return "default-src 'self'; script-src 'self' 'unsafe-inline' " + cdns + "; style-src 'self' 'unsafe-inline' " + cdns + "; font-src 'self' data: " + cdns + "; img-src 'self' data: blob: https:; media-src 'self' data: blob: https:; connect-src 'self' https:; frame-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'"
    }()
    static func html(_ data: Data) throws -> Data {
        guard var html = String(data: data, encoding: .utf8) else { throw APIError.decode }
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"" + csp + "\">"
        if let head = html.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) { html.insert(contentsOf: meta, at: head.upperBound) }
        else { html = meta + html }
        return Data(html.utf8)
    }
}

enum SATStudioFileContent {
    static func read(_ url: URL) throws -> String {
        let count = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard count <= 200_000 else { throw APIError.http(status: 413, message: "This file is too large for the mobile editor.", code: nil) }
        guard let value = String(data: try Data(contentsOf: url), encoding: .utf8) else { throw APIError.decode }
        return value
    }
}

enum SATImagineInputPolicy {
    static func durations(_ offered: [Int]) -> [Int] { offered.filter { (2...12).contains($0) } }
    static func frames(_ old: [String: String], roles: [String], editSource: String?) -> [String: String] {
        var next = old.filter { roles.contains($0.key) }
        if let editSource, let role = roles.first, next.isEmpty { next[role] = old.values.first ?? editSource }
        return next
    }
    static func validEdit(roles: [String], frames: [String: String], requiresStart: Bool) -> Bool {
        (!requiresStart || frames["start"] != nil) && roles.contains { !(frames[$0] ?? "").isEmpty }
    }
    static func acceptsUpload(modelID: String, currentModel: SATImagineModel?, role: String) -> Bool {
        currentModel?.id == modelID && currentModel?.capabilities.frames.contains(role) == true
    }
}
