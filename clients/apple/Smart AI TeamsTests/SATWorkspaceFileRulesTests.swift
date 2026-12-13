import XCTest
@testable import Smart_AI_Teams

final class SATWorkspaceFileRulesTests: XCTestCase {
    func testNormalizeBrowsePathHidesInternalWorkspaceFolder() {
        XCTAssertEqual(SATWorkspaceFileRules.normalizeBrowsePath("workspace"), "")
        XCTAssertEqual(SATWorkspaceFileRules.normalizeBrowsePath("workspace/notes.md"), "notes.md")
        XCTAssertEqual(SATWorkspaceFileRules.normalizeBrowsePath("/workspace/agents/main/SOUL.md/"), "agents/main/SOUL.md")
    }

    func testSnapshotRequestPathTargetsNestedWorkspaceRoot() {
        XCTAssertEqual(SATWorkspaceFileRules.snapshotRequestPath(forBrowsePath: ""), "workspace")
        XCTAssertEqual(SATWorkspaceFileRules.snapshotRequestPath(forBrowsePath: "notes.md"), "workspace/notes.md")
        XCTAssertEqual(
            SATWorkspaceFileRules.snapshotRequestPath(forBrowsePath: "workspace/agents/main/SOUL.md"),
            "workspace/agents/main/SOUL.md"
        )
    }
}
