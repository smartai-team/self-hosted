import XCTest
@testable import Smart_AI_Teams

final class DashboardLogicTests: XCTestCase {
    func testTheaterAgentsUsesAgentDisplayNames() {
        let agents = [
            AgentSummary(id: "main", name: "Jordan", emoji: nil, role: "Coordinator", disabled: false, connected: true),
            AgentSummary(id: "researcher", name: "Scout", emoji: nil, role: "Analyst", disabled: false, connected: true),
            AgentSummary(id: "operator", name: "Builder", emoji: nil, role: "Operator", disabled: false, connected: true),
        ]

        let theater = DashboardLogic.theaterAgents(
            liveAgents: agents,
            workstream: nil,
            activeAgentId: "main"
        )

        XCTAssertEqual(theater.map(\.role), ["Jordan", "Scout", "Builder"])
    }

    func testAgentDisplayNameFallsBackToId() {
        let agents = [
            AgentSummary(id: "main", name: "Jordan", emoji: nil, role: nil, disabled: false, connected: true),
        ]

        XCTAssertEqual(DashboardLogic.agentDisplayName(for: "researcher", in: agents), "researcher")
    }
}
