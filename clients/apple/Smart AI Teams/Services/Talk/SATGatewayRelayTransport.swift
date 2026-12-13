@preconcurrency import AVFoundation
import Foundation

@MainActor
final class SATGatewayRelayTransport: SATTalkTransport {
    var eventHandler: ((SATTalkTransportEvent) -> Void)?
    var micLevelHandler: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var socket: SATTalkWebSocketClient?
    private var relaySessionID: String?
    private var muted = false
    private var playbackFormat: AVAudioFormat?
    private var activeTurnID: String?
    private var cancelledTurnID: String?
    private var inputInstalled = false
    private var inputFrames: AsyncStream<Data>.Continuation?
    private var inputSender: Task<Void, Never>?
    private var speechFrames = 0
    private var userSpeaking = false

    func start(descriptor: SATTalkSessionDescriptor, socket: SATTalkWebSocketClient) async throws {
        self.socket = socket
        relaySessionID = descriptor.sessionId
        let inputRate = descriptor.audio?.inputSampleRateHz ?? descriptor.sampleRate ?? 24_000
        let outputRate = descriptor.audio?.outputSampleRateHz ?? descriptor.sampleRate ?? 24_000
        guard relaySessionID != nil, (8_000...96_000).contains(inputRate), (8_000...96_000).contains(outputRate),
              descriptor.audio.map({ $0.inputEncoding == "pcm16" && $0.outputEncoding == "pcm16" }) ?? true,
              let playback = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 1),
              let capture = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: inputRate, channels: 1, interleaved: false)
        else { throw SATTalkError.invalidServerMessage }
        playbackFormat = playback
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playback)
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: capture) else { throw SATTalkError.invalidServerMessage }
        let (frames, writer) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(48))
        inputFrames = writer
        inputSender = Task { [weak self] in
            do {
                for await frame in frames {
                    try Task.checkCancellation()
                    guard let self, !self.muted else { continue }
                    try await socket.sendAudio(frame)
                }
            } catch {
                if !Task.isCancelled { self?.eventHandler?(.failure(SATTalkError.disconnected)) }
            }
        }
        input.installTap(onBus: 0, bufferSize: 960, format: inputFormat) { [weak self] buffer, _ in
            guard let pcm = Self.convertInput(buffer, converter: converter, format: capture) else { return }
            let level = Self.level(fromPCM16: pcm)
            Task { @MainActor [weak self] in
                guard let self, let writer = self.inputFrames, !self.muted else { return }
                self.micLevelHandler?(level)
                if self.playingReply && level > 0.12 {
                    self.speechFrames += 1
                    if self.speechFrames == 2 { self.eventHandler?(.userSpeechStarted) }
                } else { self.speechFrames = 0 }
                if case .dropped = writer.yield(pcm) { self.eventHandler?(.failure(SATTalkError.disconnected)) }
            }
        }
        inputInstalled = true
        try engine.start()
        player.play()
        eventHandler?(.connected)
    }

    func handleSocketIncoming(_ incoming: SATTalkWebSocketClient.Incoming) {
        switch incoming {
        case .audio(let data): play(data)
        case .envelope(let envelope): handle(envelope)
        }
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        if muted { micLevelHandler?(0) }
    }

    private var outputSuppressed = false
    private var playingReply = false
    private var generationEnded = false
    private var buffersPlaying = 0
    private var playbackGeneration = 0

    func setOutputSuppressed(_ suppressed: Bool) {
        outputSuppressed = suppressed
        if suppressed { clearPlayback() }
    }

    private func clearPlayback() {
        playbackGeneration += 1
        buffersPlaying = 0
        playingReply = false
        generationEnded = false
        pendingMarks.removeAll()
        playedSequence = bufferSequence
        player.stop()
        if engine.isRunning { player.play() }
    }

    func cancelAgentOutput(_ reason: SATTalkInterruption) async -> Bool {
        let turnID = activeTurnID
        if reason == .stop {
            cancelledTurnID = turnID
            clearPlayback()
        }
        guard let relaySessionID, let socket else { return false }
        do {
            var payload: [String: SATJSONValue] = ["sessionId": .string(relaySessionID), "reason": .string(reason.rawValue)]
            if let turnID { payload["turnId"] = .string(turnID) }
            let reply = try await socket.request(action: .relayCancelOutput, payload: payload,
                owner: .relay(sessionId: relaySessionID), timeout: .seconds(4))
            guard let response = reply.resultObject else { return false }
            let confirmed = Self.cancellationConfirmed(response, turnID: turnID)
            if reason == .bargeIn, confirmed, response["status"]?.stringValue == "applied",
               let turnID, activeTurnID == turnID {
                cancelledTurnID = turnID
                let wasPlaying = playingReply
                clearPlayback()
                if wasPlaying { eventHandler?(.agentSpeechEnded) }
            }
            return confirmed
        } catch { return false }
    }

    static func cancellationConfirmed(_ response: [String: SATJSONValue], turnID: String?) -> Bool {
        switch response["status"]?.stringValue {
        case "idle": return true
        case "applied": return turnID == nil || response["turnId"]?.stringValue == turnID
        default: return false
        }
    }

    func stop() async {
        inputFrames?.finish()
        inputFrames = nil
        inputSender?.cancel()
        inputSender = nil
        if inputInstalled { engine.inputNode.removeTap(onBus: 0); inputInstalled = false }
        playbackGeneration += 1
        engine.stop()
        player.stop()
        socket = nil
        relaySessionID = nil
        micLevelHandler?(0)
    }

    private func handle(_ envelope: SATTalkSocketEnvelope) {
        if let error = envelope.error {
            eventHandler?(.failure(APIError.http(status: 500, message: error.message, code: error.code)))
            return
        }
        let payload = envelope.payload ?? [:]
        let event = envelope.event == "talk.event"
            ? (payload["type"]?.stringValue ?? payload["event"]?.stringValue ?? payload["kind"]?.stringValue ?? "")
            : (envelope.event ?? payload["type"]?.stringValue ?? "")
        let turn = payload["talkEvent"]?.objectValue?["turnId"]?.stringValue
        if envelope.event == "talk.event", let owner = payload["relaySessionId"]?.stringValue, owner != relaySessionID { return }
        if event != "clear", let turn, !turn.isEmpty {
            if turn == cancelledTurnID { return }
            activeTurnID = turn
        }
        switch event {
        case "audio":
            guard !outputSuppressed, let turn, !turn.isEmpty else { return }
            guard let data = Self.wireAudio(payload["audioBase64"]?.stringValue) else {
                eventHandler?(.failure(SATTalkError.invalidServerMessage)); return
            }
            play(data)
        case "clear":
            guard turn == nil || turn == activeTurnID else { return }
            let wasPlaying = playingReply
            clearPlayback()
            activeTurnID = nil
            if wasPlaying { eventHandler?(.agentSpeechEnded) }
        case "mark":
            guard !outputSuppressed, let name = payload["markName"]?.stringValue, !name.isEmpty else { return }
            guard pendingMarks.count < 128 else { eventHandler?(.failure(SATTalkError.invalidServerMessage)); return }
            pendingMarks.append((bufferSequence, name))
            acknowledgePlayedMarks()
        case "toolCall":
            // The tenant runs the consult against this relay and submits the real result.
            if !playingReply { eventHandler?(.userSpeechEnded) }
        case "error": eventHandler?(.replyFailed)
        case "close": eventHandler?(.failure(SATTalkError.disconnected))
        case "input_audio_buffer.speech_started", "user_speech_started":
            eventHandler?(.userSpeechStarted)
        case "input_audio_buffer.speech_stopped", "user_speech_ended":
            eventHandler?(.userSpeechEnded)
        case "response.audio.started", "agent_speech_started":
            beginPlayback()
        case "response.audio.done", "agent_speech_ended":
            generationEnded = true
            finishPlaybackIfDrained()
        case "transcript", "conversation.item.input_audio_transcription.completed",
             "response.audio_transcript.delta", "response.audio_transcript.done":
            if let entry = Self.transcript(event: event, payload: payload) {
                if entry.role == .user && !userSpeaking {
                    userSpeaking = true
                    eventHandler?(.userSpeechStarted)
                }
                eventHandler?(.transcript(entry))
                if entry.role == .user && entry.isFinal {
                    userSpeaking = false
                    eventHandler?(.userSpeechEnded)
                }
            }
        case "tool_call", "response.function_call_arguments.done":
            let id = payload["callId"]?.stringValue ?? payload["call_id"]?.stringValue ?? ""
            let name = payload["name"]?.stringValue ?? ""
            guard !id.isEmpty, !name.isEmpty else { return }
            eventHandler?(.toolCall(.init(id: id, name: name, arguments: payload["arguments"] ?? .object([:]))))
        default:
            break
        }
    }

    static func transcript(event: String, payload: [String: SATJSONValue]) -> SATTalkTranscriptEntry? {
        let text = payload["text"]?.stringValue ?? payload["transcript"]?.stringValue ?? payload["delta"]?.stringValue ?? ""
        guard !text.isEmpty else { return nil }
        let role: SATTalkTranscriptEntry.Role = payload["role"]?.stringValue == "assistant" || event.hasPrefix("response.") ? .assistant : .user
        let id = payload["entryId"]?.stringValue ?? payload["transcriptId"]?.stringValue
            ?? payload["item_id"]?.stringValue ?? stableTranscriptID(role: role, text: text)
        let final = event.hasSuffix("done") || event.hasSuffix("completed") || payload["final"] == .bool(true)
        return .init(id: id, role: role, text: text, isFinal: final,
                     isDelta: !final && (payload["textMode"]?.stringValue == "delta" || event.hasSuffix(".delta")),
                     replacesID: payload["replacesEntryId"]?.stringValue)
    }

    private func beginPlayback() {
        guard !outputSuppressed, !playingReply else { return }
        playingReply = true
        generationEnded = false
        eventHandler?(.agentSpeechStarted)
    }

    private func finishPlaybackIfDrained() {
        guard playingReply, generationEnded, buffersPlaying == 0 else { return }
        playingReply = false
        eventHandler?(.agentSpeechEnded)
    }

    private var bufferSequence = 0
    private var playedSequence = 0
    private var pendingMarks: [(Int, String)] = []

    private func acknowledgePlayedMarks() {
        guard let relaySessionID, let socket else { return }
        let marks = pendingMarks.prefix { $0.0 <= playedSequence }.map { $0.1 }
        pendingMarks.removeFirst(marks.count)
        guard !marks.isEmpty else { return }
        Task { [weak self] in
            do {
                for name in marks {
                    _ = try await socket.request(action: .relayAcknowledgeMark,
                        payload: ["sessionId": .string(relaySessionID), "markName": .string(name)],
                        owner: .relay(sessionId: relaySessionID))
                }
            } catch {
                if self?.relaySessionID == relaySessionID { self?.eventHandler?(.failure(SATTalkError.disconnected)) }
            }
        }
    }

    static func wireAudio(_ base64: String?) -> Data? {
        guard let base64, base64.utf8.count <= 349_528, let data = Data(base64Encoded: base64),
              !data.isEmpty, data.count <= 262_144, data.count.isMultiple(of: 2) else { return nil }
        return data
    }

    private func play(_ data: Data) {
        guard !outputSuppressed, !data.isEmpty, data.count <= 262_144, data.count.isMultiple(of: 2),
              let format = playbackFormat else { return }
        guard buffersPlaying < 256 else { eventHandler?(.failure(SATTalkError.invalidServerMessage)); return }
        let frames = AVAudioFrameCount(data.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let destination = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frames
        data.withUnsafeBytes { raw in
            for frame in 0..<Int(frames) {
                let sample = raw.loadUnaligned(fromByteOffset: frame * 2, as: Int16.self)
                destination[frame] = Float(Int16(littleEndian: sample)) / 32_768
            }
        }
        beginPlayback()
        let generation = playbackGeneration
        buffersPlaying += 1
        bufferSequence += 1
        let sequence = bufferSequence
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, generation == self.playbackGeneration else { return }
                self.buffersPlaying -= 1
                self.playedSequence = max(self.playedSequence, sequence)
                self.acknowledgePlayedMarks()
                if self.buffersPlaying == 0 { self.generationEnded = true }
                self.finishPlaybackIfDrained()
            }
        }
    }

    nonisolated private static func convertInput(_ input: AVAudioPCMBuffer, converter: AVAudioConverter, format: AVAudioFormat) -> Data? {
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        // AVAudioConverter consumes this tap-owned buffer synchronously.
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied { inputStatus.pointee = .noDataNow; return nil }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, error == nil, let samples = out.int16ChannelData?[0], out.frameLength > 0 else { return nil }
        return Data(bytes: samples, count: Int(out.frameLength) * 2)
    }

    nonisolated private static func level(fromPCM16 data: Data) -> Float {
        data.withUnsafeBytes { raw -> Float in
            let samples = raw.bindMemory(to: Int16.self)
            guard !samples.isEmpty else { return 0 }
            let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
            let rms = sqrt(sum / Double(samples.count)) / Double(Int16.max)
            return Float(min(1, rms * 6))
        }
    }

    nonisolated private static func stableTranscriptID(role: SATTalkTranscriptEntry.Role, text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in "\(role.rawValue)\u{0}\(text)".utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return "voice-\(role.rawValue)-\(String(hash, radix: 16))"
    }
}
