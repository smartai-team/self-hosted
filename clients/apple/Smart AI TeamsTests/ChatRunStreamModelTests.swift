import XCTest
@testable import Smart_AI_Teams

@MainActor
final class ChatRunStreamModelTests: XCTestCase {
    func testStreamedTextSeparatesTextSegmentsSplitByActivity() async {
        let model = ChatRunStreamModel()

        model.apply(ChatRunEvent(kind: "text_delta", delta: "First paragraph."))
        model.apply(ChatRunEvent(kind: "tool", phase: "tool", name: "workspace"))
        model.apply(ChatRunEvent(kind: "text_delta", delta: "Second paragraph."))
        model.apply(ChatRunEvent(kind: "done", ok: true))

        XCTAssertEqual(model.streamedText, "First paragraph.\n\nSecond paragraph.")
        XCTAssertEqual(model.segments.count, 3)
        guard case .text(_, "First paragraph.") = model.segments.first,
              case .activity = model.segments.dropFirst().first,
              case .text(_, "Second paragraph.") = model.segments.last else {
            return XCTFail("Text and tool activity must retain their arrival order")
        }
    }

    func testStreamedTextKeepsAdjacentDeltasTogether() async {
        let model = ChatRunStreamModel()

        model.apply(ChatRunEvent(kind: "text_delta", delta: "Hello"))
        model.apply(ChatRunEvent(kind: "text_delta", delta: " world"))
        model.apply(ChatRunEvent(kind: "done", ok: true))

        XCTAssertEqual(model.streamedText, "Hello world")
    }

    func testTerminalFailureSurvivesDoneUntilNextTurn() {
        let model = ChatRunStreamModel()
        model.apply(ChatRunEvent(kind: "error", code: "CHAT_SESSION_ARCHIVED"))
        model.apply(ChatRunEvent(kind: "done", ok: false))
        XCTAssertEqual(model.terminalFailure, "This chat is archived.")
        model.reset()
        XCTAssertNil(model.terminalFailure)
        model.apply(ChatRunEvent(kind: "done", ok: false))
        XCTAssertNotNil(model.terminalFailure)
    }

    func testPollRequiresTerminalEvidenceFromTheAcceptedRun() throws {
        func poll(_ json: String) throws -> ChatRunPollResponse {
            try JSONDecoder().decode(ChatRunPollResponse.self, from: Data(json.utf8))
        }
        XCTAssertNil(try poll(#"{"ok":true,"runId":"r","status":"running","events":[]}"#).terminalEvent)
        XCTAssertEqual(try poll(#"{"ok":true,"runId":"r","done":true,"status":"error","events":[]}"#).terminalEvent?.ok, false)
        XCTAssertEqual(try poll(#"{"ok":true,"runId":"r","done":true,"status":"done"}"#).terminalEvent?.ok, true)
    }

    func testOnlyAnAgentsOwnResetDirectChatNeedsAnArchiveProbe() throws {
        func chat(_ key: String, mode: String = "agent_main", channel: String? = nil) throws -> ChatSession {
            var row = ["id":"abc","agentId":"main","sessionKey":"agent:main:main","mode":mode,"runtimeSessionKey":key]
            row["channelId"] = channel
            return try JSONDecoder().decode(ChatSession.self, from: JSONEncoder().encode(row))
        }
        let reset = "agent:main:main:reset:fixture:key"
        var rotated = try chat(reset)
        XCTAssertTrue(rotated.isResetDirectChat)
        XCTAssertFalse(rotated.needsResetStatus(after: reset))
        rotated.runtimeSessionKey = reset + "2"
        XCTAssertTrue(rotated.needsResetStatus(after: reset))
        XCTAssertFalse(try chat("agent:main:main").isResetDirectChat)
        XCTAssertFalse(try chat("agent:other:main:reset:fixture:key").isResetDirectChat)
        XCTAssertFalse(try chat(reset, mode: "custom").isResetDirectChat)
        XCTAssertFalse(try chat(reset, channel: "channel").isResetDirectChat)
    }

    func testArchiveMarkerIsBoundToTheCurrentDirectSession() throws {
        let data = Data(#"{"id":"abc","agentId":"main","runtimeSessionKey":"agent:main:abc","runtimeArchivedSessionKey":"agent:main:abc"}"#.utf8)
        var session = try JSONDecoder().decode(ChatSession.self, from: data)
        XCTAssertEqual(session.archivedRuntimeKey, "agent:main:abc")
        session.runtimeSessionKey = "agent:main:new"
        XCTAssertNil(session.archivedRuntimeKey)
    }

    func testThinkingPreservesBufferedTextOrder() async {
        let model = ChatRunStreamModel()
        model.apply(ChatRunEvent(kind: "text_delta", delta: "First paragraph."))
        model.apply(ChatRunEvent(kind: "thinking_delta", delta: "Considering the result"))
        model.apply(ChatRunEvent(kind: "text_delta", delta: "Second paragraph."))
        model.apply(ChatRunEvent(kind: "done", ok: true))

        XCTAssertEqual(model.streamedText, "First paragraph.\n\nSecond paragraph.")
        XCTAssertEqual(model.segments.count, 3)
        guard case .text(_, "First paragraph.") = model.segments.first,
              case .thinking = model.segments.dropFirst().first,
              case .text(_, "Second paragraph.") = model.segments.last else {
            return XCTFail("Thinking must stay between the surrounding text segments")
        }
    }

    func testHiddenStatusDoesNotSplitAParagraph() async {
        let model = ChatRunStreamModel()
        model.apply(ChatRunEvent(kind: "text_delta", delta: "Hello"))
        model.apply(ChatRunEvent(kind: "status", phase: "saving"))
        model.apply(ChatRunEvent(kind: "text_delta", delta: " world"))
        model.apply(ChatRunEvent(kind: "done", ok: true))

        XCTAssertEqual(model.streamedText, "Hello world")
        XCTAssertEqual(model.segments.count, 1)
    }
}
