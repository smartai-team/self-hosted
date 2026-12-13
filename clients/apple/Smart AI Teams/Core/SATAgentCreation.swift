import Foundation

enum SATAgentCreation {
    static let agentIDMaxChars = 32
    static let nameMaxChars = 64
    static let briefDescriptionMaxChars = 500
    static let roleMaxChars = 4_000

    static let defaultRole =
        "Collaborate with the team, work assigned tasks carefully, and communicate concise progress updates."
    static let defaultTheme = "Helpful, focused teammate"

    static let systemDefaultModel = "__system_default__"

    static let createStatusMessages = [
        "Preparing agent workspace…",
        "Training the agent…",
        "Hiring the agent for your team…",
    ]

    static func normalizeAgentID(_ value: String) -> String {
        var slug = value
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "[^a-z0-9-]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
        while slug.first != nil, slug.first?.isLetter != true {
            slug.removeFirst()
        }
        slug = String(slug.prefix(agentIDMaxChars))
        while slug.last == "-" { slug.removeLast() }
        return slug
    }

    static func agentIDFromName(_ name: String) -> String {
        normalizeAgentID(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
