import Foundation

/// The same iconId / iconColorId contract used by the web Edit agent modal.
struct SATAgentProfileDraft: Equatable {
    var name: String
    var iconId: String
    var colorId: String
    var bodyHex: String

    static let backgrounds = ["atelier", "aurora", "ember", "sage", "slate", "rose", "gold", "midnight", "coral", "lilac", "moss", "pearl", "charcoal"]
    static let marks = ["initials", "spark", "leaf", "wave", "star", "bolt", "moon", "sun", "heart", "gem", "bloom", "flame", "orbit", "compass", "droplet"]
    static let bodyColors: [(name: String, hex: String)] = [
        ("Black", "#272b35"), ("White", "#f4f5f7"), ("Red", "#ef5363"),
        ("Orange", "#ff984d"), ("Yellow", "#f5d65b"), ("Green", "#62c995"), ("Blue", "#65a8f3")
    ]

    init(name: String, iconId: String?, colorId: String?) {
        self.name = name
        self.iconId = SATProfileIcon.knownIconId(iconId) ?? "initials"
        self.colorId = SATProfileIcon.knownColorId(colorId) ?? "atelier"
        bodyHex = "#65a8f3"
        if let visual = SATProfileIcon.visual(iconId: self.iconId, colorId: self.colorId),
           case .agent(let character) = visual.glyph {
            bodyHex = visual.characterFillHex ?? visual.fillHex
            // Translate legacy coupled body colors in memory, just like web.
            if visual.characterFillHex == nil {
                self.iconId = Self.variant(character, hex: bodyHex)
                self.colorId = "#edf1f7"
            }
        }
    }

    var normalizedName: String {
        name.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var isValid: Bool { !normalizedName.isEmpty && normalizedName.utf16.count <= 64 }

    var character: SATProfileIcon.AgentCharacter? {
        guard let visual = SATProfileIcon.visual(iconId: iconId, colorId: colorId),
              case .agent(let character) = visual.glyph else { return nil }
        return character
    }

    var backgroundPreviewIcon: String {
        if case .initials = SATProfileIcon.visual(iconId: iconId, colorId: colorId)?.glyph { return "initials" }
        return iconId
    }

    mutating func pickCharacter(_ character: SATProfileIcon.AgentCharacter) {
        iconId = Self.variant(character, hex: bodyHex)
    }

    mutating func pickBodyColor(_ hex: String) {
        guard let normalized = SATProfileIcon.normalizedHex(hex) else { return }
        bodyHex = normalized
        if let character { iconId = Self.variant(character, hex: normalized) }
    }

    mutating func pickBackground(_ value: String) {
        guard let color = SATProfileIcon.knownColorId(value) else { return }
        let isInitials: Bool
        if case .initials = SATProfileIcon.visual(iconId: iconId, colorId: colorId)?.glyph { isInitials = true }
        else { isInitials = false }
        colorId = color
        if isInitials { iconId = SATProfileIcon.normalizedHex(color) == nil ? color : "initials" }
    }

    static func variant(_ character: SATProfileIcon.AgentCharacter, hex: String) -> String {
        "\(character.rawValue)--\((SATProfileIcon.normalizedHex(hex) ?? "#65a8f3").dropFirst())"
    }
}

struct SATAgentProfileResponse: Decodable {
    let ok: Bool
    let id: String
    let name: String
    let iconId: String
    let iconColorId: String
}

extension AgentDetailResponse {
    var savedProfile: (iconId: String?, colorId: String?) {
        let saved = SATProfileIcon.identityFields(in: identityMd)
        return (saved.iconId ?? SATProfileIcon.knownIconId(iconId),
                saved.colorId ?? SATProfileIcon.knownColorId(iconColorId))
    }
}
