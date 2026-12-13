import SwiftUI
import UIKit

/// Renders assistant/user chat copy as Markdown (CommonMark via `AttributedString`).
enum SATChatMarkdown {
    enum BubbleStyle {
        case assistant
        case user

        func colors(palette: SATThemePalette) -> (foreground: Color, link: Color) {
            switch self {
            case .assistant:
                (palette.text, palette.primaryStrong)
            case .user:
                (.white, Color.white.opacity(0.92))
            }
        }
    }

    enum Block: Identifiable {
        case heading(String, level: Int)
        case paragraph(String)

        var id: String {
            switch self {
            case .heading(let text, let level): "h\(level)-\(text)"
            case .paragraph(let text): "p-\(text.hashValue)"
            }
        }
    }

    static func blocks(from markdown: String, style: BubbleStyle, alreadyPrepared: Bool = false) -> [Block] {
        let prepared = alreadyPrepared
            ? markdown
            : (style == .assistant ? SATAgentRichContent.prepareChatMarkdown(markdown) : markdown)
        return prepared
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { part -> Block in
                if part.hasPrefix("#") {
                    let level = part.prefix(while: { $0 == "#" }).count
                    if level > 0, part.count > level, part[part.index(part.startIndex, offsetBy: level)] == " " {
                        let title = String(part.dropFirst(level + 1))
                        return .heading(title, level: min(level, 6))
                    }
                }
                return .paragraph(part)
            }
    }

    static func attributedString(
        from markdown: String,
        style: BubbleStyle,
        palette: SATThemePalette,
        alreadyPrepared: Bool = false,
        linkAgentMentions: Bool = false
    ) -> AttributedString {
        let prepared = alreadyPrepared
            ? markdown
            : (style == .assistant ? SATAgentRichContent.prepareChatMarkdown(markdown) : markdown)
        let linked = linkAgentMentions ? SATChatMentions.linkify(prepared) : prepared
        let trimmed = linked.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AttributedString("") }

        let colors = style.colors(palette: palette)
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .full

        var attributed: AttributedString
        if let parsed = try? AttributedString(markdown: trimmed, options: options) {
            attributed = parsed
        } else {
            attributed = AttributedString(trimmed)
        }

        applyStyle(&attributed, style: style, palette: palette, colors: colors)
        return attributed
    }

    static func displayLines(from markdown: String) -> [String] {
        let normalized = markdown
            .replacingOccurrences(of: "  \n", with: "\n")
            .replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized
            .components(separatedBy: "\n")
        return lines.isEmpty ? [""] : lines
    }

    static func applyStyle(
        _ attributed: inout AttributedString,
        style: BubbleStyle,
        palette: SATThemePalette,
        colors: (foreground: Color, link: Color)? = nil
    ) {
        let colors = colors ?? style.colors(palette: palette)
        attributed.foregroundColor = colors.foreground
        for run in attributed.runs {
            if run.link != nil {
                attributed[run.range].foregroundColor = colors.link
                attributed[run.range].underlineStyle = .single
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                attributed[run.range].font = .system(.body, design: .monospaced)
                if style == .assistant {
                    attributed[run.range].backgroundColor = palette.surfaceMuted.opacity(0.85)
                } else {
                    attributed[run.range].backgroundColor = Color.white.opacity(0.18)
                }
            }
            if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                attributed[run.range].font = Font.satSubheadline.weight(.semibold)
            }
        }
    }
}

struct SATChatMarkdownText: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let markdown: String
    var style: SATChatMarkdown.BubbleStyle = .assistant
    var alreadyPrepared: Bool = false
    /// Turn `@designer` into a link that opens that agent, matching web chat mentions.
    var linkAgentMentions: Bool = false

    private var blocks: [SATChatMarkdown.Block] {
        SATChatMarkdown.blocks(from: markdown, style: style, alreadyPrepared: alreadyPrepared)
    }

    private var bodyFont: Font {
        dynamicTypeSize.isAccessibilitySize ? .satHeadline : .satBody
    }

    var body: some View {
        VStack(alignment: style == .user ? .trailing : .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block {
                case .heading(let title, let level):
                    Text(title)
                        .font(headingFont(level: level))
                        .foregroundStyle(style == .user ? Color.white : theme.palette.text)
                        .multilineTextAlignment(style == .user ? .trailing : .leading)
                        .frame(maxWidth: .infinity, alignment: style == .user ? .trailing : .leading)
                        .accessibilityAddTraits(.isHeader)
                case .paragraph(let text):
                    Text(
                        SATChatMarkdown.attributedString(
                            from: text,
                            style: style,
                            palette: theme.palette,
                            alreadyPrepared: true,
                            linkAgentMentions: linkAgentMentions
                        )
                    )
                    .font(bodyFont)
                    .textSelection(.enabled)
                    .multilineTextAlignment(style == .user ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: style == .user ? .trailing : .leading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.openURL, OpenURLAction { url in
            if linkAgentMentions {
                SATChatLinks.present(url)
            } else if SATChatLinks.isExternal(url) {
                SATChatLinks.present(url)
            }
            return .handled
        })
    }

    private func headingFont(level: Int) -> Font {
        switch level {
        case 1: .satTitle3.weight(.semibold)
        case 2: .satHeadline.weight(.semibold)
        default: .satSubheadline.weight(.semibold)
        }
    }
}

/// Inline `@agent` mentions in chat copy. Same rule as web `chatComposerChips`: whitespace before `@`, not an email.
enum SATChatMentions {
    private static let codePattern = try! NSRegularExpression(pattern: #"(```[\s\S]*?```|`[^`\n]*`)"#)
    private static let mentionPattern = try! NSRegularExpression(
        pattern: #"(^|[\s])@([A-Za-z][A-Za-z0-9-]*)"#,
        options: []
    )

    static func linkify(_ markdown: String) -> String {
        guard markdown.contains("@") else { return markdown }
        let source = markdown as NSString
        let full = NSRange(location: 0, length: source.length)
        let codeRanges = codePattern.matches(in: markdown, range: full).map(\.range)
        var cursor = 0
        var result = ""
        for range in codeRanges {
            if range.location > cursor {
                let plain = source.substring(with: NSRange(location: cursor, length: range.location - cursor))
                result += linkifyPlain(plain)
            }
            result += source.substring(with: range)
            cursor = range.location + range.length
        }
        if cursor < source.length {
            result += linkifyPlain(source.substring(from: cursor))
        }
        return result
    }

    static func agentID(from url: URL) -> String? {
        guard url.scheme == "sat-agent" else { return nil }
        let id = (url.host ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !id.isEmpty, id != "all" else { return nil }
        return id
    }

    private static func linkifyPlain(_ text: String) -> String {
        let source = text as NSString
        let matches = mentionPattern.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let full = match.range
            let end = full.location + full.length
            let lead = source.substring(with: match.range(at: 1))
            let rawID = source.substring(with: match.range(at: 2))
            let id = rawID.lowercased()
            guard !id.isEmpty, id != "all" else { continue }
            if full.location > cursor {
                result += source.substring(with: NSRange(location: cursor, length: full.location - cursor))
            }
            result += "\(lead)[@\(rawID)](sat-agent://\(id))"
            cursor = end
        }
        if cursor < source.length {
            result += source.substring(from: cursor)
        }
        return result
    }
}

/// A workspace path cited in chat, not a web URL. Opening it with the system crashes navigation.
enum SATWorkspaceFileLink: Equatable {
    struct Target: Equatable {
        let agentId: String
        let relativePath: String
    }

    static func parse(_ url: URL) -> Target? {
        if let scheme = url.scheme?.lowercased(), scheme == "mailto" || scheme == "tel" || scheme == "sat-agent" {
            return nil
        }
        var raw = url.path
        if raw.isEmpty { raw = url.absoluteString }
        raw = raw.removingPercentEncoding ?? raw
        if let query = raw.firstIndex(of: "?") { raw = String(raw[..<query]) }
        raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        raw = raw.replacingOccurrences(of: ".team-runtime/workspace/", with: "", options: .caseInsensitive)
        raw = raw.replacingOccurrences(of: ".openclaw/workspace/", with: "", options: .caseInsensitive)
        raw = raw.replacingOccurrences(of: ".team-runtime/", with: "", options: .caseInsensitive)
        raw = raw.replacingOccurrences(of: ".openclaw/", with: "", options: .caseInsensitive)
        while raw.hasPrefix("workspace/") {
            raw = String(raw.dropFirst("workspace/".count))
        }
        let parts = raw.split(separator: "/").map(String.init)
        guard let agentsIndex = parts.firstIndex(of: "agents"), agentsIndex + 2 < parts.count else { return nil }
        let agentId = parts[agentsIndex + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        let relativePath = parts[(agentsIndex + 2)...].joined(separator: "/")
        guard !agentId.isEmpty, !relativePath.isEmpty else { return nil }
        return Target(agentId: agentId, relativePath: relativePath)
    }
}

enum SATChatLinks {
    static func isExternal(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel"
    }

    /// Open a chat link without SwiftUI's default handler. That handler pushes the URL onto the
    /// typed `[ChatThreadTarget]` stack and crashes with `comparisonTypeMismatch`.
    static func present(_ url: URL) {
        if let agentID = SATChatMentions.agentID(from: url) {
            SATAppNavigation.openMentionedAgent(id: agentID)
            return
        }
        if let file = SATWorkspaceFileLink.parse(url) {
            SATAppNavigation.openAgentWorkspaceFile(agentId: file.agentId, relativePath: file.relativePath)
            return
        }
        guard isExternal(url) else { return }
        DispatchQueue.main.async {
            UIApplication.shared.open(url)
        }
    }
}
