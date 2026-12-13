import Foundation

struct SATTalkAuthorization {
    let baseURL: URL
    let bearerToken: String
    let isCurrent: @MainActor () -> Bool
    let refresh: @MainActor () async throws -> String?
    var prepare: (@MainActor (String) async throws -> String)? = nil
}

@Observable
@MainActor
final class SATTalkSessionController {
    private(set) var phase: SATTalkPhase = .idle
    private(set) var transcripts: [SATTalkTranscriptEntry] = []
    private(set) var micLevel: Float = 0
    private(set) var route: SATTalkAudioSession.Route = .receiver
    private(set) var isMuted = false
    private(set) var savingCount = 0
    private(set) var unsavedCount = 0
    private(set) var historySyncFailed = false
    private(set) var hasSavedTranscripts = false
    private(set) var connectedAt: Date?
    private(set) var callStartMarkerID: String?
    private(set) var callMarkerUnconfirmed = false
    private var pendingSaves: [String: SATTalkTranscriptEntry] = [:]
    private var saveTasks: [String: Task<Void, Never>] = [:]
    private var startupDeadline: Task<Void, Never>?
    private var callID = UUID().uuidString
    private var callStarted = ContinuousClock.now
    private var replyDeadline: Task<Void, Never>?
    private var historyStart: Task<Void, Never>?
    private var interruptTask: Task<Void, Never>?
    private var replyGeneration = 0
    private var discardReply = false
    private var freshSpeechAfterStop = false
    private(set) var replyStatus: String?
    private var speechEnded: ContinuousClock.Instant?
    private var transcriptNamespace = UUID().uuidString

    let agent: AgentSummary
    let chatSessionID: String

    private let baseURL: URL
    private var bearerToken: String
    private let isAuthorized: @MainActor () -> Bool
    private let refreshBearer: @MainActor () async throws -> String?
    private let prepareBearer: (@MainActor (String) async throws -> String)?
    private var hasStarted = false
    private let preview: Bool
    private let previewPhase: SATTalkPhase
    private let urlSession: URLSession
    private let replyWaitLimit: Duration
    private let audioSession = SATTalkAudioSession()
    private var socket: SATTalkWebSocketClient?
    private var waitingAfterPlayback = false
    private var transport: SATTalkTransport?
    private var attemptGate = SATTalkAttemptGate()
    private var startTask: Task<Void, Never>?
    private var toolCalls = SATTalkToolCallDeduplicator()
    private var transcriptLedger = SATTalkTranscriptLedger()
    private var selectedOwner: SATTalkSessionOwner?
    private var selectedTransportKind: SATTalkTransportKind?
    private var socketEventsTask: Task<Void, Never>?
    private var retiringAttempt: Task<Void, Never>?

    init(
        agent: AgentSummary,
        chatSessionID: String,
        baseURL: URL,
        bearerToken: String,
        preview: Bool = false,
        previewPhase: SATTalkPhase = .listening,
        urlSession: URLSession? = nil,
        replyWaitLimit: Duration = .seconds(20),
        isAuthorized: @escaping @MainActor () -> Bool = { true },
        prepareBearer: (@MainActor (String) async throws -> String)? = nil,
        refreshBearer: @escaping @MainActor () async throws -> String?
    ) {
        self.agent = agent
        self.chatSessionID = chatSessionID
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        self.preview = preview
        self.previewPhase = previewPhase
        self.urlSession = urlSession ?? SATURLSession.shared
        self.replyWaitLimit = replyWaitLimit
        self.refreshBearer = refreshBearer
        self.prepareBearer = prepareBearer
        self.isAuthorized = isAuthorized
        audioSession.interruptionHandler = { [weak self] interrupted in
            guard let self, interrupted, self.phase.isActive else { return }
            // Never announce Listening merely because an OS interruption ended.
            self.fail(SATTalkError.audioInterrupted)
        }
        audioSession.routeChangeHandler = { [weak self] route in
            self?.route = route
        }
    }

    // Explicit end() owns media retirement. Avoid synthesized isolated teardown when
    // SwiftUI releases the controller inside task-local storage (swiftlang/swift#88036).
    deinit {}

    func startIfNeeded() {
        guard !hasStarted else { return }
        start()
    }

    func start() {
        hasStarted = true
        startTask?.cancel()
        let attempt = attemptGate.begin()
        startTask = Task { [weak self] in
            await self?.startAttempt(attempt)
        }
    }

    #if DEBUG
    func setPreviewCaptions(_ entries: [SATTalkTranscriptEntry]) {
        guard preview else { return }
        transcripts = Array(entries.suffix(80))
    }
    #endif

    func retry() {
        SATHaptics.medium()
        start()
    }

    var canStopReply: Bool { phase == .thinking || phase == .speaking }

    func stopReply() {
        guard canStopReply, interruptTask == nil else { return }
        discardReply = true
        waitingAfterPlayback = false
        freshSpeechAfterStop = false
        replyGeneration += 1
        let attempt = attemptGate.generation
        let current = transport
        current?.setOutputSuppressed(true)
        current?.setMuted(true)
        micLevel = 0
        apply(.userSpeechStarted)
        replyStatus = "Stopping reply…"

        interruptTask = Task { [weak self] in
            guard let self else { return }
            var confirmed = await current?.cancelAgentOutput(.stop) ?? true
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
            if let socket, let owner = selectedOwner, case .client = owner {
                let payload = SATTalkControlRouting.closePayload(owner: owner, chatSessionId: chatSessionID)
                do {
                    _ = try await socket.request(action: .cancelConsults, payload: payload, owner: owner, timeout: .seconds(4))
                } catch {
                    confirmed = false
                }
            }
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
            interruptTask = nil
            guard confirmed else {
                // An unconfirmed cancellation cannot safely share the next turn.
                fail(SATTalkError.interruptionUnconfirmed)
                return
            }
            current?.setMuted(isMuted)
            replyStatus = nil
        }
    }

    func toggleMute() {
        isMuted.toggle()
        transport?.setMuted(isMuted || interruptTask != nil)
        SATHaptics.selection()
    }

    func toggleSpeaker() {
        do {
            try audioSession.useSpeaker(route != .speaker)
            SATHaptics.selection()
        } catch {
            fail(error)
        }
    }

    func end() async {
        attemptGate.cancel()
        startTask?.cancel()
        startTask = nil
        startupDeadline?.cancel()
        startupDeadline = nil
        apply(.end)
        trace(.end, .completed)
        await retireCurrentAttempt().value
        SATHaptics.medium()
    }

    func retrySaving() {
        for (id, entry) in pendingSaves where saveTasks[id] == nil {
            saveTranscript(entry, stableID: id, socket: nil, owner: nil)
        }
    }

    var hasSaveWarning: Bool { unsavedCount > 0 }

    private func trace(_ stage: SATTalkDiagnostics.Stage, _ outcome: SATTalkDiagnostics.Outcome,
                       elapsed: Duration? = nil, code: String = "none", call: String? = nil) {
        let call = call ?? callID
        let scope = SATTalkDiagnostics.scope("\(baseURL.host ?? "")/\(chatSessionID)")
        let duration = elapsed ?? callStarted.duration(to: .now)
        Task { await SATTalkDiagnostics.shared.record(call: call, scope: scope, stage: stage,
                                                     outcome: outcome, elapsed: duration, code: code) }
    }

    private func startAttempt(_ attempt: Int) async {
        guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
        await retireCurrentAttempt().value
        guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
        retiringAttempt = nil
        callID = UUID().uuidString
        callMarkerUnconfirmed = false
        callStartMarkerID = nil
        transcriptNamespace = UUID().uuidString
        callStarted = .now
        connectedAt = nil
        speechEnded = nil
        trace(.start, .started)
        waitingAfterPlayback = false
        toolCalls.reset()
        transcriptLedger.reset()
        apply(.start)

        if preview {
            guard attemptGate.isCurrent(attempt) else { return }
            apply(.permissionGranted)
            try? await Task.sleep(for: .milliseconds(500))
            guard attemptGate.isCurrent(attempt) else { return }
            phase = previewPhase
            connectedAt = Date()
            transcripts = [
                SATTalkTranscriptEntry(
                    id: "preview",
                    role: .assistant,
                    text: "Let’s make room for the work that matters. What would you like your team to take care of today?",
                    isFinal: true
                ),
            ]
            return
        }

        guard isAuthorized() else { fail(SATTalkError.ownershipChanged); return }
        let allowed = await audioSession.requestPermission()
        guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
        trace(.permission, allowed ? .completed : .failed)
        guard allowed else { fail(SATTalkError.microphoneDenied); return }
        guard isAuthorized() else { fail(SATTalkError.ownershipChanged); return }
        apply(.permissionGranted)

        startupDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard let self, self.attemptGate.isCurrent(attempt), self.connectedAt == nil else { return }
            (self.transport as? SATOpenAIWebRTCTransport)?.reportReadiness()
            self.trace(.readiness, .failed, code: "startup_deadline")
            self.fail(SATTalkError.requestTimedOut)
        }
        do {
            try audioSession.activate()
            trace(.authorization, .started)
            let refreshed: String
            if let prepareBearer { refreshed = try await prepareBearer(callID) }
            else if let token = try await refreshBearer() { refreshed = token }
            else { throw SATTalkError.ownershipChanged }
            guard isAuthorized() else { throw SATTalkError.ownershipChanged }
            trace(.authorization, .completed)
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
            bearerToken = refreshed
            let socket = SATTalkWebSocketClient(
                baseURL: baseURL,
                bearerToken: refreshed,
                session: urlSession,
                refreshBearer: refreshBearer,
                isAuthorized: isAuthorized
            )
            self.socket = socket
            let incoming = socket.connect()
            socketEventsTask = Task { [weak self] in
                do {
                    for try await message in incoming {
                        guard let self, self.attemptGate.isCurrent(attempt) else { return }
                        self.transport?.handleSocketIncoming(message)
                        if case .envelope(let envelope) = message {
                            self.handleSocketEnvelope(envelope)
                        }
                    }
                } catch {
                    guard let self, self.attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
                    self.fail(error)
                }
            }

            trace(.catalog, .started)
            let catalogEnvelope = try await socket.request(action: .catalog)
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
            guard isAuthorized() else { throw SATTalkError.ownershipChanged }
            trace(.catalog, .completed)
            let capability = try decodeCapability(catalogEnvelope)
            let kind = try SATTalkTransportSelector.select(capability: capability)
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }

            let action: SATTalkSocketAction = kind == .webRTC ? .createClient : .createRelay
            trace(.create, .started)
            let created = try await socket.request(action: action, payload: [
                "chatSessionId": .string(chatSessionID),
            ])
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else { return }
            guard isAuthorized() else { throw SATTalkError.ownershipChanged }
            trace(.create, .completed)
            let descriptor = try decodeDescriptor(created, fallback: kind)
            guard let owner = descriptor.owner else { throw SATTalkError.invalidServerMessage }
            transcriptNamespace = SATTalkDiagnostics.scope(String(describing: owner))
            selectedOwner = owner
            selectedTransportKind = kind

            let selectedTransport: SATTalkTransport
            switch kind {
            case .webRTC:
                selectedTransport = SATOpenAIWebRTCTransport(diagnostic: { [weak self] signal in
                    guard let self, self.attemptGate.isCurrent(attempt) else { return }
                    self.trace(.peer, .completed, code: signal.rawValue)
                }) { [weak self] offer, descriptor in
                    guard let self, self.attemptGate.isCurrent(attempt) else { throw CancellationError() }
                    return try await self.exchangeOffer(offer, descriptor: descriptor)
                }
            case .gatewayRelay, .providerWebSocket:
                selectedTransport = SATGatewayRelayTransport()
            }
            configure(selectedTransport, attempt: attempt)
            transport = selectedTransport
            selectedTransport.setMuted(isMuted)
            try await selectedTransport.start(descriptor: descriptor, socket: socket)
            guard attemptGate.isCurrent(attempt), !Task.isCancelled else {
                await selectedTransport.stop()
                return
            }
            // Each transport signals readiness once its media path is available.
        } catch is CancellationError {
            // A replaced attempt must never mutate the visible call.
        } catch {
            guard attemptGate.isCurrent(attempt) else { return }
            fail(error)
        }
    }

    private func configure(_ transport: SATTalkTransport, attempt: Int) {
        transport.eventHandler = { [weak self] event in
            guard let self, self.attemptGate.isCurrent(attempt) else { return }
            self.handle(event)
        }
        transport.micLevelHandler = { [weak self] level in
            guard let self, self.attemptGate.isCurrent(attempt) else { return }
            self.micLevel = self.isMuted ? 0 : level
        }
    }

    func handle(_ event: SATTalkTransportEvent) {
        guard isAuthorized() else { fail(SATTalkError.ownershipChanged); return }
        switch event {
        case .connected:
            startupDeadline?.cancel()
            startupDeadline = nil
            if connectedAt == nil {
                connectedAt = Date()
                trace(.ready, .completed)
                if !isMuted && !preview { audioSession.playCue(.ready) }
                if let socket, let owner = selectedOwner {
                    let payload = SATTalkControlRouting.closePayload(owner: owner, chatSessionId: chatSessionID)
                    let attempt = attemptGate.generation
                    historyStart = Task { [weak self] in
                        do {
                            let response = try await socket.request(action: .historyStart, payload: payload, owner: owner, timeout: .seconds(3))
                            guard let self, attemptGate.isCurrent(attempt), isAuthorized() else { return }
                            callStartMarkerID = response.resultObject?["message"]?.objectValue?["id"]?.stringValue
                        } catch {
                            guard let self, attemptGate.isCurrent(attempt), isAuthorized() else { return }
                            callMarkerUnconfirmed = true
                            trace(.save, .failed, code: "call_start_unconfirmed")
                        }
                    }
                }
            }
            apply(.connected)
        case .reconnecting: apply(.reconnecting)
        case .userSpeechStarted:
            guard interruptTask == nil, !discardReply || !isMuted else { return }
            if discardReply { freshSpeechAfterStop = true }
            if phase == .speaking {
                waitingAfterPlayback = false
                if selectedTransportKind != .webRTC {
                    let current = transport
                    Task { _ = await current?.cancelAgentOutput(.bargeIn) }
                }
                // Continuous providers can retain playback through a spoken interruption.
                return
            }
            apply(.userSpeechStarted)
        case .userSpeechEnded:
            if discardReply {
                guard freshSpeechAfterStop, interruptTask == nil else { return }
                discardReply = false
                freshSpeechAfterStop = false
                transport?.setOutputSuppressed(false)
            }
            if phase == .speaking {
                waitingAfterPlayback = true
                return
            }
            speechEnded = .now
            trace(.speechEnd, .completed)
            apply(.userSpeechEnded)
        case .agentSpeechStarted:
            guard !discardReply else { return }
            trace(.playbackStart, .completed, elapsed: speechEnded?.duration(to: .now))
            apply(.agentSpeechStarted)
        case .agentSpeechEnded:
            if phase == .speaking { apply(waitingAfterPlayback ? .userSpeechEnded : .agentSpeechEnded) }
            waitingAfterPlayback = false
        case .transcript(let entry):
            guard !discardReply || entry.role == .user else { return }
            // Presentation and persistence share one stable id, including across reload.
            let stableID = selectedTransportKind == .webRTC
                ? "voice-\(transcriptNamespace)-\(entry.role.rawValue)-\(entry.id)" : entry.id
            let caption = SATTalkTranscriptEntry(id: stableID, role: entry.role, text: entry.text,
                                                isFinal: entry.isFinal, isDelta: entry.isDelta, replacesID: entry.replacesID)
            SATTalkTranscriptMerger.merge(caption, into: &transcripts)
            let finalized = transcripts.first(where: { $0.id == stableID }) ?? caption
            if let stableID = transcriptLedger.claimFinal(finalized) {
                pendingSaves[stableID] = finalized
                saveTranscript(finalized, stableID: stableID, socket: socket, owner: selectedOwner)
            }
        case .toolCall(let call):
            guard !discardReply, toolCalls.insert(call.id) else { return }
            let attempt = attemptGate.generation
            let reply = replyGeneration
            let currentTransport = transport
            let currentSocket = socket
            let owner = selectedOwner
            Task { [weak self] in
                await self?.handleToolCall(call, attempt: attempt, reply: reply, owner: owner,
                                          socket: currentSocket, transport: currentTransport)
            }
        case .replyFailed:
            guard !discardReply else { return }
            if phase != .speaking { apply(.userSpeechStarted) }
            replyStatus = "The reply couldn’t finish. You can speak again."
        case .failure(let error):
            fail(error)
        }
    }

    private func saveTranscript(_ entry: SATTalkTranscriptEntry, stableID: String,
                                socket: SATTalkWebSocketClient?, owner: SATTalkSessionOwner?) {
        guard saveTasks[stableID] == nil else { return }
        savingCount += 1
        let saveCall = callID
        let saveStart = ContinuousClock.now
        let readyWrite = historyStart
        trace(.save, .started, call: saveCall)
        saveTasks[stableID] = Task { [weak self] in
            guard let self else { return }
            guard isAuthorized() else {
                finishSave(stableID, succeeded: false, call: saveCall, start: saveStart)
                return
            }
            // Capture the owning connection. A replacement call must not receive old speech.
            if case .client(let voiceSessionId) = owner, let socket {
                await readyWrite?.value
                guard isAuthorized() else {
                    finishSave(stableID, succeeded: false, call: saveCall, start: saveStart)
                    return
                }
                do {
                    _ = try await socket.request(action: .transcript, payload: [
                        "chatSessionId": .string(chatSessionID), "voiceSessionId": .string(voiceSessionId),
                        "entryId": .string(stableID), "role": .string(entry.role.rawValue),
                        "text": .string(entry.text), "timestamp": .number(Date().timeIntervalSince1970 * 1_000),
                    ], owner: owner)
                    pendingSaves.removeValue(forKey: stableID)
                    finishSave(stableID, succeeded: true, call: saveCall, start: saveStart)
                    return
                } catch {
                    historySyncFailed = true
                }
            }
            // Same stable id is deduplicated by the existing SAT append endpoint.
            guard isAuthorized() else {
                finishSave(stableID, succeeded: false, call: saveCall, start: saveStart)
                return
            }
            let api = TenantAPI(baseURL: baseURL, accessToken: bearerToken,
                                refreshBearer: { [weak self] in try await self?.refreshBearer() }, urlSession: urlSession)
            do {
                guard try await api.appendVoiceChatMessage(sessionId: chatSessionID, role: entry.role,
                                                          text: entry.text, stableVoiceId: stableID) != nil else {
                    throw SATTalkError.invalidServerMessage
                }
                pendingSaves.removeValue(forKey: stableID)
                finishSave(stableID, succeeded: true, call: saveCall, start: saveStart)
            } catch { finishSave(stableID, succeeded: false, call: saveCall, start: saveStart) }
        }
    }

    private func finishSave(_ stableID: String, succeeded: Bool, call: String, start: ContinuousClock.Instant) {
        if succeeded { hasSavedTranscripts = true }
        saveTasks.removeValue(forKey: stableID)
        savingCount = saveTasks.count
        unsavedCount = pendingSaves.keys.filter { saveTasks[$0] == nil }.count
        trace(.save, succeeded ? .completed : .failed, elapsed: start.duration(to: .now),
              code: succeeded ? "none" : "save_unconfirmed", call: call)
    }

    private func handleToolCall(_ call: SATTalkToolCall, attempt: Int, reply: Int, owner: SATTalkSessionOwner?,
                                socket: SATTalkWebSocketClient?, transport: SATTalkTransport?) async {
        guard attemptGate.isCurrent(attempt), isAuthorized(), reply == replyGeneration, !discardReply,
              let selectedOwner = owner, let socket else { return }
        do {
            switch selectedOwner {
            case .client(let voiceSessionId):
                let response = try await socket.request(action: .toolCall, payload: [
                    "chatSessionId": .string(chatSessionID),
                    "voiceSessionId": .string(voiceSessionId),
                    "callId": .string(call.id),
                    "name": .string(call.name),
                    "args": call.arguments,
                ], owner: selectedOwner)
                guard attemptGate.isCurrent(attempt), isAuthorized(), reply == replyGeneration, !discardReply else { return }
                let output = response.resultObject?["result"]?.stringValue ?? "The agent consult finished without a result."
                await transport?.submitClientToolResult(callID: call.id, output: output)
            case .relay:
                // The tenant executes the Gateway-issued call and returns its authoritative result.
                return
            }
        } catch {
            if case .client = selectedOwner, attemptGate.isCurrent(attempt), isAuthorized(), reply == replyGeneration, !discardReply {
                await transport?.submitClientToolResult(
                    callID: call.id,
                    output: UserFacingError.message(for: error)
                )
            }
        }
    }

    private func decodeCapability(_ envelope: SATTalkSocketEnvelope) throws -> SATTalkCapability {
        let payload = envelope.resultObject ?? [:]
        if let realtime = payload["realtime"]?.objectValue {
            let providers = (try? decode([SATTalkProvider].self, from: realtime["providers"] ?? .array([]))) ?? []
            let configured = providers.filter { provider in
                guard let value = realtimeProviderConfigured(provider.id, in: realtime) else { return true }
                return value
            }
            return SATTalkCapability(enabled: !configured.isEmpty, providers: configured)
        }
        if let talk = payload["talk"]?.objectValue {
            return try decode(SATTalkCapability.self, from: .object(talk))
        }
        return try decode(SATTalkCapability.self, from: .object(payload))
    }

    private func decodeDescriptor(
        _ envelope: SATTalkSocketEnvelope,
        fallback: SATTalkTransportKind
    ) throws -> SATTalkSessionDescriptor {
        let payload = envelope.resultObject ?? [:]
        let value = payload["session"] ?? .object(payload)
        if let descriptor = try? decode(SATTalkSessionDescriptor.self, from: value) {
            return descriptor
        }
        let voiceSessionId = payload["voiceSessionId"]?.stringValue
        let sessionId = payload["sessionId"]?.stringValue
        guard voiceSessionId != nil || sessionId != nil else { throw SATTalkError.invalidServerMessage }
        return SATTalkSessionDescriptor(
            voiceSessionId: voiceSessionId,
            sessionId: sessionId,
            transport: fallback,
            provider: payload["provider"]?.stringValue,
            clientSecret: nil,
            offerURL: payload["offerUrl"]?.stringValue,
            offerHeaders: nil,
            expiresAt: nil,
            sampleRate: nil
        )
    }

    private func decode<T: Decodable>(_ type: T.Type, from value: SATJSONValue) throws -> T {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(type, from: data)
    }

    func exchangeOffer(_ offer: String, descriptor: SATTalkSessionDescriptor) async throws -> String {
        try Task.checkCancellation()
        guard isAuthorized() else { throw SATTalkError.ownershipChanged }
        guard let offerPath = descriptor.offerURL,
              let url = URL(string: offerPath, relativeTo: baseURL)?.absoluteURL,
              url.scheme == baseURL.scheme, url.host == baseURL.host, url.port == baseURL.port,
              url.user == nil, url.password == nil else {
            throw SATTalkError.offerFailed
        }
        trace(.offer, .started)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        // SAT's authenticated broker accepts JSON, then forwards raw SDP itself.
        // This is the same contract as the web client, not a direct provider call.
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/sdp", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
        request.setValue(callID, forHTTPHeaderField: "X-SAT-Request-ID")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["offer": offer])
        let (data, response) = try await urlSession.data(for: request, delegate: SATTalkOfferRedirectGuard())
        try Task.checkCancellation()
        guard isAuthorized() else { throw SATTalkError.ownershipChanged }
        guard let http = response as? HTTPURLResponse else {
            trace(.offer, .failed, code: "offer_response_invalid")
            throw SATTalkError.offerFailed
        }
        // Broker ids are single-use. Even a 401 may come from the upstream after
        // consumption, so never automatically replay this POST or log its payload.
        guard (200..<300).contains(http.statusCode) else {
            trace(.offer, .failed, code: "http_\(http.statusCode)")
            throw SATTalkOfferFailure(httpStatus: http.statusCode)
        }
        guard let answer = String(data: data, encoding: .utf8),
              answer.hasPrefix("v=0\r\n") || answer.hasPrefix("v=0\n") else {
            trace(.offer, .failed, code: "offer_answer_invalid")
            throw SATTalkError.offerFailed
        }
        trace(.offer, .completed)
        return answer
    }

    /// Detach synchronously before awaiting network shutdown or another attempt.
    private func retireCurrentAttempt() -> Task<Void, Never> {
        if socket == nil, transport == nil, let retiringAttempt { return retiringAttempt }
        let retiringTransport = transport
        let retiringSocket = socket
        let retiringOwner = selectedOwner
        let readyWrite = historyStart
        historyStart = nil
        interruptTask?.cancel()
        interruptTask = nil
        discardReply = false
        freshSpeechAfterStop = false
        replyGeneration += 1
        replyDeadline?.cancel()
        replyDeadline = nil
        replyStatus = nil
        audioSession.stopCue()
        retiringTransport?.eventHandler = nil
        retiringTransport?.micLevelHandler = nil
        transport = nil
        socket = nil
        selectedOwner = nil
        selectedTransportKind = nil
        socketEventsTask?.cancel()
        socketEventsTask = nil
        audioSession.deactivate()
        micLevel = 0
        let custody = Task {
            await retiringTransport?.stop()
            if let retiringOwner, let retiringSocket {
                await readyWrite?.value
                do {
                    _ = try await retiringSocket.request(action: .close,
                        payload: SATTalkControlRouting.closePayload(owner: retiringOwner, chatSessionId: chatSessionID),
                        owner: retiringOwner)
                } catch {
                    if readyWrite != nil, isAuthorized() {
                        callMarkerUnconfirmed = true
                        trace(.save, .failed, code: "call_end_unconfirmed")
                    }
                }
            }
            retiringSocket?.disconnect()
        }
        retiringAttempt = custody
        return custody
    }

    private func fail(_ error: Error) {
        guard phase != .ended else { return }
        attemptGate.cancel()
        startTask?.cancel()
        startupDeadline?.cancel()
        startupDeadline = nil
        trace(.failure, .failed, code: (error as? SATTalkGatewayFailure)?.rawValue ?? (error as? SATTalkOfferFailure)?.diagnosticCode ?? SATAgentProfileDiagnostics.errorCode(error))
        apply(.failure(UserFacingError.message(for: error)))
        _ = retireCurrentAttempt()
        SATHaptics.error()
    }

    private func apply(_ event: SATTalkPhaseEvent) {
        let previous = phase
        phase = SATTalkPhaseReducer.reduce(phase, event: event)
        if event == .connected, previous != .thinking { return } // Keep the one-shot ready cue in Listening.
        guard phase != previous || event == .userSpeechStarted else { return }
        replyDeadline?.cancel()
        replyDeadline = nil
        replyStatus = nil
        audioSession.stopCue()
        guard phase == .thinking else { return }
        if !preview { audioSession.playCue(.waiting) }
        replyDeadline = Task { [weak self, replyWaitLimit] in
            do { try await Task.sleep(for: replyWaitLimit) } catch { return }
            guard let self, phase == .thinking else { return }
            audioSession.stopCue()
            replyStatus = "Still working. You can stop this reply."
        }
    }

    private func handleSocketEnvelope(_ envelope: SATTalkSocketEnvelope) {
        guard envelope.type == "event" else { return }
        if envelope.event == "protocol.error", let payload = envelope.payload {
            fail(APIError.http(
                status: 502,
                message: payload["message"]?.stringValue ?? "Voice protocol error.",
                code: payload["code"]?.stringValue
            ))
        }
    }

    private func realtimeProviderConfigured(
        _ providerID: String,
        in realtime: [String: SATJSONValue]
    ) -> Bool? {
        guard case .array(let values) = realtime["providers"] else { return nil }
        for value in values {
            guard let object = value.objectValue, object["id"]?.stringValue == providerID else { continue }
            if case .bool(let configured) = object["configured"] { return configured }
        }
        return nil
    }
}

/// Single-use broker requests must not be resent or carry audio setup data to a redirect target.
private final class SATTalkOfferRedirectGuard: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
