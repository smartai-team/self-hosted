import XCTest
@testable import Smart_AI_Teams

final class SATChatActivityLabelTests: XCTestCase {
    func testLifecycleAndAgentRunAreHidden() {
        XCTAssertTrue(ChatActivityLabels.isEphemeralClientActivityPhase("lifecycle:start"))
        XCTAssertTrue(ChatActivityLabels.isEphemeralClientActivityPhase("lifecycle:heartbeat"))
        XCTAssertTrue(ChatActivityLabels.isEphemeralClientActivityPhase("agent:run:sat_run_run_59407cc664ff1a0652a8fle"))
        XCTAssertTrue(ChatActivityLabels.isEphemeralClientActivityPhase("agent_run:abc"))
        XCTAssertFalse(ChatActivityLabels.isEphemeralClientActivityPhase("lifecycle:error"))
        let hidden = ChatTraceItem(id: "1", kind: "status", phase: "lifecycle:start", name: nil, detail: nil, label: "Lifecycle Start")
        XCTAssertTrue(ChatActivityLabels.visibleActivityItems([hidden]).isEmpty)
    }

    func testOpeningBookkeepingIsThinking() {
        XCTAssertEqual(title(kind: "status", phase: "client_sent"), "Thinking")
        XCTAssertEqual(title(kind: "status", phase: "gateway_ws_connected"), "Thinking")
        XCTAssertEqual(title(kind: "status", phase: "session_model:chat_fit"), "Thinking")
    }

    func testSkillTaskAndConnectorChipsMatchWeb() {
        XCTAssertEqual(
            ChatActivityLabels.title(for: tool("exec", detail: "sed -n '1,80p' skills/gmail-inbox-triage/SKILL.md")),
            "Reading Skill"
        )
        XCTAssertEqual(
            ChatActivityLabels.title(for: tool("skill_workshop", detail: "skills/gmail-inbox-triage/SKILL.md")),
            "Using skill · Gmail inbox triage"
        )
        XCTAssertEqual(
            ChatActivityLabels.title(for: tool("exec", detail: "sat.js tasks")),
            "Checking the task board"
        )
        XCTAssertEqual(
            ChatActivityLabels.title(for: tool("memory_search", detail: nil)),
            "Searching memory"
        )
        XCTAssertEqual(
            ChatActivityLabels.title(for: tool("exec", detail: "sat.js connectors invoke bitbucket list_repos")),
            "Using Bitbucket"
        )
        XCTAssertEqual(
            ChatActivityLabels.title(for: tool("skill_workshop", detail: "skills/gmail-inbox-triage/SKILL.md\nsat.js tasks")),
            "Using skill · Task board"
        )
        let approval = ChatTraceItem(
            id: "a",
            kind: "status",
            phase: "tool",
            name: nil,
            detail: nil,
            label: "SAT_CONNECTOR_APPROVAL_START"
        )
        XCTAssertFalse(ChatActivityLabels.isVisibleActivityItem(approval))
        XCTAssertFalse(ChatActivityLabels.isVisibleActivityItem(tool("exec", detail: nil)))
    }

    func testUnknownStatusDoesNotDumpTheRunId() {
        XCTAssertEqual(title(kind: "status", phase: "something_unexpected"), "Working")
    }

    private func tool(_ name: String, detail: String?) -> ChatTraceItem {
        ChatTraceItem(id: "t", kind: "tool", phase: "tool", name: name, detail: detail)
    }

    private func title(kind: String, phase: String, label: String? = nil) -> String {
        ChatActivityLabels.title(for: ChatTraceItem(
            id: "1",
            kind: kind,
            phase: phase,
            name: nil,
            detail: nil,
            label: label
        ))
    }
}
