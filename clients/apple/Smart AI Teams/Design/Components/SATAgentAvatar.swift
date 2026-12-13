import SwiftUI

enum SATAgentAvatarSize {
    case xs
    case small
    case medium
    case large
    case hero

    var dimension: CGFloat {
        switch self {
        case .xs: 22
        case .small: 28
        case .medium: 36
        case .large: 48
        case .hero: 64
        }
    }

    var font: Font {
        switch self {
        case .xs: .satCaption2.weight(.bold)
        case .small: .satCaption.weight(.bold)
        case .medium: .satSubheadline.weight(.bold)
        case .large: .satHeadline.weight(.bold)
        case .hero: .satTitle3.weight(.bold)
        }
    }

    var emojiFont: Font {
        switch self {
        case .xs: .system(size: 13)
        case .small: .system(size: 16)
        case .medium: .system(size: 20)
        case .large: .system(size: 28)
        case .hero: .system(size: 38)
        }
    }
}

enum SATAgentAvatarContent {
    case initial
    case emojiOrInitial
}

struct SATAgentAvatar: View {
    let agentId: String
    var emoji: String?
    var displayName: String?
    var iconId: String?
    var iconColorId: String?
    var imageURL: URL?
    var size: SATAgentAvatarSize = .medium
    var content: SATAgentAvatarContent = .initial
    var resolveFromDirectory = true

    var body: some View {
        let _ = SATAgentIdentityDirectory.shared.revision
        let dimension = size.dimension
        let resolved = resolvedProfile
        let profile = SATProfileIcon.visual(iconId: resolved.iconId, colorId: resolved.colorId)
        Circle()
            .fill(background(profile))
            .frame(width: dimension, height: dimension)
            .overlay {
                mark(dimension: dimension, profile: profile, displayName: resolved.name)
            }
            .overlay {
                if let imageURL {
                    AsyncImage(url: imageURL) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: dimension, height: dimension)
                        }
                    }
                    .frame(width: dimension, height: dimension)
                }
            }
            .clipShape(Circle())
            .overlay {
                Circle()
                    .stroke(Color.white.opacity(0.7), lineWidth: max(1, dimension / 28))
            }
            .shadow(color: shadowColor.opacity(0.24), radius: max(3, dimension / 8), y: max(1.5, dimension / 16))
            .accessibilityLabel("Avatar for \(displayName ?? agentId)")
    }

    init(
        agentId: String,
        emoji: String? = nil,
        displayName: String? = nil,
        iconId: String? = nil,
        iconColorId: String? = nil,
        imageURL: URL? = nil,
        size: SATAgentAvatarSize = .medium,
        content: SATAgentAvatarContent = .initial,
        resolveFromDirectory: Bool = true
    ) {
        self.agentId = agentId
        self.emoji = emoji
        self.displayName = displayName
        self.iconId = iconId
        self.iconColorId = iconColorId
        self.imageURL = imageURL
        self.size = size
        self.content = content
        self.resolveFromDirectory = resolveFromDirectory
    }

    init(
        agent: AgentSummary,
        size: SATAgentAvatarSize = .medium,
        content: SATAgentAvatarContent = .initial,
        resolveFromDirectory: Bool = true
    ) {
        self.agentId = agent.id
        self.emoji = agent.emoji
        self.displayName = agent.displayName
        self.iconId = agent.iconId
        self.iconColorId = agent.iconColorId
        self.imageURL = agent.profileImageURL
        self.size = size
        self.content = content
        self.resolveFromDirectory = resolveFromDirectory
    }

    private var resolvedProfile: (iconId: String?, colorId: String?, name: String?) {
        guard resolveFromDirectory else { return (iconId, iconColorId, displayName) }
        return SATAgentIdentityDirectory.shared.resolve(
            agentId: agentId,
            iconId: iconId,
            iconColorId: iconColorId,
            displayName: displayName
        )
    }

    @ViewBuilder
    private func mark(dimension: CGFloat, profile: SATProfileIcon.Visual?, displayName: String?) -> some View {
        if let profile {
            switch profile.glyph {
            case .initials:
                Text(SATProfileIcon.initials(agentId: agentId, displayName: displayName))
                    .font(size.font)
                    .foregroundStyle(Color(hex: profile.foreground))
                    .minimumScaleFactor(0.72)
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: dimension * 0.46, weight: .semibold))
                    .foregroundStyle(Color(hex: profile.foreground))
            case .agent(let character):
                SATProfileAgentGlyph(
                    character: character,
                    fillHex: profile.characterFillHex ?? profile.fillHex,
                    background: profile.characterBackground
                )
                    .frame(width: dimension, height: dimension)
                    .clipShape(Circle())
            }
        } else if content == .emojiOrInitial, let identityEmoji {
            Text(identityEmoji)
                .font(size.emojiFont)
                .minimumScaleFactor(0.72)
        } else {
            Text(initial)
                .font(size.font)
                .foregroundStyle(.white)
                .minimumScaleFactor(0.72)
        }
    }

    private var identityEmoji: String? {
        let value = emoji?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty, value != "🤖" else { return nil }
        return value
    }

    private var initial: String {
        let cleaned = agentId
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
        guard let first = cleaned.first else { return "?" }
        return String(first).uppercased()
    }

    private func background(_ profile: SATProfileIcon.Visual?) -> AnyShapeStyle {
        if case .agent = profile?.glyph, let profile {
            return AnyShapeStyle(profile.characterBackground)
        }
        if let profile {
            return AnyShapeStyle(LinearGradient(colors: profile.gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        return AnyShapeStyle(LinearGradient(colors: [palette.start, palette.end], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var shadowColor: Color {
        let resolved = resolvedProfile
        guard let profile = SATProfileIcon.visual(iconId: resolved.iconId, colorId: resolved.colorId) else {
            return palette.shadow
        }
        if case .agent = profile.glyph { return profile.fill }
        return profile.gradient.first ?? palette.shadow
    }

    private var palette: SATAgentAvatarPalette {
        SATAgentAvatarPalette.palette(for: agentId)
    }
}

extension AgentSummary {
    var avatarTitlePrefix: String {
        let trimmed = emoji?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, trimmed != "🤖" { return trimmed }
        let cleaned = id
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
        return String(cleaned.prefix(2)).uppercased()
    }
}

private struct SATAgentAvatarPalette {
    let start: Color
    let end: Color
    let shadow: Color

    static func palette(for text: String) -> SATAgentAvatarPalette {
        let palettes: [SATAgentAvatarPalette] = [
            SATAgentAvatarPalette(start: Color(hex: "#6366f1"), end: Color(hex: "#8b5cf6"), shadow: Color(hex: "#6366f1")),
            SATAgentAvatarPalette(start: Color(hex: "#06b6d4"), end: Color(hex: "#0ea5e9"), shadow: Color(hex: "#06b6d4")),
            SATAgentAvatarPalette(start: Color(hex: "#10b981"), end: Color(hex: "#14b8a6"), shadow: Color(hex: "#10b981")),
            SATAgentAvatarPalette(start: Color(hex: "#d946ef"), end: Color(hex: "#ec4899"), shadow: Color(hex: "#d946ef")),
            SATAgentAvatarPalette(start: Color(hex: "#f59e0b"), end: Color(hex: "#f97316"), shadow: Color(hex: "#f59e0b"))
        ]
        return palettes[stableHash(text) % palettes.count]
    }

    private static func stableHash(_ text: String) -> Int {
        var hash = 0
        for scalar in text.unicodeScalars {
            hash = ((hash << 5) &- hash) &+ Int(scalar.value)
        }
        return abs(hash)
    }
}
