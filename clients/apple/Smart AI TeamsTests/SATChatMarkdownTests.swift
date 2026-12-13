import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATChatMarkdownTests: XCTestCase {
    private var palette: SATThemePalette {
        SATTheme(colorScheme: .light).palette
    }

    func testParsesInlineMarkdown() async {
        let attributed = SATChatMarkdown.attributedString(
            from: "Use **`sat.js`** for tasks.",
            style: .assistant,
            palette: palette
        )
        let plain = String(attributed.characters)
        XCTAssertTrue(plain.contains("sat.js"))
    }

    func testUserStyleUsesWhiteForeground() async {
        let attributed = SATChatMarkdown.attributedString(
            from: "Hello **team**",
            style: .user,
            palette: palette
        )
        XCTAssertEqual(attributed.runs.first?.foregroundColor, .white)
    }

    func testAgentMentionsBecomeLinks() async {
        let attributed = SATChatMarkdown.attributedString(
            from: "Ask @designer and @dev, not amir@example.com",
            style: .assistant,
            palette: palette,
            linkAgentMentions: true
        )
        // Foundation may also detect ordinary mailto links in the same text.
        let links = attributed.runs.compactMap(\.link)
            .filter { $0.scheme == "sat-agent" }
            .map(\.absoluteString).sorted()
        XCTAssertEqual(links, ["sat-agent://designer", "sat-agent://dev"])
        let plain = String(attributed.characters)
        XCTAssertTrue(plain.contains("@designer"))
        XCTAssertTrue(plain.contains("@dev"))
        XCTAssertTrue(plain.contains("amir@example.com"))
        XCTAssertFalse(plain.contains("sat-agent"))
    }

    func testWorkspaceFileLinkParsesTeamRuntimeSandboxPath() {
        let url = URL(string: "/workspace/.team-runtime/workspace/agents/ios-dev/artifacts/drama-ai-story-production-pipeline.md")!
        let file = SATWorkspaceFileLink.parse(url)
        XCTAssertEqual(file?.agentId, "ios-dev")
        XCTAssertEqual(file?.relativePath, "artifacts/drama-ai-story-production-pipeline.md")
    }

    func testWorkspaceFileLinkParsesDoubledWorkspacePrefix() {
        let url = URL(string: "/workspace/workspace/agents/ebook-writer/artifacts/ai-2026-beyond-ebook/ebook.md")!
        let file = SATWorkspaceFileLink.parse(url)
        XCTAssertEqual(file?.agentId, "ebook-writer")
        XCTAssertEqual(file?.relativePath, "artifacts/ai-2026-beyond-ebook/ebook.md")
        XCTAssertFalse(SATChatLinks.isExternal(url))
    }

    func testWorkspaceFileLinkParsesAbsoluteTenantURL() {
        let url = URL(string: "https://sample.app.smartaiteam.com/workspace/agents/ea/artifacts/note.md")!
        let file = SATWorkspaceFileLink.parse(url)
        XCTAssertEqual(file?.agentId, "ea")
        XCTAssertEqual(file?.relativePath, "artifacts/note.md")
        XCTAssertTrue(SATChatLinks.isExternal(URL(string: "https://example.com/docs")!))
        XCTAssertFalse(SATChatLinks.isExternal(URL(string: "sat-agent://ea")!))
    }

    func testMentionsInsideCodeStayPlain() async {
        let attributed = SATChatMarkdown.attributedString(
            from: "See `@designer` in code",
            style: .assistant,
            palette: palette,
            linkAgentMentions: true
        )
        XCTAssertTrue(attributed.runs.allSatisfy { $0.link == nil })
    }

    func testDisplayLinesPreserveMarkdownHardBreaks() {
        let lines = SATChatMarkdown.displayLines(from: "Line one  \nLine two\nLine three")

        XCTAssertEqual(lines, ["Line one", "Line two", "Line three"])
    }
}
