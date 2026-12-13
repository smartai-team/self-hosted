import XCTest
@testable import Smart_AI_Teams

final class SATChatMediaTests: XCTestCase {
    func testExtractsInlineMediaPath() {
        let sample = """
        Here is your video media:/workspace/.openclaw/media/tool-video-generation/eli-postgrad-bedroom-office-talking-head-no-captions-hook---cb415382-2fc2-4f23-8eaa-ecbd69e880ee.mp4
        """
        let (clean, media) = SATChatMedia.extractMediaArtifacts(from: sample)
        XCTAssertEqual(media.count, 1)
        XCTAssertTrue(media[0].hasSuffix(".mp4"))
        XCTAssertFalse(clean.lowercased().contains("media:"))
    }

    func testExtractsLineBasedMediaPath() {
        let sample = "Yep — resharing:\n\nMEDIA:/workspace/.openclaw/media/tool-video-generation/test.mp4\n"
        let (clean, media) = SATChatMedia.extractMediaArtifacts(from: sample)
        XCTAssertEqual(media.count, 1)
        XCTAssertTrue(media[0].contains("test.mp4"))
        XCTAssertFalse(clean.contains("MEDIA:"))
    }

    func testResolveFetchPathRewritesTeamRuntime() {
        let resolved = SATChatMedia.resolveFetchPath("/workspace/.team-runtime/media/a.mp4")
        XCTAssertTrue(resolved.contains(".openclaw"))
    }

    func testMediaURLBuildsOpenclawProxy() throws {
        let base = URL(string: "https://tenant.example.com")!
        let url = try XCTUnwrap(SATChatMedia.mediaURL(
            tenantBase: base,
            displayPath: "/workspace/.openclaw/media/a.mp4"
        ))
        XCTAssertEqual(url.host, "tenant.example.com")
        XCTAssertEqual(url.path, "/api/openclaw/media")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(
            components.queryItems?.first(where: { $0.name == "path" })?.value,
            "MEDIA:/workspace/.openclaw/media/a.mp4"
        )
    }
}
