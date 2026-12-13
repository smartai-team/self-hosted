import Foundation

enum SATJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: SATJSONValue])
    case array([SATJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: SATJSONValue].self) { self = .object(value) }
        else if let value = try? container.decode([SATJSONValue].self) { self = .array(value) }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value") }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var objectValue: [String: SATJSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }
}

struct SATTalkCapabilityResponse: Codable, Equatable, Sendable {
    let ok: Bool
    let enabled: Bool?
    let realtimeEnabled: Bool?
    let realtimeReason: String?
    let talk: SATTalkCapability?

    var resolvedCapability: SATTalkCapability {
        if let talk { return talk }
        return SATTalkCapability(
            enabled: realtimeEnabled == true,
            providers: [],
            reason: realtimeReason,
            transports: nil
        )
    }
}

struct SATTalkCapability: Codable, Equatable, Sendable {
    let enabled: Bool
    let providers: [SATTalkProvider]
    let reason: String?
    let transports: [SATTalkTransportKind]?

    init(
        enabled: Bool,
        providers: [SATTalkProvider],
        reason: String? = nil,
        transports: [SATTalkTransportKind]? = nil
    ) {
        self.enabled = enabled
        self.providers = providers
        self.reason = reason
        self.transports = transports
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        transports = try container.decodeIfPresent([SATTalkTransportKind].self, forKey: .transports)
        if let structured = try? container.decode([SATTalkProvider].self, forKey: .providers) {
            providers = structured
        } else {
            let names = (try? container.decode([String].self, forKey: .providers)) ?? []
            providers = names.map { SATTalkProvider(id: $0, transports: nil, model: nil) }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, providers, reason, transports
    }
}

struct SATTalkProvider: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let transports: [SATTalkTransportKind]?
    let model: String?
}

enum SATTalkTransportKind: String, Codable, CaseIterable, Sendable {
    case webRTC = "webrtc"
    case gatewayRelay = "gateway-relay"
    case providerWebSocket = "provider-websocket"
}

enum SATTalkTransportSelector {
    static func select(capability: SATTalkCapability) throws -> SATTalkTransportKind {
        guard capability.enabled else {
            throw SATTalkError.unavailable(capability.reason)
        }
        let advertised = Set(
            (capability.transports ?? []) +
            capability.providers.flatMap { $0.transports ?? [] }
        )
        if advertised.contains(.webRTC) { return .webRTC }
        if advertised.contains(.gatewayRelay) { return .gatewayRelay }
        if advertised.contains(.providerWebSocket) { return .gatewayRelay }
        // Older gateway catalogs only name providers. Prefer the universally proxied relay.
        if !capability.providers.isEmpty { return .gatewayRelay }
        throw SATTalkError.unavailable(capability.reason)
    }
}

enum SATTalkSocketAction: String, Codable, CaseIterable, Sendable {
    case catalog
    case createClient
    case createRelay
    case toolCall
    case cancelConsults
    case steer
    case transcript
    case historyStart
    case close
    case relaySubmitToolResult
    case relayCancelOutput
    case relayAcknowledgeMark
    case relayCancelTurn

    func method(owner: SATTalkSessionOwner? = nil) throws -> String {
        switch self {
        case .catalog: "talk.catalog"
        case .createClient: "talk.client.create"
        case .createRelay: "talk.session.create"
        case .toolCall: "talk.client.toolCall"
        case .cancelConsults: "talk.client.cancelConsults"
        case .transcript: "talk.client.transcript"
        case .historyStart: "talk.history.start"
        case .relaySubmitToolResult: "talk.session.submitToolResult"
        case .relayCancelOutput: "talk.session.cancelOutput"
        case .relayAcknowledgeMark: "talk.session.acknowledgeMark"
        case .relayCancelTurn: "talk.session.cancelTurn"
        case .steer:
            switch owner {
            case .client: "talk.client.steer"
            case .relay: "talk.session.steer"
            case nil: throw SATTalkError.invalidServerMessage
            }
        case .close:
            switch owner {
            case .client: "talk.client.close"
            case .relay: "talk.session.close"
            case nil: throw SATTalkError.invalidServerMessage
            }
        }
    }
}

enum SATTalkCallEvent: String, Codable {
    case started, ended

    var label: String { self == .started ? "Voice call started" : "Voice call ended" }
    var symbol: String { self == .started ? "phone.fill" : "phone.down.fill" }
}

enum SATTalkSessionOwner: Equatable, Sendable {
    case client(voiceSessionId: String)
    case relay(sessionId: String)
}

enum SATTalkControlRouting {
    static func closePayload(owner: SATTalkSessionOwner, chatSessionId: String) -> [String: SATJSONValue] {
        switch owner {
        case .client(let voiceSessionId):
            [
                "chatSessionId": .string(chatSessionId),
                "voiceSessionId": .string(voiceSessionId),
            ]
        case .relay(let sessionId):
            ["sessionId": .string(sessionId)]
        }
    }

    static func shouldWriteClientTranscript(owner: SATTalkSessionOwner?) -> Bool {
        if case .client = owner { return true }
        return false
    }
}

struct SATTalkSocketRequest: Encodable, Equatable, Sendable {
    let id: String
    let action: SATTalkSocketAction
    let payload: [String: SATJSONValue]
    let owner: SATTalkSessionOwner?

    init(
        id: String = UUID().uuidString,
        action: SATTalkSocketAction,
        payload: [String: SATJSONValue] = [:],
        owner: SATTalkSessionOwner? = nil
    ) {
        self.id = id
        self.action = action
        self.payload = payload
        self.owner = owner
    }

    private enum CodingKeys: String, CodingKey {
        case type, id, method, params
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("request", forKey: .type)
        try container.encode(id, forKey: .id)
        try container.encode(action.method(owner: owner), forKey: .method)
        try container.encode(payload, forKey: .params)
    }
}

struct SATTalkWireError: Codable, Equatable, Sendable {
    let code: String
    let message: String
}

/// Known gateway failures become actionable copy and stable diagnostics, never raw payloads.
enum SATTalkGatewayFailure: String, LocalizedError {
    case connectionTimedOut = "gateway_connection_timeout"
    case requestTimedOut = "gateway_request_timeout"

    static func classify(_ error: SATTalkWireError?) -> Self? {
        guard let error, error.code == "GATEWAY_ERROR" else { return nil }
        if ["Gateway WS connect timeout", "Gateway WS connect challenge timeout", "Gateway WS handshake timeout"].contains(error.message) {
            return .connectionTimedOut
        }
        if error.message.hasPrefix("Gateway WS request timeout: ") { return .requestTimedOut }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .connectionTimedOut: "Your workspace’s voice connection timed out. Try again once your agent is ready."
        case .requestTimedOut: "Your workspace’s voice request timed out. Check chat before retrying any work."
        }
    }
}


struct SATTalkSocketEnvelope: Decodable, Equatable, Sendable {
    let type: String
    let id: String?
    let ok: Bool?
    let event: String?
    let result: SATJSONValue?
    let payload: [String: SATJSONValue]?
    let error: SATTalkWireError?

    var resultObject: [String: SATJSONValue]? { result?.objectValue }
}

enum SATTalkWireCodec {
    static let encoder = JSONEncoder()
    static let decoder = JSONDecoder()

    static func encode(_ request: SATTalkSocketRequest) throws -> Data {
        try encoder.encode(request)
    }

    static func decode(_ data: Data) throws -> SATTalkSocketEnvelope {
        try decoder.decode(SATTalkSocketEnvelope.self, from: data)
    }
}

struct SATTalkRelayAudioFormat: Codable, Equatable, Sendable {
    let inputEncoding: String
    let outputEncoding: String
    let inputSampleRateHz: Double
    let outputSampleRateHz: Double
}

struct SATTalkSessionDescriptor: Codable, Equatable, Sendable {
    let voiceSessionId: String?
    let sessionId: String?
    let controlOwner: String?
    let transport: SATTalkTransportKind
    let provider: String?
    let clientSecret: String?
    let offerURL: String?
    let offerHeaders: [String: String]?
    let expiresAt: Double?
    let sampleRate: Double?
    let audio: SATTalkRelayAudioFormat?

    var owner: SATTalkSessionOwner? {
        if let voiceSessionId, !voiceSessionId.isEmpty { return .client(voiceSessionId: voiceSessionId) }
        if let sessionId, !sessionId.isEmpty { return .relay(sessionId: sessionId) }
        return nil
    }

    init(
        voiceSessionId: String? = nil,
        sessionId: String? = nil,
        controlOwner: String? = nil,
        transport: SATTalkTransportKind,
        provider: String? = nil,
        clientSecret: String? = nil,
        offerURL: String? = nil,
        offerHeaders: [String: String]? = nil,
        expiresAt: Double? = nil,
        sampleRate: Double? = nil,
        audio: SATTalkRelayAudioFormat? = nil
    ) {
        self.voiceSessionId = voiceSessionId
        self.sessionId = sessionId
        self.controlOwner = controlOwner
        self.transport = transport
        self.provider = provider
        self.clientSecret = clientSecret
        self.offerURL = offerURL
        self.offerHeaders = offerHeaders
        self.expiresAt = expiresAt
        self.audio = audio
        self.sampleRate = sampleRate
    }

    private enum CodingKeys: String, CodingKey {
        case voiceSessionId, sessionId, controlOwner, transport, provider, clientSecret
        case offerURL = "offerUrl"
        case offerHeaders, expiresAt, sampleRate, audio
    }
}

struct SATTalkTranscriptEntry: Identifiable, Equatable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    let id: String
    let role: Role
    var text: String
    var isFinal: Bool
    var isDelta: Bool = false
    var replacesID: String? = nil
}

struct SATAppendVoiceMessageResponse: Decodable {
    let ok: Bool?
    let session: ChatSession?
    let message: ChatMessageRecord?
}

struct SATTalkToolCall: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let arguments: SATJSONValue
}

struct SATTalkToolCallDeduplicator: Sendable {
    private(set) var seen = Set<String>()

    mutating func insert(_ callID: String) -> Bool {
        seen.insert(callID).inserted
    }

    mutating func reset() {
        seen.removeAll()
    }
}

struct SATTalkTranscriptLedger: Sendable {
    private(set) var finalizedIDs = Set<String>()

    mutating func stableID(for entry: SATTalkTranscriptEntry) -> String {
        let trimmed = entry.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !trimmed.hasSuffix("-live") { return trimmed }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in "\(entry.role.rawValue)\u{0}\(entry.text)".utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return "voice-\(entry.role.rawValue)-\(String(hash, radix: 16))"
    }

    mutating func claimFinal(_ entry: SATTalkTranscriptEntry) -> String? {
        guard entry.isFinal else { return nil }
        let id = stableID(for: entry)
        return finalizedIDs.insert(id).inserted ? id : nil
    }

    mutating func reset() {
        finalizedIDs.removeAll()
    }
}

enum SATTalkPhase: Equatable, Sendable {
    case idle
    case requestingPermission
    case connecting
    case listening
    case thinking
    case speaking
    case reconnecting
    case failed(String)
    case ended

    var isActive: Bool {
        switch self {
        case .requestingPermission, .connecting, .listening, .thinking, .speaking, .reconnecting: true
        default: false
        }
    }
}

enum SATTalkPhaseEvent: Equatable, Sendable {
    case start
    case permissionGranted
    case connected
    case userSpeechStarted
    case userSpeechEnded
    case agentSpeechStarted
    case agentSpeechEnded
    case reconnecting
    case failure(String)
    case retry
    case end
}

enum SATTalkPhaseReducer {
    static func reduce(_ phase: SATTalkPhase, event: SATTalkPhaseEvent) -> SATTalkPhase {
        if phase == .ended, event != .start { return .ended }
        if case .failed = phase, event != .start, event != .retry, event != .end { return phase }
        switch event {
        case .start: return .requestingPermission
        case .permissionGranted: return .connecting
        case .connected: return .listening
        case .userSpeechStarted: return .listening
        case .userSpeechEnded: return .thinking
        case .agentSpeechStarted: return .speaking
        case .agentSpeechEnded: return .listening
        case .reconnecting: return .reconnecting
        case .failure(let message): return .failed(message)
        case .retry: return phase == .ended ? .ended : .requestingPermission
        case .end: return .ended
        }
    }
}

struct SATTalkAttemptGate: Sendable {
    private(set) var generation = 0

    mutating func begin() -> Int {
        generation += 1
        return generation
    }

    mutating func cancel() {
        generation += 1
    }

    func isCurrent(_ attempt: Int) -> Bool {
        attempt == generation
    }
}

enum SATTalkError: LocalizedError, Equatable {
    case unavailable(String?)
    case microphoneDenied
    case disconnected
    case invalidServerMessage
    case unsupportedTransport
    case offerFailed
    case requestTimedOut
    case providerFailed
    case interruptionUnconfirmed
    case audioInterrupted
    case ownershipChanged

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason ?? "Live Talk isn’t available for this agent yet."
        case .microphoneDenied: "Microphone access is off. Allow it in Settings to start a call."
        case .disconnected: "The private voice connection ended unexpectedly."
        case .invalidServerMessage: "The voice service sent an unreadable response."
        case .unsupportedTransport: "This workspace doesn’t offer a supported voice connection."
        case .offerFailed: "Voice couldn’t connect. Try again or continue in chat."
        case .requestTimedOut: "The voice connection took too long. Try again or continue in chat."
        case .providerFailed: "The voice service interrupted the call. Try again or continue in chat."
        case .interruptionUnconfirmed: "Couldn’t confirm that the reply stopped. Try voice again or continue in chat."
        case .audioInterrupted: "Audio was interrupted. Tap Retry when you’re ready to continue."
        case .ownershipChanged: "Your account or workspace changed. Start a new call from your current chat."
        }
    }
}


enum SATTalkTranscriptMerger {
    static func merge(_ incoming: SATTalkTranscriptEntry, into entries: inout [SATTalkTranscriptEntry]) {
        if incoming.isFinal, let provisional = incoming.replacesID, provisional != incoming.id,
           let index = entries.firstIndex(where: { $0.id == provisional && $0.role == incoming.role && !$0.isFinal }) {
            if entries.contains(where: { $0.id == incoming.id && $0.isFinal }) { entries.remove(at: index) }
            else { entries[index] = incoming }
            return
        }
        if let index = entries.firstIndex(where: { $0.id == incoming.id && $0.role == incoming.role }) {
            guard !entries[index].isFinal else { return }
            entries[index].text = incoming.isDelta ? entries[index].text + incoming.text : incoming.text
            entries[index].isFinal = incoming.isFinal
        } else { entries.append(incoming) }
        if entries.count > 80 { entries.removeFirst(entries.count - 80) }
    }
}

/// SAT may forward a provider's rejection status. It does not establish expired SAT login.
struct SATTalkOfferFailure: LocalizedError, Equatable {
    let httpStatus: Int
    var diagnosticCode: String { "voice_offer_http_\(httpStatus)" }
    var errorDescription: String? { "Voice couldn’t connect. Try again or continue in chat." }
}
