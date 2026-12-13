import XCTest
@testable import Smart_AI_Teams

final class SATSkillsDisplayBuilderTests: XCTestCase {
    func testBuildCardsIncludesRegisteredPrivateAndUnregistered() {
        let state = SkillsMarketplaceState(
            sourceRepo: nil,
            installed: [
                InstalledMarketplaceSkill(
                    id: "review-code",
                    name: "Review code",
                    path: nil,
                    sourceRepo: "https://github.com/example/skills",
                    rawUrl: nil,
                    installedAt: nil
                ),
            ],
            assignments: [
                SkillAssignment(skillId: "review-code", scope: "mission-control", targetId: nil, assignedAt: nil),
            ]
        )
        let entries = [
            WorkspaceSkillEntry(id: "review-code", name: "Review code", source: "team", agentId: nil),
            WorkspaceSkillEntry(id: "draft-post", name: "Draft post", source: "team", agentId: nil),
            WorkspaceSkillEntry(id: "ops-triage", name: "Ops triage", source: "agent", agentId: "ops"),
        ]

        let cards = SATSkillsDisplayBuilder.buildCards(
            marketplaceState: state,
            workspaceEntries: entries,
            teams: [TeamItem(id: "core", name: "Core", members: [], lead: nil, createdAt: nil, updatedAt: nil)]
        )

        XCTAssertTrue(cards.contains { $0.skillId == "review-code" && $0.variant == SkillCardVariant.registered })
        XCTAssertTrue(cards.contains { $0.skillId == "draft-post" && $0.variant == SkillCardVariant.unregistered })
        XCTAssertTrue(cards.contains { $0.skillId == "ops-triage" && $0.variant == SkillCardVariant.private })
    }

    func testRegisteredSkillUsesWorkspaceScopeLabel() {
        let state = SkillsMarketplaceState(
            sourceRepo: nil,
            installed: [
                InstalledMarketplaceSkill(id: "plan-sprint", name: "Plan sprint", path: nil, sourceRepo: nil, rawUrl: nil, installedAt: nil),
            ],
            assignments: [
                SkillAssignment(skillId: "plan-sprint", scope: "mission-control", targetId: nil, assignedAt: nil),
            ]
        )
        let cards = SATSkillsDisplayBuilder.buildCards(
            marketplaceState: state,
            workspaceEntries: [WorkspaceSkillEntry(id: "plan-sprint", name: "Plan sprint", source: "team", agentId: nil)],
            teams: []
        )

        XCTAssertEqual(cards.first?.scopeLabel, "Workspace")
    }
}
