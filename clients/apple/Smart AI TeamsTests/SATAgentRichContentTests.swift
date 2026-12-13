import XCTest
@testable import Smart_AI_Teams

final class SATAgentRichContentTests: XCTestCase {
    func testExtractsActionPlanAndStripsJsonBlock() {
        let sample = """
        Absolutely — I'll kick this off now as cmo.Executive summaryWe'll run this sprint.
        ACTIONS_JSON_START {"version":1,"creates":[{"title":"Define ICP","priority":"p1","assigneeIds":["offer-strategist"]}],"wakeAgents":[{"agentId":"cmo","message":"Go"}]} ACTIONS_JSON_END
        BlockersNone right now.
        ACTION_PLAN_APPLIED updates=0 comments=0 creates=1 wakeAgents=1 meetingReplies=0 crons=0 sharingGrants=0 sharingRevokes=0 artifacts=0 workflows=0
        """

        let parsed = SATAgentRichContent.parse(sample)

        XCTAssertNotNil(parsed.actionPlan)
        XCTAssertEqual(parsed.actionPlan?.creates?.count, 1)
        XCTAssertEqual(parsed.actionPlan?.wakeAgents?.first?.agentId, "cmo")
        XCTAssertNotNil(parsed.appliedCounts)
        XCTAssertFalse(parsed.cleanMarkdown.contains("ACTIONS_JSON_START"))
        XCTAssertFalse(parsed.cleanMarkdown.contains("ACTION_PLAN_APPLIED"))
        XCTAssertTrue(parsed.cleanMarkdown.contains("Executive summary"))
    }

    func testInjectSectionBreaksForJammedHeaders() {
        let input = "as cmo.Executive summaryWe'll run this.ActionsBuilt the plan.BlockersNone."
        let prepared = SATAgentRichContent.prepareChatMarkdown(input)
        XCTAssertTrue(prepared.contains("## Executive summary"))
        XCTAssertTrue(prepared.contains("## Actions"))
        XCTAssertTrue(prepared.contains("## Blockers"))
    }

    func testInjectSectionBreaksForLineStartJammedHeaders() {
        let input = "Done.\nBlockersNone right now.\nOptional next moveSend a follow-up."
        let prepared = SATAgentRichContent.prepareChatMarkdown(input)

        XCTAssertTrue(prepared.contains("## Blockers\n\nNone right now."))
        XCTAssertTrue(prepared.contains("## Optional next move\n\nSend a follow-up."))
    }

    func testNormalizeLineBreaksUsesParagraphSpacing() {
        let normalized = SATAgentRichContent.normalizeLineBreaks("Line one\nLine two\n\nNew paragraph")
        XCTAssertTrue(normalized.contains("Line one  \nLine two"))
        XCTAssertTrue(normalized.contains("\n\nNew paragraph"))
    }

    func testExtractInteractiveQuestions() {
        let sample = """
        Pick one:
        SAT_INTERACTIVE_QUESTIONS_START {"version":1,"questions":[{"id":"q1","prompt":"Choose","mode":"single","options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]}]} SAT_INTERACTIVE_QUESTIONS_END
        """
        let parsed = SATAgentRichContent.parse(sample)
        XCTAssertNotNil(parsed.interactiveQuestions)
        XCTAssertEqual(parsed.interactiveQuestions?.questions.count, 1)
        XCTAssertFalse(parsed.cleanMarkdown.contains("SAT_INTERACTIVE_QUESTIONS_START"))
    }

    func testRendersChatTaskListInsteadOfRawJson() {
        let sample = """
        Inbox pass is underway.
        ```chat-task-list
        {"version":1,"title":"EA Command Desk & NeuroGym inbox cleanup","items":[{"id":"dashboard","title":"Create private EA dashboard","status":"done"},{"id":"live-refresh","title":"Add secure dashboard refresh path","status":"done"},{"id":"direct-links","title":"Add one-click Gmail conversation links","status":"done"},{"id":"ceo-visibility","title":"Surface and protect CEO-related threads","status":"doing","note":"Dashboard now shows only validated, openable CEO conversation links."},{"id":"safe-noise","title":"Archive verified promotional senders","status":"blocked","note":"23 verified newsletters still require Gmail approval; protected mail remains untouched."}],"continue":false,"blocker":"The remaining safe newsletter batch requires Gmail approval."}
        ```
        """
        let parsed = SATAgentRichContent.parse(sample)
        XCTAssertEqual(parsed.taskList?.title, "EA Command Desk & NeuroGym inbox cleanup")
        XCTAssertEqual(parsed.taskList?.items.count, 5)
        XCTAssertEqual(parsed.taskList?.items[3].status, .doing)
        XCTAssertEqual(parsed.taskList?.completedCount, 3)
        XCTAssertEqual(parsed.taskList?.blocker, "The remaining safe newsletter batch requires Gmail approval.")
        XCTAssertFalse(parsed.cleanMarkdown.contains("\"version\""))
        XCTAssertFalse(parsed.cleanMarkdown.contains("chat-task-list"))
        XCTAssertTrue(parsed.cleanMarkdown.contains("Inbox pass is underway."))

        let raw = """
        {"version":1,"title":"EA Command Desk & NeuroGym inbox cleanup","items":[{"id":"dashboard","title":"Create private EA dashboard","status":"done"},{"id":"safe-noise","title":"Archive verified promotional senders","status":"blocked","note":"23 verified newsletters still require Gmail approval."}],"continue":false,"blocker":"The remaining safe newsletter batch requires Gmail approval."}
        """
        let onlyJson = SATAgentRichContent.parse(raw)
        XCTAssertEqual(onlyJson.cleanMarkdown, "")
        XCTAssertEqual(onlyJson.taskList?.items.count, 2)
        XCTAssertFalse(onlyJson.cleanMarkdown.contains("version"))
    }

    func testStripsBareTrailingTaskListJson() {
        let json = #"{"version":1,"title":"Plan","items":[{"id":"a","title":"Ship","status":"done"}],"continue":false}"#
        let parsed = SATAgentRichContent.parse("QA passed.\n\n\(json)")
        XCTAssertEqual(parsed.taskList?.items.first?.title, "Ship")
        XCTAssertEqual(parsed.cleanMarkdown, "QA passed.")
    }
}
