import XCTest
@preconcurrency import WebRTC
@testable import Smart_AI_Teams

@MainActor
final class SATTalkPeerReadinessTests: XCTestCase {
    func testLocalPeerBecomesReadyWithoutProviderGreetingOrMicrophone() async throws {
        let remote = LocalVoicePeer()
        var signals: [SATTalkPeerSignal] = []
        var connectedCount = 0
        let transport = SATOpenAIWebRTCTransport(captureMicrophone: false, diagnostic: { signals.append($0) }) { offer, _ in
            try await remote.answer(offer)
        }
        transport.eventHandler = { if case .connected = $0 { connectedCount += 1 } }
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://fixture.invalid")!,
            bearerToken: "", refreshBearer: { XCTFail("No gateway/provider call in local peer test"); return nil })
        do {
            try await transport.start(descriptor: .init(transport: .webRTC), socket: socket)
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            while !signals.contains(.dataOpen) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            // Give the last ICE callback a bounded turn on MainActor.
            let iceDeadline = ContinuousClock.now.advanced(by: .seconds(2))
            while !signals.contains(.iceConnected) && !signals.contains(.iceCompleted), ContinuousClock.now < iceDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            transport.reportReadiness()
            let stateCodes = signals.map(\.rawValue).joined(separator: ",")
            XCTAssertTrue(signals.contains(.iceConnected) || signals.contains(.iceCompleted), stateCodes)
            XCTAssertTrue(signals.contains(.dataOpen), stateCodes)
            XCTAssertFalse(signals.contains(.providerSessionEvent)) // Fake peer sends no application messages.
            XCTAssertEqual(connectedCount, 1, "Established ICE/data must not wait on an optional provider greeting: \(stateCodes)")
            // A disconnected callback queued before recovery must not put an
            // already-connected native peer back into reconnecting or arm failure.
            var reconnectingCount = 0
            var failureCount = 0
            transport.eventHandler = {
                switch $0 {
                case .connected: connectedCount += 1
                case .reconnecting: reconnectingCount += 1
                case .failure: failureCount += 1
                default: break
                }
            }
            let peer = try XCTUnwrap(transport.peerConnectionForTesting)
            transport.peerConnection(peer, didChange: RTCIceConnectionState.disconnected)
            let callbackDeadline = ContinuousClock.now.advanced(by: .seconds(1))
            while !signals.contains(.iceDisconnected), ContinuousClock.now < callbackDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(signals.contains(.iceDisconnected), "The delayed callback must actually be processed")
            XCTAssertEqual(reconnectingCount, 0)
            XCTAssertEqual(failureCount, 0)
            XCTAssertEqual(connectedCount, 1)
            await transport.stop()
            let retiredCount = signals.count
            transport.reportReadiness()
            XCTAssertEqual(connectedCount, 1)
            XCTAssertLessThanOrEqual(signals.count - retiredCount, 1)
            remote.stop()
        } catch {
            await transport.stop(); remote.stop(); throw error
        }
    }
    func testAcceptedAnswerWithoutConnectivityNeverAnnouncesReady() async throws {
        let remote = LocalVoicePeer(advertiseCandidates: false)
        var connectedCount = 0
        var signals: [SATTalkPeerSignal] = []
        let transport = SATOpenAIWebRTCTransport(captureMicrophone: false, diagnostic: { signals.append($0) }) { offer, _ in
            try await remote.answer(offer)
        }
        transport.eventHandler = { if case .connected = $0 { connectedCount += 1 } }
        let socket = SATTalkWebSocketClient(baseURL: URL(string: "https://fixture.invalid")!, bearerToken: "", refreshBearer: { nil })
        do {
            try await transport.start(descriptor: .init(transport: .webRTC), socket: socket)
            try await Task.sleep(for: .milliseconds(750))
            transport.reportReadiness()
            XCTAssertTrue(signals.contains(.remoteDescriptionSet))
            XCTAssertTrue(signals.contains(.waitingForIce))
            XCTAssertFalse(signals.contains(.mediaReady))
            XCTAssertEqual(connectedCount, 0, "An accepted SDP answer alone is not media readiness")
            await transport.stop()
            remote.stop()
        } catch { await transport.stop(); remote.stop(); throw error }
    }

    func testMediaReadinessRequiresCurrentICEAndOpenChannel() {
        for ice in [RTCIceConnectionState.connected, .completed] {
            XCTAssertTrue(SATOpenAIWebRTCTransport.isMediaReady(ice: ice, channel: .open))
            for channel in [RTCDataChannelState.connecting, .closing, .closed] {
                XCTAssertFalse(SATOpenAIWebRTCTransport.isMediaReady(ice: ice, channel: channel),
                    "ICE alone must not suppress reconnect expiry")
            }
            XCTAssertFalse(SATOpenAIWebRTCTransport.isMediaReady(ice: ice, channel: nil))
        }
        for ice in [RTCIceConnectionState.new, .checking, .disconnected, .failed, .closed] {
            XCTAssertFalse(SATOpenAIWebRTCTransport.isMediaReady(ice: ice, channel: .open))
        }
        XCTAssertFalse(SATOpenAIWebRTCTransport.isMediaReady(ice: nil, channel: .open))
    }

}

/// A native local peer: no provider credential, external request, audio source or microphone.
@MainActor
private final class LocalVoicePeer: NSObject, RTCPeerConnectionDelegate {
    private var factory: RTCPeerConnectionFactory?
    private var peer: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var ssl = false
    private let advertiseCandidates: Bool

    init(advertiseCandidates: Bool = true) {
        self.advertiseCandidates = advertiseCandidates
        super.init()
        RTCInitializeSSL(); ssl = true
        let factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        self.factory = factory
        let config = RTCConfiguration(); config.sdpSemantics = .unifiedPlan
        peer = factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)
    }

    func answer(_ offer: String) async throws -> String {
        let peer = try XCTUnwrap(peer)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            peer.setRemoteDescription(.init(type: .offer, sdp: self.advertiseCandidates ? offer : Self.withoutCandidates(offer))) { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            }
        }
        let answer: RTCSessionDescription = try await withCheckedThrowingContinuation { c in
            peer.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { answer, error in
                if let answer { c.resume(returning: answer) } else { c.resume(throwing: error ?? SATTalkError.offerFailed) }
            }
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            peer.setLocalDescription(answer) { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while peer.iceGatheringState != .complete, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let result = try XCTUnwrap(peer.localDescription).sdp
        return advertiseCandidates ? result : Self.withoutCandidates(result)
    }

    private static func withoutCandidates(_ value: String) -> String {
        value.components(separatedBy: "\r\n")
            .filter { !$0.hasPrefix("a=candidate:") && !$0.hasPrefix("a=end-of-candidates") }
            .joined(separator: "\r\n")
    }

    func stop() {
        peer?.delegate = nil; channel?.delegate = nil; channel?.close(); channel = nil
        peer?.close(); peer = nil; factory = nil
        if ssl { RTCCleanupSSL(); ssl = false }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        Task { @MainActor [weak self] in self?.channel = dataChannel }
    }
}
