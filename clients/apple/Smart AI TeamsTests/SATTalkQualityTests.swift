import SwiftUI
import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATTalkQualityTests: XCTestCase {
    private func decode(_ json: String) -> SATTalkTransportEvent? {
        SATRealtimeEventDecoder.decode(Data(json.utf8))
    }

    func testPlaybackUsesBufferDrainNotGenerationCompletion() {
        guard case .agentSpeechStarted = decode(#"{"type":"output_audio_buffer.started"}"#) else { return XCTFail("No playback start") }
        XCTAssertNil(decode(#"{"type":"response.output_audio.done"}"#))
        XCTAssertNil(decode(#"{"type":"response.audio.done"}"#))
        for event in ["stopped", "cleared"] {
            guard case .agentSpeechEnded = decode("{\"type\":\"output_audio_buffer.\(event)\"}") else { return XCTFail("No playback end") }
        }
    }

    func testGAAndLegacyCaptionsRetainDeltasAndAuthoritativeFinal() {
        var entries: [SATTalkTranscriptEntry] = []
        for type in ["response.output_audio_transcript", "response.audio_transcript"] {
            entries = []
            for text in ["ha", "ha"] {
                guard case .transcript(let entry) = decode("{\"type\":\"\(type).delta\",\"item_id\":\"item1\",\"delta\":\"\(text)\"}") else { return XCTFail("Missing caption") }
                SATTalkTranscriptMerger.merge(entry, into: &entries)
            }
            XCTAssertEqual(entries.first?.text, "haha")
            guard case .transcript(let final) = decode("{\"type\":\"\(type).done\",\"item_id\":\"item1\",\"transcript\":\"Ha ha.\"}") else { return XCTFail("No final") }
            SATTalkTranscriptMerger.merge(final, into: &entries)
            SATTalkTranscriptMerger.merge(.init(id: "item1", role: .assistant, text: "late", isFinal: false, isDelta: true), into: &entries)
            XCTAssertEqual(entries.first?.text, "Ha ha.")
            XCTAssertEqual(entries.first?.isFinal, true)
        }
    }

    func testUnknownOrMalformedPayloadNeverBecomesCaptionOrToolCall() {
        XCTAssertNil(decode("Bearer should-never-be-captioned"))
        XCTAssertNil(decode(#"{"type":"unknown","text":"private"}"#))
        XCTAssertNil(decode(#"{"type":"response.output_audio_transcript.done","transcript":"missing item"}"#))
        XCTAssertNil(decode(#"{"type":"response.function_call_arguments.done","call_id":"c","name":"run","arguments":"broken"}"#))
        XCTAssertNil(decode(String(repeating: "x", count: 262_145)))
        XCTAssertNil(decode(#"{"type":"error","error":{"code":"response_cancel_not_active","message":"sensitive"}}"#))
        guard case .failure(let error) = decode(#"{"type":"error","error":{"code":"invalid_request","message":"private upstream payload"}}"#) else { return XCTFail("Expected failure") }
        XCTAssertFalse(error.localizedDescription.contains("private upstream"))
    }

    func testPinnedRelayUsesPCM16AndCanonicalTurnIdentity() {
        XCTAssertEqual(SATGatewayRelayTransport.wireAudio("AQACAA=="), Data([1, 0, 2, 0]))
        XCTAssertNil(SATGatewayRelayTransport.wireAudio("AQ=="))
        XCTAssertNil(SATGatewayRelayTransport.wireAudio(""))
        XCTAssertNil(SATGatewayRelayTransport.wireAudio(String(repeating: "A", count: 350_000)))
        let partial = SATGatewayRelayTransport.transcript(event: "transcript", payload: [
            "role": .string("assistant"), "entryId": .string("assistant:relay:turn1"), "transcriptId": .string("turn1"),
            "text": .string("hello"), "textMode": .string("delta"),
        ])
        XCTAssertEqual(partial?.id, "assistant:relay:turn1")
        XCTAssertEqual(partial?.isDelta, true)
        let final = SATGatewayRelayTransport.transcript(event: "transcript", payload: [
            "role": .string("assistant"), "entryId": .string("assistant:relay:turn1"),
            "text": .string("hello there"), "final": .bool(true),
        ])
        XCTAssertEqual(final?.id, partial?.id)
        XCTAssertEqual(final?.isFinal, true)
        XCTAssertEqual(final?.isDelta, false)
        XCTAssertTrue(SATGatewayRelayTransport.cancellationConfirmed(["status": .string("idle")], turnID: "turn1"))
        XCTAssertTrue(SATGatewayRelayTransport.cancellationConfirmed(["status": .string("applied"), "turnId": .string("turn1")], turnID: "turn1"))
        XCTAssertFalse(SATGatewayRelayTransport.cancellationConfirmed(["status": .string("applied"), "turnId": .string("turn2")], turnID: "turn1"))
        XCTAssertFalse(SATGatewayRelayTransport.cancellationConfirmed(["status": .string("stale")], turnID: "turn1"))
    }

    func testRelayFinalAdoptsPartialBubbleAndPreservesRepeatedUtterance() {
        var entries: [SATTalkTranscriptEntry] = []
        for text in ["Hel", "lo"] {
            SATTalkTranscriptMerger.merge(.init(id: "live", role: .user, text: text, isFinal: false, isDelta: true), into: &entries)
        }
        XCTAssertEqual(entries.map(\.text), ["Hello"])
        let final = SATGatewayRelayTransport.transcript(event: "transcript", payload: [
            "role": .string("user"), "entryId": .string("first"), "replacesEntryId": .string("live"),
            "text": .string("Hello"), "final": .bool(true),
        ])!
        SATTalkTranscriptMerger.merge(final, into: &entries)
        SATTalkTranscriptMerger.merge(.init(id: "second", role: .user, text: "Hello", isFinal: true), into: &entries)
        XCTAssertEqual(entries.map(\.id), ["first", "second"])
        XCTAssertEqual(SATTalkInterruption.bargeIn.rawValue, "barge-in")
        XCTAssertEqual(SATTalkInterruption.stop.rawValue, "user-stopped")
    }

    func testEndedAndFailedCallsCannotBeResurrectedByLateCallbacks() {
        for event in [SATTalkPhaseEvent.connected, .agentSpeechStarted, .userSpeechEnded, .permissionGranted] {
            XCTAssertEqual(SATTalkPhaseReducer.reduce(.ended, event: event), .ended)
            XCTAssertEqual(SATTalkPhaseReducer.reduce(.failed("interrupted"), event: event), .failed("interrupted"))
        }
        XCTAssertEqual(SATTalkPhaseReducer.reduce(.ended, event: .start), .requestingPermission)
        XCTAssertEqual(SATTalkPhaseReducer.reduce(.failed("x"), event: .start), .requestingPermission)
    }

    func testControlTimeoutDoesNotReplayOrReconnectAndLateReceiptIsIgnored() async throws {
        let fake = FakeVoiceSocket()
        var opens = 0
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://tenant.example")!, bearerToken: "test",
            refreshBearer: { XCTFail("No hidden refresh/reconnect"); return nil }, makeSocket: { _ in opens += 1; return fake })
        _ = socket.connect()
        do {
            _ = try await socket.request(action: .createClient, timeout: .milliseconds(30))
            XCTFail("Expected deadline")
        } catch { XCTAssertEqual(error as? SATTalkError, .requestTimedOut) }
        XCTAssertEqual(fake.sent.count, 1)
        XCTAssertEqual(opens, 1)
        let request = try XCTUnwrap(fake.sent.first)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any])
        let id = try XCTUnwrap(object["id"] as? String)
        fake.yield(.string("{\"type\":\"response\",\"id\":\"\(id)\",\"ok\":true}"))
        await Task.yield()
        socket.disconnect()
        XCTAssertEqual(fake.sent.count, 1)
    }

    func testCancelledRequestUnblocksAndExplicitlyClosedSocketNeverReopens() async throws {
        let fake = FakeVoiceSocket()
        var opens = 0
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://tenant.example")!, bearerToken: "test",
            refreshBearer: { nil }, makeSocket: { _ in opens += 1; return fake })
        _ = socket.connect()
        let request = Task { try await socket.request(action: .catalog) }
        try await Task.sleep(for: .milliseconds(10))
        request.cancel()
        do { _ = try await request.value; XCTFail("Expected cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        socket.disconnect()
        do { _ = try await socket.request(action: .close); XCTFail("Expected closed") }
        catch { XCTAssertEqual(error as? SATTalkError, .disconnected) }
        XCTAssertEqual(opens, 1)
    }

    func testDroppedConnectionFailsPendingMutationWithoutReplay() async throws {
        let fake = FakeVoiceSocket()
        var opens = 0
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://tenant.example")!, bearerToken: "test",
            refreshBearer: { XCTFail("No automatic reconnect"); return "replacement" }, makeSocket: { _ in opens += 1; return fake })
        _ = socket.connect()
        let request = Task { try await socket.request(action: .createClient) }
        try await Task.sleep(for: .milliseconds(10))
        fake.fail(URLError(.networkConnectionLost))
        do { _ = try await request.value; XCTFail("Expected failure") } catch {}
        XCTAssertEqual(fake.sent.count, 1)
        XCTAssertEqual(opens, 1)
        socket.disconnect()
    }

    func testEndDuringStartupCannotReopenCall() async throws {
        let controller = fixtureController()
        controller.start()
        try await Task.sleep(for: .milliseconds(20))
        await controller.end()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(controller.phase, .ended)
        XCTAssertNil(controller.connectedAt)
        XCTAssertEqual(controller.micLevel, 0)
    }

    func testRetryDuringStartupFencesEarlierAttempt() async throws {
        let controller = fixtureController()
        controller.start()
        try await Task.sleep(for: .milliseconds(20))
        controller.retry()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(controller.phase, .listening)
        XCTAssertEqual(controller.transcripts.count, 1)
        await controller.end()
    }

    private func fixtureController() -> SATTalkSessionController {
        SATTalkSessionController(agent: .init(id: "main", name: "Alex"), chatSessionID: "fixture",
            baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "", preview: true,
            refreshBearer: { XCTFail("Preview must not use authentication or providers"); return nil })
    }

    func testWaitingCueStartsOnlyAfterInterruptedPlaybackClearsOrDrains() {
        let controller = fixtureController()
        controller.handle(.agentSpeechStarted)
        controller.handle(.userSpeechStarted)
        controller.handle(.userSpeechEnded)
        XCTAssertEqual(controller.phase, .speaking)
        controller.handle(.agentSpeechEnded)
        XCTAssertEqual(controller.phase, .thinking)
        controller.handle(.agentSpeechStarted)
        controller.handle(.userSpeechStarted)
        controller.handle(.agentSpeechEnded)
        XCTAssertEqual(controller.phase, .listening)
        controller.handle(.userSpeechEnded)
        XCTAssertEqual(controller.phase, .thinking)
    }

    func testStoppedWebRTCResponseStaysFencedAcrossNextUtterance() {
        var gate = SATRealtimeReplyGate()
        XCTAssertTrue(gate.allows("response.created", responseID: "stopped"))
        gate.setSuppressed(true)
        XCTAssertFalse(gate.allows("response.audio_transcript.done", responseID: "stopped"))
        XCTAssertTrue(gate.allows("input_audio_buffer.speech_started", responseID: nil))
        XCTAssertFalse(gate.allows("response.created", responseID: "late-before-speech-ended"))
        gate.setSuppressed(false)
        XCTAssertTrue(gate.isOutputSuppressed)
        XCTAssertFalse(gate.allows("output_audio_buffer.started", responseID: "stopped"))
        XCTAssertTrue(gate.allows("response.created", responseID: "next"))
        XCTAssertFalse(gate.isOutputSuppressed)
        XCTAssertFalse(gate.allows("response.function_call_arguments.done", responseID: "stopped"))
        XCTAssertFalse(gate.allows("response.done", responseID: "late-before-speech-ended"))
        XCTAssertTrue(gate.allows("output_audio_buffer.started", responseID: "next"))
    }

    func testFailedOrIncompleteResponseIsActionableWithoutTopLevelError() {
        for status in ["failed", "incomplete"] {
            guard case .replyFailed = decode("{\"type\":\"response.done\",\"response\":{\"status\":\"\(status)\"}}") else {
                return XCTFail("A failed reply must be recoverable within the call")
            }
        }
        XCTAssertNil(decode(#"{"type":"response.done","response":{"status":"completed"}}"#))
        XCTAssertNil(decode(#"{"type":"response.done","response":{"status":"cancelled"}}"#))
    }

    func testMutedCallStaysMutedAfterInterruptionAndRetry() async throws {
        let controller = fixtureController()
        controller.start()
        try await Task.sleep(for: .milliseconds(600))
        controller.toggleMute()
        controller.handle(.failure(SATTalkError.audioInterrupted))
        controller.retry()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(controller.isMuted)
        XCTAssertEqual(controller.phase, .listening)
        await controller.end()
    }

    func testCancellationBeforeQueuedSenderRunsSendsNothing() async throws {
        let fake = FakeVoiceSocket()
        var job: Task<SATTalkSocketEnvelope, Error>?
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://tenant.example")!, bearerToken: "test",
            refreshBearer: { nil }, makeSocket: { _ in job?.cancel(); return fake })
        job = Task { try await socket.request(action: .createClient) }
        do { _ = try await job!.value; XCTFail("Expected cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        await Task.yield()
        XCTAssertTrue(fake.sent.isEmpty)
        socket.disconnect()
    }

    func testDelayedRefreshCannotReturnReplacementAccountOrWorkspaceToken() async throws {
        for changeAccount in [false, true] {
            VoiceHTTPFixture.requests = []
            VoiceHTTPFixture.status = 200
            VoiceHTTPFixture.body = Data(#"{"ok":true,"accessToken":"old-workspace-refreshed","refreshToken":"old-refresh-next","expiresIn":3600,"user":{"email":"fixture@example.invalid"}}"#.utf8)
            VoiceHTTPFixture.delay = 0.1
            let app = AppSession(tenantURLSession: SATURLSession.makeTesting(protocolClasses: [VoiceHTTPFixture.self]), persistTenantCredentials: { _ in })
            app.cpToken = "old-account"
            app.activeWorkspace = try JSONDecoder.api.decode(WorkspaceRecord.self, from: Data(#"{"id":"old-workspace","name":"Old","status":"active"}"#.utf8))
            app.tenantBaseURL = URL(string: "https://old-tenant.example")!
            app.tenantToken = "old-access"; app.tenantRefreshToken = "old-refresh"
            let authority = try XCTUnwrap(app.makeTalkAuthorization())
            let refresh = Task { try? await authority.refresh() }
            for _ in 0..<100 where VoiceHTTPFixture.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(VoiceHTTPFixture.requests.count, 1)
            if changeAccount { app.cpToken = "replacement-account" }
            else {
                app.activeWorkspace = try JSONDecoder.api.decode(WorkspaceRecord.self, from: Data(#"{"id":"new-workspace","name":"New","status":"active"}"#.utf8))
                app.tenantBaseURL = URL(string: "https://new-tenant.example")!
            }
            app.tenantToken = "replacement-access"; app.tenantRefreshToken = "replacement-refresh"
            let token = await refresh.value
            XCTAssertNil(token)
            XCTAssertFalse(authority.isCurrent())
            XCTAssertEqual(app.tenantToken, "replacement-access")
            XCTAssertEqual(VoiceHTTPFixture.requests.first?.url?.host, "old-tenant.example")
            let fake = FakeVoiceSocket()
            let socket = SATTalkWebSocketClient(baseURL: authority.baseURL, bearerToken: authority.bearerToken,
                refreshBearer: authority.refresh, isAuthorized: authority.isCurrent, makeSocket: { _ in XCTFail("Revoked call opened socket"); return fake })
            do { _ = try await socket.request(action: .transcript); XCTFail("Expected ownership failure") }
            catch { XCTAssertEqual(error as? SATTalkError, .ownershipChanged) }
            XCTAssertTrue(fake.sent.isEmpty)
            socket.disconnect()
        }
        VoiceHTTPFixture.delay = 0
    }

    func testSaveFailureAndExplicitRetryReuseIDAndAuthorityLossBlocksFurtherWrites() async throws {
        VoiceHTTPFixture.requests = []; VoiceHTTPFixture.status = 500; VoiceHTTPFixture.delay = 0
        VoiceHTTPFixture.body = Data(#"{"error":"fixture failure"}"#.utf8)
        var authorized = true
        let controller = SATTalkSessionController(agent: .init(id: "main", name: "Alex"), chatSessionID: "fixture",
            baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "fixture-only", preview: true,
            urlSession: SATURLSession.makeTesting(protocolClasses: [VoiceHTTPFixture.self]),
            isAuthorized: { authorized }, refreshBearer: { nil })
        controller.handle(.transcript(.init(id: "entry1", role: .assistant, text: "fixture caption", isFinal: true)))
        for _ in 0..<100 where controller.savingCount > 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(controller.unsavedCount, 1)
        XCTAssertFalse(controller.hasSavedTranscripts)
        let first = try XCTUnwrap(VoiceHTTPFixture.requests.first)
        VoiceHTTPFixture.status = 200; VoiceHTTPFixture.body = Data(#"{"ok":true,"message":{"id":"entry1","text":"fixture caption"}}"#.utf8)
        controller.retrySaving()
        for _ in 0..<100 where controller.savingCount > 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(controller.unsavedCount, 0)
        XCTAssertTrue(controller.hasSavedTranscripts)
        XCTAssertEqual(VoiceHTTPFixture.requests.count, 2)
        XCTAssertEqual(first.url, VoiceHTTPFixture.requests.last?.url)
        let firstBody = try XCTUnwrap(VoiceHTTPFixture.bodies.first)
        let retryBody = try XCTUnwrap(VoiceHTTPFixture.bodies.last)
        let firstJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: firstBody) as? NSDictionary)
        let retryJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: retryBody) as? NSDictionary)
        XCTAssertEqual(firstJSON, retryJSON) // JSON object key ordering is not part of the wire contract.
        XCTAssertEqual(firstJSON["entryId"] as? String, "entry1")
        XCTAssertEqual(firstJSON["text"] as? String, "fixture caption")
        VoiceHTTPFixture.status = 500
        controller.handle(.transcript(.init(id: "entry2", role: .assistant, text: "second fixture", isFinal: true)))
        for _ in 0..<100 where controller.savingCount > 0 { try await Task.sleep(for: .milliseconds(5)) }
        let count = VoiceHTTPFixture.requests.count
        authorized = false
        controller.retrySaving()
        for _ in 0..<100 where controller.savingCount > 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(VoiceHTTPFixture.requests.count, count)
        XCTAssertEqual(controller.unsavedCount, 1)
        await controller.end()
    }

    func testGatewayTimeoutIsActionableAndRetainsSafeStageCode() async throws {
        for message in ["Gateway WS connect timeout", "Gateway WS handshake timeout", "Gateway WS connect challenge timeout"] {
            let error = SATTalkGatewayFailure.classify(.init(code: "GATEWAY_ERROR", message: message))
            XCTAssertEqual(error, .connectionTimedOut)
            XCTAssertEqual(error?.rawValue, "gateway_connection_timeout")
            XCTAssertTrue(UserFacingError.message(for: error!).contains("voice connection timed out"))
            XCTAssertFalse(UserFacingError.message(for: error!).contains("microphone"))
        }
        XCTAssertEqual(SATTalkGatewayFailure.classify(.init(code: "GATEWAY_ERROR", message: "Gateway WS request timeout: talk.catalog")), .requestTimedOut)
        let activeToolError = UserFacingError.message(for: SATTalkGatewayFailure.requestTimedOut)
        XCTAssertFalse(activeToolError.contains("microphone"))
        XCTAssertTrue(activeToolError.contains("Check chat before retrying"))
        XCTAssertNil(SATTalkGatewayFailure.classify(.init(code: "UNAUTHORIZED", message: "Gateway WS connect timeout")))
        XCTAssertNil(SATTalkGatewayFailure.classify(.init(code: "GATEWAY_ERROR", message: "secret upstream payload")))
        let fake = FakeVoiceSocket()
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "fixture", refreshBearer: { nil }, makeSocket: { _ in fake })
        _ = socket.connect()
        let pending = Task { try await socket.request(action: .catalog) }
        for _ in 0..<100 where fake.sent.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(fake.sent[0].utf8)) as? [String: Any])
        let id = try XCTUnwrap(request["id"] as? String)
        fake.yield(.string("{\"type\":\"response\",\"id\":\"\(id)\",\"ok\":false,\"error\":{\"code\":\"GATEWAY_ERROR\",\"message\":\"Gateway WS handshake timeout\"}}"))
        do { _ = try await pending.value; XCTFail("Expected gateway failure") }
        catch { XCTAssertEqual(error as? SATTalkGatewayFailure, .connectionTimedOut) }
        socket.disconnect()
    }

    func testNativeCallPreviewRendersDarkLightAndAccessibility() async throws {
        for (name, scheme, type, phase) in [
            ("voice-dark", ColorScheme.dark, DynamicTypeSize.large, SATTalkPhase.speaking),
            ("voice-light", .light, .large, .listening),
            ("voice-accessibility", .dark, .accessibility3, .failed("Fixture interruption"))
        ] {
            let controller = SATTalkSessionController(agent: .init(id: "main", name: "Alex", iconId: "cat--65a8f3", iconColorId: "pearl"),
                chatSessionID: "preview-chat", baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "",
                preview: true, previewPhase: phase, refreshBearer: { nil })
            let theme = SATTheme(colorScheme: scheme)
            let host = UIHostingController(rootView: SATTalkCallView(controller: controller, continueInText: {})
                .environment(\.satTheme, theme).environment(\.dynamicTypeSize, type).preferredColorScheme(scheme).satTypography())
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(900))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            XCTAssertGreaterThan(image.pngData()?.count ?? 0, 10_000)
            window.isHidden = true
            await controller.end()
        }
    }
}

@MainActor
private final class FakeVoiceSocket: SATTalkSocketConnection {
    var sent: [String] = []
    private var waiter: CheckedContinuation<URLSessionWebSocketTask.Message, Error>?
    private var queued: [Result<URLSessionWebSocketTask.Message, Error>] = []
    func resume() {}
    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        if case .string(let text) = message { sent.append(text) }
    }
    func receive() async throws -> URLSessionWebSocketTask.Message {
        if !queued.isEmpty { return try queued.removeFirst().get() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) { fail(CancellationError()) }
    func yield(_ message: URLSessionWebSocketTask.Message) { complete(.success(message)) }
    func fail(_ error: Error) { complete(.failure(error)) }
    private func complete(_ result: Result<URLSessionWebSocketTask.Message, Error>) {
        if let waiter { self.waiter = nil; waiter.resume(with: result) }
        else { queued.append(result) }
    }
}


private final class VoiceHTTPFixture: URLProtocol {
    nonisolated(unsafe) static var requests: [URLRequest] = [] {
        didSet { if requests.isEmpty { bodies = [] } }
    }
    nonisolated(unsafe) static var bodies: [Data] = []
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var delay: TimeInterval = 0
    private var work: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        if let data = request.httpBody { Self.bodies.append(data) }
        else if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(); var chunk = [UInt8](repeating: 0, count: 1024)
            while true { let count = stream.read(&chunk, maxLength: chunk.count); if count <= 0 { break }; data.append(contentsOf: chunk.prefix(count)) }
            Self.bodies.append(data)
        }
        let status = Self.status, body = Self.body
        let work = DispatchWorkItem { [self] in
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }
    override func stopLoading() { work?.cancel(); work = nil }
}
