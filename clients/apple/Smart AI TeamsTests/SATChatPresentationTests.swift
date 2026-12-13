import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATChatPresentationTests: XCTestCase {
    func testCollectsPublishedArtifactsFromReceiptDetail() throws {
        let json = """
        {
          "id": "trace-1",
          "kind": "status",
          "phase": "action_plan_receipt",
          "detail": {
            "items": [
              {
                "artifactId": "art-1",
                "title": "Launch brief",
                "kind": "document",
                "path": "/artifacts/art-1"
              }
            ]
          }
        }
        """.data(using: .utf8)!
        let item = try JSONDecoder.api.decode(ChatTraceItem.self, from: json)
        let artifacts = SATChatArtifacts.collect(segments: [], traces: [item])
        XCTAssertEqual(artifacts.map(\.id), ["art-1"])
        XCTAssertEqual(artifacts.first?.title, "Launch brief")
        XCTAssertEqual(artifacts.first?.kindLabel, "document")
        let url = SATChatArtifacts.openURL(
            for: artifacts[0],
            tenantBase: URL(string: "https://tenant.example")
        )
        XCTAssertEqual(url?.absoluteString, "https://tenant.example/artifacts/art-1")
    }

    func testExtractsAndStripsConnectorApprovals() {
        let raw = """
        Draft is ready.
        SAT_CONNECTOR_APPROVAL_START
        {"id":"ap-1","connectorId":"gmail","connectorTitle":"Gmail","actionTitle":"Send","summary":"send the note","headline":"Send the note.","canAlwaysAllow":true,"status":"pending"}
        SAT_CONNECTOR_APPROVAL_END
        """
        let parsed = SATChatApprovals.extract(from: raw)
        XCTAssertEqual(parsed.approvals.count, 1)
        XCTAssertEqual(parsed.approvals[0].cardTitle, "Send the note")
        XCTAssertTrue(parsed.approvals[0].canAlwaysAllow)
        XCTAssertTrue(parsed.approvals[0].isOpen)
        XCTAssertFalse(parsed.cleanText.contains("SAT_CONNECTOR_APPROVAL"))
        XCTAssertTrue(parsed.cleanText.contains("Draft is ready."))
        XCTAssertTrue(SATChatApprovals.isReply("Approved: ran Send the note."))
        XCTAssertFalse(SATChatApprovals.isReply("Please send the note"))
        let continued = SATChatApprovals.continueMessage(
            decision: .allow,
            results: [(headline: "Send the note.", ok: true, error: nil)]
        )
        XCTAssertTrue(continued.hasPrefix("Approved: ran Send the note"))
        XCTAssertTrue(SATChatApprovals.isReply(continued))
    }

    func testFoldsApprovalContinuationIntoTheSameTurn() {
        let asked = """
        SAT_CONNECTOR_APPROVAL_START
        {"id":"ap-1","connectorTitle":"Gmail","actionTitle":"Send","headline":"Send the note."}
        SAT_CONNECTOR_APPROVAL_END
        """
        let turns = [
            SATThreadTurn(id: "a1", role: "assistant", text: asked, author: "main", runtimeTrace: [], runSegments: []),
            SATThreadTurn(id: "u1", role: "user", text: "Approved: ran Send the note.", author: nil, runtimeTrace: [], runSegments: []),
            SATThreadTurn(id: "a2", role: "assistant", text: "Sent. Next I’ll draft the follow-up.", author: "@main", runtimeTrace: [], runSegments: []),
        ]
        let folded = SATChatContinuations.fold(turns)
        XCTAssertEqual(folded.count, 1)
        XCTAssertEqual(folded[0].id, "a1")
        XCTAssertTrue(folded[0].text.contains("Sent. Next I’ll draft the follow-up."))
        XCTAssertTrue(folded[0].runSegments.contains { segment in
            if case .activity(_, let items) = segment {
                return items.contains { $0.label == "Allowed" }
            }
            return false
        })
    }

    func testStatusChipMarksPreferConnectorSkillAndProduct() {
        let connector = ChatTraceItem(
            id: "1",
            kind: "tool",
            phase: "tool",
            name: "gmail.send",
            detail: "connector_invoke gmail.send",
            label: "Sending with Gmail"
        )
        XCTAssertEqual(SATActivityChips.marks(for: connector), [.connector("gmail")])

        let skill = ChatTraceItem(
            id: "2",
            kind: "status",
            phase: "tool",
            name: nil,
            detail: nil,
            label: "Using skill launch-brief"
        )
        XCTAssertEqual(SATActivityChips.marks(for: skill), [.skill])

        let board = ChatTraceItem(
            id: "3",
            kind: "status",
            phase: "action_plan",
            name: nil,
            detail: nil,
            label: "Applying action plan"
        )
        XCTAssertEqual(SATActivityChips.marks(for: board), [.sat])
    }
}
