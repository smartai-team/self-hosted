import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATTalkTests: XCTestCase {
    func testCapabilityDecodesLegacyProviderNames() throws {
        let data = Data("""
        {
          "ok": true,
          "realtimeEnabled": true,
          "talk": {
            "enabled": true,
            "providers": ["openai"],
            "transports": ["webrtc", "gateway-relay"]
          }
        }
        """.utf8)

        let response = try JSONDecoder().decode(SATTalkCapabilityResponse.self, from: data)
        XCTAssertTrue(response.resolvedCapability.enabled)
        XCTAssertEqual(response.resolvedCapability.providers.map(\.id), ["openai"])
        XCTAssertEqual(response.resolvedCapability.transports, [.webRTC, .gatewayRelay])
    }

    func testSocketRequestUsesExactServerEnvelope() throws {
        let request = SATTalkSocketRequest(
            id: "req-1",
            action: .createRelay,
            payload: ["chatSessionId": .string("chat-1"), "sampleRate": .number(24_000)]
        )
        let data = try SATTalkWireCodec.encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "request")
        XCTAssertEqual(object["id"] as? String, "req-1")
        XCTAssertEqual(object["method"] as? String, "talk.session.create")
        let params = try XCTUnwrap(object["params"] as? [String: Any])
        XCTAssertEqual(params["chatSessionId"] as? String, "chat-1")
        XCTAssertNil(object["action"])
        XCTAssertNil(object["payload"])
    }

    func testSocketDecodesStructuredResponseAndError() throws {
        let success = try SATTalkWireCodec.decode(Data("""
        {"type":"response","id":"r1","ok":true,"result":{"voiceSessionId":"voice-1"}}
        """.utf8))
        XCTAssertEqual(success.type, "response")
        XCTAssertEqual(success.resultObject?["voiceSessionId"], .string("voice-1"))
        XCTAssertNil(success.error)

        let failure = try SATTalkWireCodec.decode(Data("""
        {"type":"response","id":"r2","ok":false,"error":{"code":"SESSION_NOT_OWNED","message":"Not yours"}}
        """.utf8))
        XCTAssertEqual(failure.error, SATTalkWireError(code: "SESSION_NOT_OWNED", message: "Not yours"))
    }

    func testSocketDecodesEventEnvelope() throws {
        let event = try SATTalkWireCodec.decode(Data("""
        {"type":"event","event":"talk.event","payload":{"sessionId":"relay-1","type":"agent_speech_started"}}
        """.utf8))
        XCTAssertEqual(event.type, "event")
        XCTAssertEqual(event.event, "talk.event")
        XCTAssertEqual(event.payload?["sessionId"], .string("relay-1"))
    }

    func testDescriptorDecodesClientAndRelayOwnership() throws {
        let client = try JSONDecoder().decode(SATTalkSessionDescriptor.self, from: Data("""
        {"voiceSessionId":"voice-1","transport":"webrtc","offerUrl":"/offer"}
        """.utf8))
        XCTAssertEqual(client.owner, .client(voiceSessionId: "voice-1"))

        let relay = try JSONDecoder().decode(SATTalkSessionDescriptor.self, from: Data("""
        {"sessionId":"relay-1","transport":"gateway-relay","sampleRate":24000}
        """.utf8))
        XCTAssertEqual(relay.owner, .relay(sessionId: "relay-1"))
    }

    func testActionAndCloseRoutingMatchesOwnership() throws {
        let client = SATTalkSessionOwner.client(voiceSessionId: "voice-1")
        let relay = SATTalkSessionOwner.relay(sessionId: "relay-1")
        XCTAssertEqual(try SATTalkSocketAction.close.method(owner: client), "talk.client.close")
        XCTAssertEqual(try SATTalkSocketAction.close.method(owner: relay), "talk.session.close")
        XCTAssertEqual(try SATTalkSocketAction.steer.method(owner: client), "talk.client.steer")
        XCTAssertEqual(try SATTalkSocketAction.steer.method(owner: relay), "talk.session.steer")
        XCTAssertEqual(try SATTalkSocketAction.catalog.method(), "talk.catalog")
        XCTAssertEqual(try SATTalkSocketAction.createClient.method(), "talk.client.create")
        XCTAssertEqual(try SATTalkSocketAction.createRelay.method(), "talk.session.create")
        XCTAssertEqual(try SATTalkSocketAction.toolCall.method(), "talk.client.toolCall")
        XCTAssertEqual(try SATTalkSocketAction.transcript.method(), "talk.client.transcript")
        XCTAssertEqual(try SATTalkSocketAction.relaySubmitToolResult.method(), "talk.session.submitToolResult")
        XCTAssertEqual(try SATTalkSocketAction.relayCancelOutput.method(), "talk.session.cancelOutput")
        XCTAssertEqual(try SATTalkSocketAction.relayCancelTurn.method(), "talk.session.cancelTurn")
        XCTAssertEqual(
            SATTalkControlRouting.closePayload(owner: client, chatSessionId: "chat-1"),
            ["chatSessionId": .string("chat-1"), "voiceSessionId": .string("voice-1")]
        )
        XCTAssertEqual(
            SATTalkControlRouting.closePayload(owner: relay, chatSessionId: "chat-1"),
            ["sessionId": .string("relay-1")]
        )
    }

    func testPhaseReducerFollowsCallLifecycle() {
        var phase = SATTalkPhase.idle
        phase = SATTalkPhaseReducer.reduce(phase, event: .start)
        XCTAssertEqual(phase, .requestingPermission)
        phase = SATTalkPhaseReducer.reduce(phase, event: .permissionGranted)
        XCTAssertEqual(phase, .connecting)
        phase = SATTalkPhaseReducer.reduce(phase, event: .connected)
        XCTAssertEqual(phase, .listening)
        phase = SATTalkPhaseReducer.reduce(phase, event: .userSpeechEnded)
        XCTAssertEqual(phase, .thinking)
        phase = SATTalkPhaseReducer.reduce(phase, event: .agentSpeechStarted)
        XCTAssertEqual(phase, .speaking)
        phase = SATTalkPhaseReducer.reduce(phase, event: .end)
        XCTAssertEqual(phase, .ended)
    }

    func testToolCallDeduplicatorAcceptsCallOnce() {
        var deduplicator = SATTalkToolCallDeduplicator()
        XCTAssertTrue(deduplicator.insert("call-1"))
        XCTAssertFalse(deduplicator.insert("call-1"))
        XCTAssertTrue(deduplicator.insert("call-2"))
        deduplicator.reset()
        XCTAssertTrue(deduplicator.insert("call-1"))
    }

    func testTranscriptOwnershipAndFinalDedupe() {
        XCTAssertTrue(SATTalkControlRouting.shouldWriteClientTranscript(owner: .client(voiceSessionId: "voice-1")))
        XCTAssertFalse(SATTalkControlRouting.shouldWriteClientTranscript(owner: .relay(sessionId: "relay-1")))

        var ledger = SATTalkTranscriptLedger()
        let entry = SATTalkTranscriptEntry(id: "item-1", role: .assistant, text: "Done.", isFinal: true)
        XCTAssertEqual(ledger.claimFinal(entry), "item-1")
        XCTAssertNil(ledger.claimFinal(entry))
        XCTAssertNil(ledger.claimFinal(.init(id: "item-2", role: .user, text: "Still speaking", isFinal: false)))
    }

    func testTransportSelectionPrefersWebRTCThenRelay() throws {
        let both = SATTalkCapability(
            enabled: true,
            providers: [],
            transports: [.gatewayRelay, .webRTC]
        )
        XCTAssertEqual(try SATTalkTransportSelector.select(capability: both), .webRTC)

        let relay = SATTalkCapability(
            enabled: true,
            providers: [SATTalkProvider(id: "gateway", transports: [.gatewayRelay], model: nil)]
        )
        XCTAssertEqual(try SATTalkTransportSelector.select(capability: relay), .gatewayRelay)
    }

    func testCancelledAttemptCannotBecomeCurrent() {
        var gate = SATTalkAttemptGate()
        let first = gate.begin()
        XCTAssertTrue(gate.isCurrent(first))
        let second = gate.begin()
        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
        gate.cancel()
        XCTAssertFalse(gate.isCurrent(second))
    }

    func testTalkErrorsUseUserFacingCopy() {
        XCTAssertEqual(
            UserFacingError.message(for: SATTalkError.microphoneDenied),
            "Microphone access is off. Allow it in Settings to start a call."
        )
        XCTAssertEqual(
            UserFacingError.message(for: SATTalkError.disconnected),
            "The private voice connection ended unexpectedly."
        )
    }
}
