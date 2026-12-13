import XCTest
@testable import Smart_AI_Teams

final class SATComposerCommandsTests: XCTestCase {
    func testBuildSkillCommandTokenNormalizesLabel() {
        XCTAssertEqual(SATComposerCommands.buildSkillCommandToken("/Weekly Planning"), "weekly-planning")
        XCTAssertEqual(SATComposerCommands.buildSkillCommandToken("  create task  "), "create-task")
    }

    func testFindCommandAtCaretPrefersLongestTrigger() {
        let draft = "Use //mobile"
        let match = SATComposerCommands.findCommandAtCaret(draft: draft, caret: draft.count)
        XCTAssertEqual(match?.kind, .project)
        XCTAssertEqual(match?.query, "mobile")
    }

    func testFindCommandAtCaretDetectsAgentMention() {
        let draft = "Hey @res"
        let match = SATComposerCommands.findCommandAtCaret(draft: draft, caret: draft.count)
        XCTAssertEqual(match?.kind, .agent)
        XCTAssertEqual(match?.query, "res")
    }

    func testFindCommandAtCaretDetectsSlashSkill() {
        let draft = "Run /create"
        let match = SATComposerCommands.findCommandAtCaret(draft: draft, caret: draft.count)
        XCTAssertEqual(match?.kind, .skill)
        XCTAssertEqual(match?.query, "create")
    }

    func testCandidatesFilterByPrefixAndMeta() {
        let projects = [
            ProjectItem(id: "mobile-app", name: "Mobile app", color: nil, prompt: nil, description: nil, teamIds: ["team-a"], updatedAt: nil),
        ]
        let teams = [TeamItem(id: "team-a", name: "Core", members: [], lead: nil, createdAt: nil, updatedAt: nil)]
        let candidates = SATComposerCommands.candidates(
            mode: .project,
            query: "mob",
            agentIds: [],
            projects: projects,
            teams: teams,
            scopedAgentIds: [],
            skillsByAgent: [:]
        )
        XCTAssertEqual(candidates.first?.token, "mobile-app")
        XCTAssertTrue(candidates.first?.meta?.contains("Mobile app") == true)
    }

    func testInsertCommandReplacesActiveToken() {
        let draft = "Please @res help"
        let option = SATComposerCommandOption(key: "agent:research", kind: .agent, token: "research", meta: nil)
        let inserted = SATComposerCommands.insertCommand(
            draft: draft,
            option: option,
            start: 7,
            query: "res",
            caret: draft.count
        )
        XCTAssertEqual(inserted.text, "Please @research help")
        XCTAssertEqual(inserted.caret, "Please @research ".count)
    }

    func testSkillOptionsIncludeBuiltinsAndAssignedSkills() {
        let options = SATComposerCommands.skillOptions(
            scopedAgentIds: ["main"],
            skillsByAgent: ["main": ["Weekly Planning", "goal"]]
        )
        XCTAssertTrue(options.contains { $0.token == "goal" })
        XCTAssertTrue(options.contains { $0.token == "create-task" })
        XCTAssertTrue(options.contains { $0.token == "weekly-planning" })
        XCTAssertEqual(options.filter { $0.token == "goal" }.count, 1)
    }

    func testInsertionAtCaretKeepsFollowingTextAndOneSeparator() {
        let draft = "👋 @res help"
        let option = SATComposerCommandOption(key: "agent:research", kind: .agent, token: "research", meta: nil)
        let inserted = SATComposerCommands.insertCommand(
            draft: draft,
            option: option,
            start: "👋 ".count,
            query: "res",
            caret: "👋 @res".count
        )
        XCTAssertEqual(inserted.text, "👋 @research help")
        XCTAssertEqual(inserted.caret, "👋 @research ".count)
    }
}
