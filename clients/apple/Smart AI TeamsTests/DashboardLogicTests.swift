import XCTest
@testable import Smart_AI_Teams

final class DashboardLogicTests: XCTestCase {
    func testSavedRosterIsCompleteAndHasNoPlaceholderAgents() {
        let agents = (0..<22).map { AgentSummary(id: "agent-\($0)", disabled: $0 == 21, connected: false) }
        XCTAssertEqual(DashboardLogic.theaterAgents(liveAgents: agents, workstream: nil, activeAgentId: "main").count, 21)
        XCTAssertTrue(DashboardLogic.theaterAgents(liveAgents: [], workstream: nil, activeAgentId: "main").isEmpty)
    }

    func testWeeklyCompletionsPreferStatusHistory() throws {
        let now = try XCTUnwrap(SATDateFormat.parseISO("2026-12-13T12:00:00Z"))
        let tasks = [
            TaskItem(id: "1", title: "Edited", status: "done", updatedAt: "2026-12-12T12:00:00Z",
                history: [.init(createdAt: "2026-12-06T12:00:00Z", changes: [.init(field: "status", to: ["done"])])]),
            TaskItem(id: "2", title: "Legacy", status: "done", updatedAt: "2026-12-12T12:00:00Z"),
            TaskItem(id: "3", title: "Missing", status: "done"),
            TaskItem(id: "4", title: "Open", status: "blocked")
        ]
        let result = DashboardLogic.weeklyCompletions(tasks, now: now)
        XCTAssertEqual(result.current, 1)
        XCTAssertEqual(result.previous, 1)
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.estimated, 1)
    }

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
