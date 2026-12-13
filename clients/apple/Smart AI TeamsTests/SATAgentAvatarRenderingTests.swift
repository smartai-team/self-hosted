import SwiftUI
import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATAgentAvatarRenderingTests: XCTestCase {
    func testEveryCharacterRendersAtChatAndAgentListSizes() throws {
        var heroImages = Set<Data>()
        for character in SATProfileIcon.AgentCharacter.allCases {
            for size in [SATAgentAvatarSize.xs, .small, .medium, .large, .hero] {
                let agent = AgentSummary(id: "render-character", iconId: "\(character.rawValue)--65a8f3", iconColorId: "pearl")
                let renderer = ImageRenderer(content: SATAgentAvatar(agent: agent, size: size))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.uiImage, character.rawValue)
                XCTAssertEqual(image.size.width, size.dimension)
                XCTAssertEqual(image.size.height, size.dimension)
                if size == .hero {
                    heroImages.insert(try XCTUnwrap(image.pngData()))
                }
            }
        }
        // A fallback initial or a generic robot would collapse these to the same drawing.
        XCTAssertEqual(heroImages.count, SATProfileIcon.AgentCharacter.allCases.count)
    }

    func testBodyAndBackgroundSelectionsBothChangeTheRenderedBubble() throws {
        func render(body: String, background: String) throws -> Data {
            let agent = AgentSummary(id: "render-cat", iconId: "cat--\(body)", iconColorId: background)
            let renderer = ImageRenderer(content: SATAgentAvatar(agent: agent, size: .hero))
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        let orangeOnWhite = try render(body: "ff984d", background: "pearl")
        XCTAssertNotEqual(orangeOnWhite, try render(body: "65a8f3", background: "pearl"))
        XCTAssertNotEqual(orangeOnWhite, try render(body: "ff984d", background: "charcoal"))
    }

    func testCompanionCurvesAndBadgePathsSupportQuadraticHorizontalAndVerticalCommands() {
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let path = SATSVGPath.path("M10 10 H30 V30 Q40 30 40 40 L10 40Z", viewBox: frame, in: frame)
        XCTAssertEqual(path.boundingRect, CGRect(x: 10, y: 10, width: 30, height: 30))
        XCTAssertTrue(path.contains(CGPoint(x: 20, y: 20)))
        XCTAssertFalse(path.contains(CGPoint(x: 5, y: 5)))
    }
}
