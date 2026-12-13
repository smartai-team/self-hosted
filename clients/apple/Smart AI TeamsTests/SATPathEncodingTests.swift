import XCTest
@testable import Smart_AI_Teams

final class SATPathEncodingTests: XCTestCase {
    func testEncodesSlashInPathComponent() {
        XCTAssertEqual(SATPathEncoding.encodePathComponent("agent/id"), "agent%2Fid")
    }

    func testLeavesSimpleIdsUntouched() {
        XCTAssertEqual(SATPathEncoding.encodePathComponent("main"), "main")
    }

    func testTreatsPercentEscapesAsLiteralComponentText() {
        XCTAssertEqual(SATPathEncoding.encodePathComponent("a%2Fb"), "a%252Fb")
    }
}
