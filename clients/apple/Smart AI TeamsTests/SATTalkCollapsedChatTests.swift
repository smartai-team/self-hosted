import SwiftUI
import XCTest
import Vision
@testable import Smart_AI_Teams

@MainActor
final class SATTalkCollapsedChatTests: XCTestCase {
    func testEmptyComposerUsesVoiceAndDraftOrAttachmentUsesSend() {
        XCTAssertEqual(SATComposerPrimaryAction.resolve(text: "", hasUploads: false, voiceAvailable: true, busy: false), .voice)
        XCTAssertEqual(SATComposerPrimaryAction.resolve(text: " \n", hasUploads: false, voiceAvailable: true, busy: false), .voice)
        XCTAssertEqual(SATComposerPrimaryAction.resolve(text: "Hello", hasUploads: false, voiceAvailable: true, busy: false), .send)
        XCTAssertEqual(SATComposerPrimaryAction.resolve(text: "", hasUploads: true, voiceAvailable: true, busy: false), .send)
        XCTAssertEqual(SATComposerPrimaryAction.resolve(text: "", hasUploads: false, voiceAvailable: false, busy: false), .send)
        XCTAssertEqual(SATComposerPrimaryAction.resolve(text: "Hi", hasUploads: false, voiceAvailable: true, busy: true), .queuedSend)
    }

    func testExpandedViewDismissalAndReappearanceDoNotEndOrRestartCall() async throws {
        let controller = fixture()
        controller.startIfNeeded()
        // Busy CI can schedule the preview task late. Wait for its actual ready
        // event, with a hard deadline, instead of assuming 600 ms is sufficient.
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while controller.connectedAt == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let connected = try XCTUnwrap(controller.connectedAt)
        controller.toggleMute()
        for _ in 0..<2 {
            let presentation = SATTalkCallPresentation()
            let host = UIHostingController(rootView: SATTalkCallView(controller: controller, continueInText: {}, presentation: presentation))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.rootViewController = host; window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(controller.phase, .listening, "Call active before explicit collapse")
            presentation.collapse {} // Same action as the real Collapse button.
            XCTAssertFalse(presentation.shouldEndOnDisappear)
            window.isHidden = true; window.rootViewController = nil
            try await Task.sleep(for: .milliseconds(80))
            XCTAssertEqual(controller.connectedAt, connected)
            XCTAssertEqual(controller.phase, .listening)
            XCTAssertTrue(controller.isMuted)
        }
        controller.startIfNeeded() // SwiftUI .task may re-enter; it is presentation, not Retry.
        XCTAssertEqual(controller.connectedAt, connected)
        await controller.end()
        XCTAssertEqual(controller.phase, .ended)
    }

    func testRemovingActualChatRouteWhileExpandedEndsTheCall() async throws {
        let app = AppSession(); app.enterPreviewMode()
        let controller = fixture()
        let chat = try JSONDecoder.api.decode(ChatSession.self, from: Data(#"{"id":"fixture","agentId":"main","title":"Alex","mode":"agent_main"}"#.utf8))
        let host = UIHostingController(rootView: NavigationStack {
            ChatThreadView(target: .session(chat), previewHistory: [], previewTalkController: controller, previewVoiceExpanded: true)
        }.environment(app))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host; window.makeKeyAndVisible()
        // The fullscreen presenter may start the preview task late on a busy simulator.
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while controller.phase != .listening, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(controller.phase, .listening)
        XCTAssertNotNil(host.presentedViewController) // Exercise the real fullscreen cover, not a stand-in.
        host.dismiss(animated: false)
        window.rootViewController = UIViewController()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(controller.phase, .ended)
        XCTAssertEqual(controller.micLevel, 0)
        window.isHidden = true
    }

    func testEndingCallKeepsFinalCaptionsUntilHistoryContainsTheirIDs() {
        let caption = SATTalkTranscriptEntry(id: "v1", role: .assistant, text: "Hello", isFinal: true)
        let stale = ChatThreadView.Bubble(id: "earlier", role: .assistant, text: "Hello")
        XCTAssertFalse(SATTalkChatProjection.containsFinalCaptions([caption], in: [stale]))
        let saved = ChatThreadView.Bubble(id: caption.id, role: .assistant, text: caption.text)
        XCTAssertTrue(SATTalkChatProjection.containsFinalCaptions([caption], in: [stale, saved]))
    }

    func testPartiallySavedCaptionsRemainBetweenTheirStoredAnchors() {
        let captions: [SATTalkTranscriptEntry] = ["A", "B", "C"].map {
            .init(id: $0, role: .assistant, text: $0, isFinal: true)
        }
        for savedIDs in [["A", "C"], ["C"], ["A"], [String]()] {
            let history = savedIDs.map { ChatThreadView.Bubble(id: $0, role: .assistant, text: $0, author: "main") }
            let rows = SATTalkChatProjection.merge(history: history, captions: captions, agentID: "main")
            XCTAssertEqual(rows.map(\.id), ["A", "B", "C"])
        }
    }

    func testFailedCaptionSurvivesCollapsedBackAndCanRetryAfterReentry() async throws {
        CollapsedSaveFixture.status = 503; CollapsedSaveFixture.entryIDs = []
        let app = AppSession(); app.enterPreviewMode()
        let identity = app.voiceSessionIdentity
        var controller: SATTalkSessionController? = SATTalkSessionController(agent: .init(id: "main", name: "Alex"),
            chatSessionID: "recovery-fixture", baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "fixture",
            preview: true, urlSession: SATURLSession.makeTesting(protocolClasses: [CollapsedSaveFixture.self]), refreshBearer: { nil })
        controller!.handle(.transcript(.init(id: "stable-caption", role: .assistant, text: "Fixture caption", isFinal: true)))
        for _ in 0..<100 where controller!.savingCount > 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(controller!.unsavedCount, 1)
        await controller!.end()
        app.retainTalkCaptions(controller!, identity: identity)
        weak var retained = controller
        controller = nil // Simulates releasing the collapsed thread after Back.
        XCTAssertNotNil(retained)
        let recovered = try XCTUnwrap(app.recoverTalkCaptions(chatSessionID: "recovery-fixture"))
        XCTAssertEqual(recovered.phase, .ended)
        XCTAssertEqual(recovered.unsavedCount, 1)
        XCTAssertEqual(recovered.transcripts.first?.id, "stable-caption")
        CollapsedSaveFixture.status = 200
        recovered.retrySaving()
        for _ in 0..<100 where recovered.savingCount > 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(recovered.unsavedCount, 0)
        XCTAssertEqual(CollapsedSaveFixture.entryIDs, ["stable-caption", "stable-caption"])
        XCTAssertNil(app.recoverTalkCaptions(chatSessionID: "recovery-fixture"))
        app.cpToken = "different-account"
        app.retainTalkCaptions(recovered, identity: identity)
        XCTAssertNil(app.recoverTalkCaptions(chatSessionID: "recovery-fixture"))
    }

    func testCaptionStreamAndSavedReloadShareIDsWithoutTextBasedDeduplication() {
        let history: [ChatThreadView.Bubble] = [.init(id: "old", role: .assistant, text: "Hello", author: "main")]
        var captions: [SATTalkTranscriptEntry] = [.init(id: "voice-user-1", role: .user, text: "Plan my", isFinal: false)]
        var rows = SATTalkChatProjection.merge(history: history, captions: captions, agentID: "main")
        XCTAssertEqual(rows.map(\.text), ["Hello", "Plan my"])
        SATTalkTranscriptMerger.merge(.init(id: "voice-user-1", role: .user, text: "Plan my day.", isFinal: true), into: &captions)
        captions.append(.init(id: "voice-assistant-1", role: .assistant, text: "Hello", isFinal: false))
        rows = SATTalkChatProjection.merge(history: history, captions: captions, agentID: "main")
        XCTAssertEqual(rows.count, 3) // Identical spoken text in distinct turns is legitimate.
        XCTAssertEqual(rows[1].text, "Plan my day.")
        var saved = history
        saved.append(.init(id: "voice-user-1", role: .user, text: "Plan my day."))
        saved.append(.init(id: "voice-assistant-1", role: .assistant, text: "Hello there.", author: "main"))
        rows = SATTalkChatProjection.merge(history: saved, captions: captions, agentID: "main")
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.last?.text, "Hello there.") // Durable final wins over stale live delta.
        XCTAssertEqual(SATTalkChatProjection.merge(history: saved, captions: [], agentID: "main"), rows)
    }

    func testLivePreviewUsesRealChatBubblesAndComposerInDarkLightAndLargeText() async throws {
        for (name, scheme, type, withVoice) in [
            ("voice-collapsed-dark", ColorScheme.dark, DynamicTypeSize.large, true),
            ("voice-collapsed-light", .light, .large, true),
            ("voice-collapsed-accessibility", .dark, .accessibility2, true),
            ("composer-empty", .dark, .large, false)
        ] {
            let app = AppSession(); app.enterPreviewMode()
            let controller = fixture()
            controller.startIfNeeded()
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while controller.connectedAt == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertNotNil(controller.connectedAt)
            controller.setPreviewCaptions([
                .init(id: "voice-user-fixture", role: .user, text: "What should I focus on today?", isFinal: true),
                .init(id: "voice-agent-fixture", role: .assistant,
                      text: "Start with the launch checklist. I’ll handle the research and follow-ups, so you can focus on the decisions that need you.", isFinal: false)
            ])
            let chat = try JSONDecoder.api.decode(ChatSession.self, from: Data(#"{"id":"fixture","agentId":"main","title":"Alex","mode":"agent_main"}"#.utf8))
            let theme = SATTheme(colorScheme: scheme)
            let root = NavigationStack {
                ChatThreadView(target: .session(chat), previewHistory: [
                    .init(id: "intro", role: .assistant, text: "Good morning. What’s on your mind?", author: "main")
                ], previewTalkController: withVoice ? controller : nil)
            }.environment(app).environment(\.satTheme, theme).environment(\.dynamicTypeSize, type)
                .preferredColorScheme(scheme).satTypography()
            try await render(root, name: name, expectedText: withVoice ? "checklist" : nil)
            await controller.end()
        }
        let theme = SATTheme(colorScheme: .dark)
        let state = SATChatComposerState(); state.text = "Let’s get started"
        let typed = VStack { Spacer(); SATChatComposerBar(state: state, inputFocused: .constant(false),
            composerPlaceholder: "Message your agent…", streaming: false, hasQueuedMessages: false,
            uploadingFiles: false, showTalkCall: false, voiceAvailable: true, canUseVoice: true,
            hasPendingUploads: false, uploadError: nil, agentIdsForCommands: [], projects: [], teams: [],
            scopedSkillAgentIds: [], skillsByAgent: [:], onSend: {}, onInspectSkill: { _ in },
            attachments: { Image(systemName: "plus").frame(width: 44, height: 44) }, uploads: { EmptyView() })
        }.background(theme.palette.bg).environment(\.satTheme, theme).preferredColorScheme(.dark).satTypography()
        try await render(typed, name: "composer-typed")
    }

    func testTimedOutReplyCanStopWhileMutedAndLateOutputStaysSuppressed() async throws {
        let controller = SATTalkSessionController(agent: .init(id: "main", name: "Alex"), chatSessionID: "fixture",
            baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "", preview: true,
            replyWaitLimit: .milliseconds(5), refreshBearer: { nil })
        controller.handle(.connected)
        controller.toggleMute()
        controller.handle(.userSpeechEnded)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while controller.replyStatus == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(controller.replyStatus, "Still working. You can stop this reply.")
        XCTAssertTrue(controller.canStopReply)
        controller.stopReply()
        controller.handle(.agentSpeechStarted)
        controller.handle(.replyFailed)
        controller.handle(.transcript(.init(id: "stale", role: .assistant, text: "Stale reply", isFinal: false)))
        XCTAssertEqual(controller.phase, .listening)
        XCTAssertTrue(controller.isMuted)
        XCTAssertTrue(controller.transcripts.isEmpty)
        XCTAssertFalse(controller.canStopReply)
        while controller.replyStatus == "Stopping reply…", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertNil(controller.replyStatus)
        controller.toggleMute()
        controller.handle(.userSpeechStarted)
        controller.handle(.transcript(.init(id: "stale-during-speech", role: .assistant, text: "Stale reply", isFinal: false)))
        controller.handle(.agentSpeechStarted)
        XCTAssertTrue(controller.transcripts.isEmpty)
        XCTAssertEqual(controller.phase, .listening)
        controller.handle(.userSpeechEnded)
        controller.handle(.agentSpeechStarted)
        controller.handle(.transcript(.init(id: "new", role: .assistant, text: "New reply", isFinal: false)))
        XCTAssertEqual(controller.phase, .speaking)
        XCTAssertEqual(controller.transcripts.map(\.id), ["new"])
        XCTAssertNil(controller.replyStatus)
        await controller.end()
    }

    func testReloadDecodesVoiceTurnsAndKeepsMarkersOutOfApprovalFolding() throws {
        let records = try JSONDecoder.api.decode([ChatMessageRecord].self, from: Data("""
        [
          {"id":"start","role":"system","text":"Voice call started","voiceCallEvent":"started"},
          {"id":"question","role":"user","text":"Check the docs","voiceTranscript":true},
          {"id":"answer","role":"assistant","text":"Here is the source","voiceTranscript":true},
          {"id":"end","role":"system","text":"Voice call ended","voiceCallEvent":"ended"}
        ]
        """.utf8))
        let turns = records.map {
            SATThreadTurn(id: $0.id, role: $0.role ?? "", text: $0.text, author: $0.author,
                          runtimeTrace: [], runSegments: [], isVoiceTranscript: $0.voiceTranscript == true,
                          voiceCallEvent: $0.voiceCallEvent)
        }
        let reloaded = SATChatContinuations.fold(turns)
        XCTAssertEqual(reloaded.map(\.id), ["start", "question", "answer", "end"])
        XCTAssertEqual(reloaded.compactMap(\.voiceCallEvent), [.started, .ended])
        XCTAssertEqual(reloaded.filter(\.isVoiceTranscript).map(\.id), ["question", "answer"])
    }

    private func fixture() -> SATTalkSessionController {
        SATTalkSessionController(agent: .init(id: "main", name: "Alex"), chatSessionID: "fixture",
            baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "", preview: true,
            refreshBearer: { XCTFail("Preview must never call providers"); return nil })
    }

    private func render<V: View>(_ root: V, name: String, expectedText: String? = nil) async throws {
        let host = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host; window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(900))
        host.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertGreaterThan(image.pngData()?.count ?? 0, 10_000)
        if let expectedText {
            let screenshot = try XCTUnwrap(image.cgImage)
            let request = VNRecognizeTextRequest()
            try VNImageRequestHandler(cgImage: screenshot).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            XCTAssertTrue(text.localizedCaseInsensitiveContains(expectedText), "The chat should display the live reply in \(name)")
        }
        window.isHidden = true; window.rootViewController = nil
    }
}

private final class CollapsedSaveFixture: URLProtocol {
    nonisolated(unsafe) static var status = 503
    nonisolated(unsafe) static var entryIDs: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while true { let n = stream.read(&bytes, maxLength: bytes.count); if n <= 0 { break }; data.append(contentsOf: bytes.prefix(n)) }
        }
        if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = body["entryId"] as? String { Self.entryIDs.append(id) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status,
            httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"ok":true,"message":{"id":"stable-caption","text":"Fixture caption"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
