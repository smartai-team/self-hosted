import Foundation

/// OpenAI GA and legacy event names. Generation completion is not playback completion.
enum SATRealtimeEventDecoder {
    static func decode(_ data: Data) -> SATTalkTransportEvent? {
        guard data.count <= 262_144,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        return decode(object, type: type)
    }

    static func decode(_ object: [String: Any], type: String) -> SATTalkTransportEvent? {
        switch type {
        case "input_audio_buffer.speech_started": return .userSpeechStarted
        case "input_audio_buffer.speech_stopped": return .userSpeechEnded
        case "output_audio_buffer.started": return .agentSpeechStarted
        case "output_audio_buffer.stopped", "output_audio_buffer.cleared": return .agentSpeechEnded
        case "conversation.item.input_audio_transcription.completed",
             "response.output_audio_transcript.delta", "response.output_audio_transcript.done",
             "response.audio_transcript.delta", "response.audio_transcript.done":
            let text = object["transcript"] as? String ?? object["delta"] as? String ?? ""
            guard !text.isEmpty, let id = object["item_id"] as? String, !id.isEmpty else { return nil }
            return .transcript(.init(
                id: id,
                role: type.hasPrefix("response.") ? .assistant : .user,
                text: text,
                isFinal: type.hasSuffix(".done") || type.hasSuffix(".completed"),
                isDelta: type.hasSuffix(".delta")
            ))
        case "response.function_call_arguments.done":
            guard let id = object["call_id"] as? String, !id.isEmpty,
                  let name = object["name"] as? String, !name.isEmpty,
                  let arguments = object["arguments"] as? String,
                  let data = arguments.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(SATJSONValue.self, from: data) else { return nil }
            return .toolCall(.init(id: id, name: name, arguments: decoded))
        case "response.done":
            if let response = object["response"] as? [String: Any],
               let status = response["status"] as? String, ["failed", "incomplete"].contains(status) {
                return .replyFailed
            }
            return nil // successful generation can finish before audible playback drains
        case "error":
            // Do not display arbitrary provider payloads or turn a benign cancel race into a failed call.
            let code = (object["error"] as? [String: Any])?["code"] as? String
            if code == "response_cancel_not_active" { return nil }
            return .failure(SATTalkError.providerFailed)
        default: return nil
        }
    }
}


/// Provider data-channel delivery is ordered. Reject events tied to the
/// stopped response even after the user starts another turn.
struct SATRealtimeReplyGate {
    private enum State { case open, suppressed, awaitingResponse }
    private var state = State.open
    private(set) var activeID: String?
    private var stoppedIDs: [String] = []

    var isOutputSuppressed: Bool { state != .open }

    mutating func setSuppressed(_ suppressed: Bool) {
        if suppressed {
            state = .suppressed
            if let activeID { rememberStopped(activeID) }
        } else if state == .suppressed {
            state = .awaitingResponse
        }
    }

    mutating func allows(_ type: String, responseID: String?) -> Bool {
        let isOutput = type.hasPrefix("response.") || type.hasPrefix("output_audio_buffer.")
        guard isOutput else { return true }
        if let responseID, stoppedIDs.contains(responseID) { return false }
        if type == "response.done", activeID == responseID { activeID = nil }
        if type == "response.created", let responseID {
            if state == .suppressed {
                rememberStopped(responseID)
                return false
            }
            activeID = responseID
            state = .open
        }
        return state == .open
    }

    private mutating func rememberStopped(_ id: String) {
        guard !stoppedIDs.contains(id) else { return }
        stoppedIDs.append(id)
        if stoppedIDs.count > 32 { stoppedIDs.removeFirst() }
    }
}
