import XCTest
@testable import Smart_AI_Teams

final class SATSkillImportTests: XCTestCase {
    func testInfersSkillIdFromFilename() {
        let draft = SATSkillImport.makeDraft(
            content: "# Weekly planning\n\nDo the thing.",
            suggestedFilename: "weekly-planning/SKILL.md"
        )
        XCTAssertEqual(draft.suggestedSkillId, "weekly-planning")
        XCTAssertEqual(draft.suggestedName, "Weekly planning")
    }

    func testInfersSkillIdFromHeadingWhenFilenameMissing() {
        let draft = SATSkillImport.makeDraft(
            content: "# Research Web\n\nSteps here.",
            suggestedFilename: nil
        )
        XCTAssertEqual(draft.suggestedSkillId, "research-web")
    }

    func testBareSkillFileUsesItsHeading() {
        let draft = SATSkillImport.makeDraft(content: "# Weekly planning\n", suggestedFilename: "SKILL.md")
        XCTAssertEqual(draft.suggestedSkillId, "weekly-planning")
    }

    func testNestedSkillFileUsesOnlyItsParentFolder() {
        let draft = SATSkillImport.makeDraft(content: "# Weekly planning\n", suggestedFilename: "/imports/weekly-planning/SKILL.md")
        XCTAssertEqual(draft.suggestedSkillId, "weekly-planning")
    }

    func testNamedFileUsesOnlyItsFilename() {
        let draft = SATSkillImport.makeDraft(content: "# Weekly planning\n", suggestedFilename: "/imports/weekly-planning.md")
        XCTAssertEqual(draft.suggestedSkillId, "weekly-planning")
    }
}
