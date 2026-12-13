import Foundation
@preconcurrency import WebRTC

@MainActor
final class SATOpenAIWebRTCTransport: NSObject, SATTalkTransport {
    typealias OfferExchange = @MainActor (_ offer: String, _ descriptor: SATTalkSessionDescriptor) async throws -> String

    var eventHandler: ((SATTalkTransportEvent) -> Void)?
    var micLevelHandler: ((Float) -> Void)?

    private let exchangeOffer: OfferExchange
    private let captureMicrophone: Bool
    private let diagnostic: @MainActor (SATTalkPeerSignal) -> Void
    private var reportedSignals = Set<SATTalkPeerSignal>()
    private var factory: RTCPeerConnectionFactory?
    private var connection: RTCPeerConnection?
    private var dataChannel: RTCDataChannel?
    private var audioTrack: RTCAudioTrack?
    private var muted = false
    private var replyGate = SATRealtimeReplyGate()
    private var playingResponseID: String?
    private struct Cancellation {
        let eventID: String
        let responseID: String?
        var responseStopped = false
        var audioCleared: Bool
        let continuation: CheckedContinuation<Bool, Never>
        let deadline: Task<Void, Never>
    }
    private var cancellation: Cancellation?
    private var announcedReady = false
    private var reconnectDeadline: Task<Void, Never>?
    private var levelTask: Task<Void, Never>?
    private var sslInitialized = false

    init(captureMicrophone: Bool = true,
         diagnostic: @escaping @MainActor (SATTalkPeerSignal) -> Void = { _ in },
         exchangeOffer: @escaping OfferExchange) {
        self.captureMicrophone = captureMicrophone
        self.diagnostic = diagnostic
        self.exchangeOffer = exchangeOffer
        super.init()
    }

    func start(descriptor: SATTalkSessionDescriptor, socket: SATTalkWebSocketClient) async throws {
        _ = socket // WebRTC media and oai-events use the provider peer connection.
        RTCInitializeSSL()
        sslInitialized = true
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        let factory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        self.factory = factory

        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.continualGatheringPolicy = .gatherContinually
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )
        guard let connection = factory.peerConnection(
            with: configuration,
            constraints: constraints,
            delegate: self
        ) else {
            throw SATTalkError.offerFailed
        }
        self.connection = connection

        // Normal calls always capture after controller permission. Local peer tests
        // disable capture entirely so transport qualification never reads a microphone.
        if captureMicrophone {
            let source = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            let track = factory.audioTrack(with: source, trackId: "sat-talk-audio")
            track.isEnabled = !muted
            audioTrack = track
            _ = connection.add(track, streamIds: ["sat-talk-stream"])
        }

        let channelConfiguration = RTCDataChannelConfiguration()
        channelConfiguration.isOrdered = true
        guard let channel = connection.dataChannel(forLabel: "oai-events", configuration: channelConfiguration) else {
            throw SATTalkError.offerFailed
        }
        channel.delegate = self
        dataChannel = channel

        signal(.localOfferStarted)
        let offer = try await createOffer(connection)
        signal(.localOfferCreated)
        try await setLocalDescription(offer, connection: connection)
        signal(.localDescriptionSet)
        try Task.checkCancellation()
        let answerSDP = try await exchangeOffer(offer.sdp, descriptor)
        try Task.checkCancellation()
        guard self.connection === connection else { throw CancellationError() }
        signal(.remoteDescriptionStarted)
        try await setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answerSDP), connection: connection)
        signal(.remoteDescriptionSet)
        reportReadiness()
        announceReadyIfPossible()
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        audioTrack?.isEnabled = !muted
        if muted { micLevelHandler?(0) }
    }

    func setOutputSuppressed(_ suppressed: Bool) {
        replyGate.setSuppressed(suppressed)
        updateOutputTracks()
    }

    private func updateOutputTracks() {
        for receiver in connection?.receivers ?? [] {
            (receiver.track as? RTCAudioTrack)?.isEnabled = !replyGate.isOutputSuppressed
        }
    }

    func cancelAgentOutput(_ reason: SATTalkInterruption) async -> Bool {
        guard cancellation == nil else { return false }
        return await withCheckedContinuation { continuation in
            let eventID = UUID().uuidString
            let responseID = replyGate.activeID
            let deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.finishCancellation(false)
            }
            cancellation = Cancellation(eventID: eventID, responseID: responseID,
                                        audioCleared: playingResponseID == nil, continuation: continuation, deadline: deadline)
            var cancel = ["type": "response.cancel", "event_id": eventID]
            if let responseID { cancel["response_id"] = responseID }
            let sentCancel = sendEvent(cancel)
            let sentClear = sendEvent(["type": "output_audio_buffer.clear"])
            if !sentCancel || !sentClear { finishCancellation(false) }
        }
    }

    private func finishCancellation(_ confirmed: Bool) {
        guard let pending = cancellation else { return }
        cancellation = nil
        pending.deadline.cancel()
        pending.continuation.resume(returning: confirmed)
    }

    private func observeCancellation(_ object: [String: Any], type: String, responseID: String?) -> Bool {
        guard var pending = cancellation else { return false }
        switch type {
        case "response.done":
            if pending.responseID == nil || pending.responseID == responseID {
                pending.responseStopped = true
            }
        case "output_audio_buffer.started":
            // The buffer can start between the tap and the provider processing Stop.
            if pending.responseID == nil || pending.responseID == responseID {
                playingResponseID = responseID
                pending.audioCleared = false
            }
        case "output_audio_buffer.cleared", "output_audio_buffer.stopped":
            if playingResponseID == nil || playingResponseID == responseID { pending.audioCleared = true }
        case "error":
            let error = object["error"] as? [String: Any]
            guard error?["event_id"] as? String == pending.eventID else { return false }
            if error?["code"] as? String != "response_cancel_not_active" {
                finishCancellation(false)
                return true
            }
            pending.responseStopped = true
        default:
            return false
        }
        cancellation = pending
        if pending.responseStopped && pending.audioCleared { finishCancellation(true) }
        return type == "error"
    }

    func submitClientToolResult(callID: String, output: String) async {
        sendEvent([
            "type": "conversation.item.create",
            "item": [
                "type": "function_call_output",
                "call_id": callID,
                "output": output,
            ],
        ])
        sendEvent(["type": "response.create"])
    }

    func stop() async {
        finishCancellation(false)
        eventHandler = nil
        micLevelHandler = nil
        reconnectDeadline?.cancel()
        reconnectDeadline = nil
        levelTask?.cancel()
        levelTask = nil
        announcedReady = false
        dataChannel?.delegate = nil
        dataChannel?.close()
        dataChannel = nil
        connection?.delegate = nil
        connection?.close()
        connection = nil
        audioTrack = nil
        factory = nil
        if sslInitialized { RTCCleanupSSL(); sslInitialized = false }
    }

    private func createOffer(_ connection: RTCPeerConnection) async throws -> RTCSessionDescription {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RTCSessionDescription, Error>) in
            let constraints = RTCMediaConstraints(
                mandatoryConstraints: ["OfferToReceiveAudio": "true"],
                optionalConstraints: nil
            )
            connection.offer(for: constraints) { description, error in
                if let description { continuation.resume(returning: description) }
                else { continuation.resume(throwing: error ?? SATTalkError.offerFailed) }
            }
        }
    }

    private func setLocalDescription(_ description: RTCSessionDescription, connection: RTCPeerConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.setLocalDescription(description) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    private func setRemoteDescription(_ description: RTCSessionDescription, connection: RTCPeerConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.setRemoteDescription(description) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    @discardableResult
    private func sendEvent(_ object: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        return dataChannel?.sendData(RTCDataBuffer(data: data, isBinary: false)) ?? false
    }

    private func handleData(_ data: Data) {
        guard data.count <= 262_144,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["type"] as? String else { return }
        if type == "session.created" || type == "session.updated" {
            signal(.providerSessionEvent)
            announceReadyIfPossible()
        } else { signal(.providerOtherEvent) }
        let responseID = object["response_id"] as? String ?? (object["response"] as? [String: Any])?["id"] as? String
        if observeCancellation(object, type: type, responseID: responseID) { return }
        if (type == "output_audio_buffer.stopped" || type == "output_audio_buffer.cleared"), playingResponseID == responseID {
            playingResponseID = nil
        }
        let wasSuppressed = replyGate.isOutputSuppressed
        guard replyGate.allows(type, responseID: responseID) else { return }
        if type == "output_audio_buffer.started" { playingResponseID = responseID }
        if wasSuppressed && !replyGate.isOutputSuppressed { updateOutputTracks() }
        if let event = SATRealtimeEventDecoder.decode(object, type: type) { eventHandler?(event) }
    }

    private func signal(_ value: SATTalkPeerSignal) {
        // Enum-only and at most once per value/call; never candidate addresses,
        // SDP, session identifiers, provider payloads, captions or media samples.
        guard reportedSignals.insert(value).inserted else { return }
        diagnostic(value)
    }

    func reportReadiness() {
        guard let connection else { signal(.peerRetired); return }
        if mediaIsReady { signal(.mediaReady); return }
        let ice = connection.iceConnectionState
        if ice != .connected && ice != .completed { signal(.waitingForIce) }
        else { signal(.waitingForDataChannel) }
    }

    static func isMediaReady(ice: RTCIceConnectionState?, channel: RTCDataChannelState?) -> Bool {
        (ice == .connected || ice == .completed) && channel == .open
    }

    private var mediaIsReady: Bool {
        Self.isMediaReady(ice: connection?.iceConnectionState, channel: dataChannel?.readyState)
    }

    private func announceReadyIfPossible() {
        // Match the pinned OpenClaw native contract: the authenticated SDP exchange
        // has already created the provider session. Media readiness is connected ICE
        // plus an open data channel; a separate session.created greeting is optional.
        guard mediaIsReady else { return }
        reconnectDeadline?.cancel()
        reconnectDeadline = nil
        guard !announcedReady else { return }
        announcedReady = true
        signal(.mediaReady)
        eventHandler?(.connected)
        startLevelSampling()
    }

    #if DEBUG
    // Read-only SDK handle for replaying a delayed delegate callback in local peer tests.
    var peerConnectionForTesting: RTCPeerConnection? { connection }
    #endif

    private func startLevelSampling() {
        guard levelTask == nil else { return }
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let connection = self?.connection else { return }
                connection.statistics { [weak self] report in
                    let level = report.statistics.values.first {
                        $0.type == "media-source" && ($0.values["kind"] as? String) == "audio"
                    }?.values["audioLevel"] as? NSNumber
                    Task { @MainActor [weak self] in
                        guard let self, self.connection === connection else { return }
                        self.micLevelHandler?(self.muted ? 0 : min(1, (level?.floatValue ?? 0) * 4))
                    }
                }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
    }

}

extension SATOpenAIWebRTCTransport: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor [weak self] in
            guard let self, self.connection === peerConnection else { return }
            self.signal(SATTalkPeerSignal.ice(newState))
            switch newState {
            case .connected, .completed:
                self.announceReadyIfPossible()
            case .disconnected:
                // Delegate callbacks cross onto MainActor; recovery may have already
                // happened. Never let a stale callback downgrade the current peer.
                if self.mediaIsReady { self.announceReadyIfPossible(); return }
                self.announcedReady = false
                self.eventHandler?(.reconnecting)
                guard self.reconnectDeadline == nil else { return }
                self.reconnectDeadline = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                    guard let self, self.connection === peerConnection else { return }
                    if self.mediaIsReady { self.announceReadyIfPossible(); return }
                    self.eventHandler?(.failure(SATTalkError.disconnected))
                }
            case .failed, .closed: self.eventHandler?(.failure(SATTalkError.disconnected))
            default: break
            }
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        Task { @MainActor [weak self] in
            guard let self, self.connection === peerConnection else { return }
            self.signal(newState == .complete ? .gatheringComplete : .gatheringStarted)
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        Task { @MainActor [weak self] in
            guard let self, self.connection === peerConnection else { return }
            dataChannel.delegate = self
            self.dataChannel = dataChannel
            self.announceReadyIfPossible()
        }
    }
}

extension SATOpenAIWebRTCTransport: RTCDataChannelDelegate {
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        Task { @MainActor [weak self] in
            guard let self, self.dataChannel === dataChannel else { return }
            self.signal(SATTalkPeerSignal.channel(dataChannel.readyState))
            self.reportReadiness()
            if dataChannel.readyState == .closed { self.eventHandler?(.failure(SATTalkError.disconnected)) }
            else { self.announceReadyIfPossible() }
        }
    }
    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        Task { @MainActor [weak self] in
            guard let self, self.dataChannel === dataChannel else { return }
            self.handleData(buffer.data)
        }
    }
}

/// Finite transport metadata; raw values are the only codes allowed into call diagnostics.
enum SATTalkPeerSignal: String, CaseIterable, Sendable {
    case localOfferStarted = "local_offer_started", localOfferCreated = "local_offer_created"
    case localDescriptionSet = "local_description_set", remoteDescriptionStarted = "remote_description_started"
    case remoteDescriptionSet = "remote_description_set"
    case gatheringStarted = "ice_gathering", gatheringComplete = "ice_gathering_complete"
    case iceNew = "ice_new", iceChecking = "ice_checking", iceConnected = "ice_connected", iceCompleted = "ice_completed"
    case iceDisconnected = "ice_disconnected", iceFailed = "ice_failed", iceClosed = "ice_closed", iceUnknown = "ice_unknown"
    case dataConnecting = "data_connecting", dataOpen = "data_open", dataClosing = "data_closing", dataClosed = "data_closed"
    case providerSessionEvent = "provider_session_event", providerOtherEvent = "provider_other_event"
    case waitingForIce = "waiting_for_ice", waitingForDataChannel = "waiting_for_data_channel"
    case mediaReady = "media_ready", peerRetired = "peer_retired"

    static func ice(_ state: RTCIceConnectionState) -> Self {
        switch state {
        case .new: .iceNew
        case .checking: .iceChecking
        case .connected: .iceConnected
        case .completed: .iceCompleted
        case .disconnected: .iceDisconnected
        case .failed: .iceFailed
        case .closed: .iceClosed
        default: .iceUnknown
        }
    }
    static func channel(_ state: RTCDataChannelState) -> Self {
        switch state {
        case .connecting: .dataConnecting
        case .open: .dataOpen
        case .closing: .dataClosing
        case .closed: .dataClosed
        @unknown default: .dataClosed
        }
    }
}
