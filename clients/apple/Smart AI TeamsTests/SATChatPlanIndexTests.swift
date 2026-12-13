import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATChatPlanIndexTests: XCTestCase {
    private let plan = #"ACTIONS_JSON_START {"version":1,"creates":[{"title":"Ship","priority":"p1"}]} ACTIONS_JSON_END"#
    private let taskList = #"""
    ```chat-task-list
    {"version":1,"title":"Current plan","items":[{"id":"a","title":"Ship","status":"done"}],"continue":false}
    ```
    """#

    func testUnchangedHistoryIsNotReparsedAndDuplicatePlansAreCollapsed() {
        var index = SATChatPlanIndex()
        let sources = [
            SATChatPlanIndex.Source(id: "first", author: "main", texts: [plan, plan]),
            SATChatPlanIndex.Source(id: "second", author: "ops", texts: [plan, taskList])
        ]
        var calls = 0
        let parse: (String) -> ParsedAgentMessage = { text in
            calls += 1
            return SATAgentRichContent.parse(text, includePartialArtifacts: false)
        }
        index.update(sources, parse: parse)
        XCTAssertEqual(calls, 4)
        XCTAssertEqual(index.recordedActionPlans.count, 1)
        XCTAssertEqual(index.recordedActionPlans.first?.author, "main")
        XCTAssertEqual(index.latestAgentPlan?.title, "Current plan")
        for _ in 0..<50 { index.update(sources, parse: parse) }
        XCTAssertEqual(calls, 4, "Typing and unchanged history must not reparse saved messages")
    }

    func testSameIDStreamingChangesAndDeletionInvalidateMetadata() {
        var index = SATChatPlanIndex()
        var calls = 0
        let parse: (String) -> ParsedAgentMessage = { text in
            calls += 1
            return SATAgentRichContent.parse(text, includePartialArtifacts: false)
        }
        index.update([.init(id: "stream", author: "main", texts: ["Starting…"])], parse: parse)
        index.update([.init(id: "stream", author: "main", texts: ["Starting…", plan, taskList])], parse: parse)
        XCTAssertEqual(calls, 4)
        XCTAssertEqual(index.recordedActionPlans.count, 1)
        XCTAssertNotNil(index.latestAgentPlan)
        index.update([.init(id: "replacement", author: "ops", texts: ["Fresh thread"])], parse: parse)
        XCTAssertEqual(index.cachedMessageCount, 1, "Removed history must be evicted")
        XCTAssertNil(index.latestAgentPlan)
        XCTAssertTrue(index.recordedActionPlans.isEmpty)
        index.update([], parse: parse)
        XCTAssertEqual(index.cachedMessageCount, 0)
    }

    func testLatestPlanFollowsMessageAndSegmentOrder() {
        var index = SATChatPlanIndex()
        let newer = taskList.replacingOccurrences(of: "Current plan", with: "Newer plan")
        index.update([.init(id: "one", author: nil, texts: [taskList, newer])])
        XCTAssertEqual(index.latestAgentPlan?.title, "Newer plan")
        index.update([.init(id: "one", author: nil, texts: [newer, taskList])])
        XCTAssertEqual(index.latestAgentPlan?.title, "Current plan")
    }
}
