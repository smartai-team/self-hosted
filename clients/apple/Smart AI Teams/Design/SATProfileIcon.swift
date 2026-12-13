import SwiftUI

/// Profile marks shared with the web agent and account avatars (`userProfile.ts`).
enum SATProfileIcon {
    struct Visual: Equatable {
        var gradient: [Color]
        /// Resolved profile color; legacy character ids use it for the body.
        var fillHex: String
        var glyph: Glyph
        /// Web `userProfileIconForeground`: dark ink on light custom fills.
        var foreground: String
        /// New `character--rrggbb` ids store body color separately from the background.
        var characterFillHex: String? = nil

        var fill: Color { Color(hex: fillHex) }
        var characterBackground: Color { Color(hex: characterBackgroundHex) }
        var characterBackgroundHex: String { characterFillHex == nil ? "#edf1f7" : fillHex }
    }

    enum AgentCharacter: String, CaseIterable {
        case bean
        case cloud
        case screen
        case bunny
        case cat
        case bear
        case axolotl
        case sprout
    }

    enum Glyph: Equatable {
        case initials
        case symbol(String)
        case agent(AgentCharacter)
    }

    private struct Spec {
        var fill: String
        var start: String
        var end: String
        var kind: Kind
        var glyph: Glyph
    }

    private enum Kind {
        case color
        case mark
        case agent
    }

    static func visual(iconId: String?, colorId: String?) -> Visual? {
        guard let id = knownIconId(iconId) ?? (hasColor(colorId) ? "initials" : nil) else { return nil }
        let variant = characterVariant(id)
        guard let icon = catalog[variant?.character.rawValue ?? id] else { return nil }
        let resolvedColorId = knownColorId(colorId) ?? (variant == nil ? nil : "#edf1f7")
        if let hex = normalizedHex(resolvedColorId) {
            let light = mix(hex, toward: "#ffffff", amount: 0.22)
            let dark = mix(hex, toward: "#000000", amount: 0.22)
            let glyph: Glyph = icon.kind == .color ? .initials : icon.glyph
            return Visual(
                gradient: [Color(hex: light), Color(hex: dark)],
                fillHex: hex,
                glyph: glyph,
                foreground: foregroundHex(for: hex),
                characterFillHex: variant?.bodyHex
            )
        }
        let color = resolvedColor(icon: icon, colorId: resolvedColorId)
        let inherit = id == "initials" || icon.kind != .color
        let source = inherit ? color : icon
        return Visual(
            gradient: [Color(hex: source.start), Color(hex: source.end)],
            fillHex: source.fill,
            glyph: icon.glyph,
            foreground: foregroundHex(for: source.fill),
            characterFillHex: variant?.bodyHex
        )
    }

    static func knownIconId(_ value: String?) -> String? {
        guard let value else { return nil }
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog[key] != nil || characterVariant(key) != nil ? key : nil
    }

    private static func characterVariant(_ id: String) -> (character: AgentCharacter, bodyHex: String)? {
        let parts = id.components(separatedBy: "--")
        guard parts.count == 2,
              let character = AgentCharacter(rawValue: parts[0]),
              parts[1].range(of: #"^[0-9a-f]{6}$"#, options: .regularExpression) != nil else { return nil }
        return (character, "#\(parts[1])")
    }

    static func knownColorId(_ value: String?) -> String? {
        if let hex = normalizedHex(value) { return hex }
        guard let value else { return nil }
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let spec = catalog[key], spec.kind == .color else { return nil }
        return key
    }

    /// `**Icon:**` and `**Color:**` lines from IDENTITY.md. These win over a stale list icon such as cloud.
    static func identityFields(in markdown: String?) -> (iconId: String?, colorId: String?) {
        let text = markdown ?? ""
        let icon = knownIconId(boldField("Icon", in: text))
        let color = knownColorId(boldField("Color", in: text))
        // Match the web/server resolver: this pair is a template placeholder,
        // while initials with a chosen background is an explicit saved profile.
        let savedColor = color == "initials" ? nil : color
        let savedIcon = icon == "initials" && savedColor == nil ? nil : icon
        return (savedIcon, savedColor)
    }

    private static func boldField(_ label: String, in markdown: String) -> String? {
        let prefix = "**\(label):**"
        for line in markdown.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(prefix) else { continue }
            let value = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : String(value)
        }
        return nil
    }

    static func normalizedHex(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^#?[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil else { return nil }
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        return "#\(digits.lowercased())"
    }

    private static func hasColor(_ value: String?) -> Bool {
        if normalizedHex(value) != nil { return true }
        guard let value, let color = catalog[value] else { return false }
        return color.kind == .color
    }

    /// Matches web `userProfileIconForeground` (luminance above 0.64 uses ink).
    static func foregroundHex(for fill: String) -> String {
        guard let hex = normalizedHex(fill) else { return "#f8fafc" }
        let raw = Int(hex.dropFirst(), radix: 16) ?? 0
        let r = Double((raw >> 16) & 0xff)
        let g = Double((raw >> 8) & 0xff)
        let b = Double(raw & 0xff)
        let luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
        return luminance > 0.64 ? "#0f172a" : "#f8fafc"
    }

    static func mix(_ hex: String, toward: String, amount: Double) -> String {
        func channel(_ value: String, shift: Int) -> Double {
            let raw = Int(value.dropFirst(), radix: 16) ?? 0
            return Double((raw >> shift) & 0xff)
        }
        func blend(_ shift: Int) -> Int {
            let from = channel(hex, shift: shift)
            let to = channel(toward, shift: shift)
            return max(0, min(255, Int((from + (to - from) * amount).rounded())))
        }
        return String(format: "#%02x%02x%02x", blend(16), blend(8), blend(0))
    }

    /// Matches web `agentIdentityAvatarName` + `userProfileInitials`.
    static func initials(agentId: String, displayName: String?) -> String {
        let id = agentId.replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (displayName ?? "")
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source: String
        if !name.isEmpty, name.lowercased() != id.lowercased() {
            source = name
        } else {
            source = String(id.prefix(1)).uppercased()
        }
        let parts = source.split(whereSeparator: { $0.isWhitespace })
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        let letters = source.isEmpty ? "?" : String(source.prefix(2))
        return letters.uppercased()
    }

    private static func resolvedColor(icon: Spec, colorId: String?) -> Spec {
        if let colorId, let color = catalog[colorId], color.kind == .color {
            return color
        }
        if icon.kind == .color { return icon }
        if let match = catalog.first(where: { $0.value.kind == .color && $0.value.fill == icon.fill })?.value {
            return match
        }
        return catalog["initials"]!
    }

    private static let catalog: [String: Spec] = [
        "initials": Spec(fill: "#4f46e5", start: "#6366f1", end: "#4f46e5", kind: .color, glyph: .initials),
        "atelier": Spec(fill: "#4f46e5", start: "#6366f1", end: "#4f46e5", kind: .color, glyph: .initials),
        "aurora": Spec(fill: "#0369a1", start: "#06b6d4", end: "#0369a1", kind: .color, glyph: .initials),
        "ember": Spec(fill: "#c2410c", start: "#f59e0b", end: "#c2410c", kind: .color, glyph: .initials),
        "sage": Spec(fill: "#0f766e", start: "#10b981", end: "#0f766e", kind: .color, glyph: .initials),
        "slate": Spec(fill: "#334155", start: "#64748b", end: "#1e293b", kind: .color, glyph: .initials),
        "rose": Spec(fill: "#be185d", start: "#d946ef", end: "#be185d", kind: .color, glyph: .initials),
        "gold": Spec(fill: "#b45309", start: "#d97706", end: "#9a3412", kind: .color, glyph: .initials),
        "midnight": Spec(fill: "#1e1b4b", start: "#334155", end: "#1e1b4b", kind: .color, glyph: .initials),
        "coral": Spec(fill: "#e11d48", start: "#f43f5e", end: "#c2410c", kind: .color, glyph: .initials),
        "lilac": Spec(fill: "#7c3aed", start: "#8b5cf6", end: "#a21caf", kind: .color, glyph: .initials),
        "moss": Spec(fill: "#3f6212", start: "#65a30d", end: "#115e59", kind: .color, glyph: .initials),
        "pearl": Spec(fill: "#e9e7e2", start: "#f2f0eb", end: "#e9e7e2", kind: .color, glyph: .initials),
        "charcoal": Spec(fill: "#292d35", start: "#353a43", end: "#292d35", kind: .color, glyph: .initials),
        "spark": Spec(fill: "#4f46e5", start: "#6366f1", end: "#4f46e5", kind: .mark, glyph: .symbol("sparkle")),
        "leaf": Spec(fill: "#0f766e", start: "#10b981", end: "#0f766e", kind: .mark, glyph: .symbol("leaf")),
        "wave": Spec(fill: "#0369a1", start: "#06b6d4", end: "#075985", kind: .mark, glyph: .symbol("water.waves")),
        "star": Spec(fill: "#c2410c", start: "#f59e0b", end: "#c2410c", kind: .mark, glyph: .symbol("star")),
        "bolt": Spec(fill: "#7c3aed", start: "#8b5cf6", end: "#a21caf", kind: .mark, glyph: .symbol("bolt")),
        "moon": Spec(fill: "#1e293b", start: "#334155", end: "#312e81", kind: .mark, glyph: .symbol("moon")),
        "sun": Spec(fill: "#c2410c", start: "#f59e0b", end: "#be123c", kind: .mark, glyph: .symbol("sun.max")),
        "heart": Spec(fill: "#be123c", start: "#e11d48", end: "#9d174d", kind: .mark, glyph: .symbol("heart")),
        "gem": Spec(fill: "#4338ca", start: "#6366f1", end: "#0e7490", kind: .mark, glyph: .symbol("diamond")),
        "bloom": Spec(fill: "#6d28d9", start: "#d946ef", end: "#6d28d9", kind: .mark, glyph: .symbol("camera.macro")),
        "flame": Spec(fill: "#c2410c", start: "#f97316", end: "#9f1239", kind: .mark, glyph: .symbol("flame")),
        "orbit": Spec(fill: "#3730a3", start: "#0ea5e9", end: "#3730a3", kind: .mark, glyph: .symbol("atom")),
        "compass": Spec(fill: "#0f766e", start: "#14b8a6", end: "#115e59", kind: .mark, glyph: .symbol("location.north")),
        "droplet": Spec(fill: "#1d4ed8", start: "#38bdf8", end: "#1d4ed8", kind: .mark, glyph: .symbol("drop")),
        "bean": Spec(fill: "#4338ca", start: "#6366f1", end: "#312e81", kind: .agent, glyph: .agent(.bean)),
        "cloud": Spec(fill: "#0369a1", start: "#22d3ee", end: "#1d4ed8", kind: .agent, glyph: .agent(.cloud)),
        "screen": Spec(fill: "#0f766e", start: "#2dd4bf", end: "#115e59", kind: .agent, glyph: .agent(.screen)),
        "bunny": Spec(fill: "#ec91ba", start: "#ec91ba", end: "#ec91ba", kind: .agent, glyph: .agent(.bunny)),
        "cat": Spec(fill: "#ff984d", start: "#ff984d", end: "#ff984d", kind: .agent, glyph: .agent(.cat)),
        "bear": Spec(fill: "#bd906f", start: "#bd906f", end: "#bd906f", kind: .agent, glyph: .agent(.bear)),
        "axolotl": Spec(fill: "#ec91ba", start: "#ec91ba", end: "#ec91ba", kind: .agent, glyph: .agent(.axolotl)),
        "sprout": Spec(fill: "#62c995", start: "#62c995", end: "#62c995", kind: .agent, glyph: .agent(.sprout)),
    ]
}
