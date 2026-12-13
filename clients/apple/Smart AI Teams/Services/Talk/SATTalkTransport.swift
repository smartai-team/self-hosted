import Foundation

enum SATTalkInterruption: String {
    case stop = "user-stopped"
    case bargeIn = "barge-in"
}

@MainActor
protocol SATTalkTransport: AnyObject {
    var eventHandler: ((SATTalkTransportEvent) -> Void)? { get set }
    var micLevelHandler: ((Float) -> Void)? { get set }
    func start(descriptor: SATTalkSessionDescriptor, socket: SATTalkWebSocketClient) async throws
    func handleSocketIncoming(_ incoming: SATTalkWebSocketClient.Incoming)
    func setMuted(_ muted: Bool)
    func setOutputSuppressed(_ suppressed: Bool)
    func cancelAgentOutput(_ reason: SATTalkInterruption) async -> Bool
    func submitClientToolResult(callID: String, output: String) async
    func stop() async
}

extension SATTalkTransport {
    func handleSocketIncoming(_ incoming: SATTalkWebSocketClient.Incoming) {}
    func submitClientToolResult(callID: String, output: String) async {}
}

enum SATTalkTransportEvent: Sendable {
    case connected
    case reconnecting
    case userSpeechStarted
    case userSpeechEnded
    case agentSpeechStarted
    case agentSpeechEnded
    case transcript(SATTalkTranscriptEntry)
    case toolCall(SATTalkToolCall)
    case replyFailed
    case failure(Error)
}
