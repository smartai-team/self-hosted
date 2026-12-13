import Foundation

@MainActor
protocol SATTalkSocketConnection: AnyObject {
    func resume()
    func send(_ message: URLSessionWebSocketTask.Message) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

extension URLSessionWebSocketTask: SATTalkSocketConnection {}

@MainActor
final class SATTalkWebSocketClient {
    enum Incoming: Sendable {
        case envelope(SATTalkSocketEnvelope)
        case audio(Data)
    }

    private struct Pending {
        let continuation: CheckedContinuation<SATTalkSocketEnvelope, Error>
        let deadline: Task<Void, Never>
        let sender: Task<Void, Never>
    }

    private let isAuthorized: @MainActor () -> Bool
    private let baseURL: URL
    private let makeSocket: (URLRequest) -> SATTalkSocketConnection
    private var bearerToken: String
    private var task: SATTalkSocketConnection?
    private var receiveTask: Task<Void, Never>?
    private var continuation: AsyncThrowingStream<Incoming, Error>.Continuation?
    private var pending: [String: Pending] = [:]
    private var explicitlyClosed = false

    init(
        baseURL: URL,
        bearerToken: String,
        session: URLSession? = nil,
        refreshBearer: @escaping @MainActor () async throws -> String?,
        isAuthorized: @escaping @MainActor () -> Bool = { true },
        makeSocket: ((URLRequest) -> SATTalkSocketConnection)? = nil
    ) {
        self.isAuthorized = isAuthorized
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        let session = session ?? SATURLSession.shared
        self.makeSocket = makeSocket ?? { session.webSocketTask(with: $0) }
        // Authentication refresh happens before call creation in the controller. A broken
        // socket must never reconnect and strand or replay an ambiguously accepted request.
        _ = refreshBearer
    }

    func connect() -> AsyncThrowingStream<Incoming, Error> {
        explicitlyClosed = false
        return AsyncThrowingStream { continuation in
            self.continuation = continuation
            if self.task == nil { self.openSocket() }
        }
    }

    func request(
        action: SATTalkSocketAction,
        payload: [String: SATJSONValue] = [:],
        owner: SATTalkSessionOwner? = nil,
        timeout: Duration? = nil
    ) async throws -> SATTalkSocketEnvelope {
        try Task.checkCancellation()
        guard !explicitlyClosed else { throw SATTalkError.disconnected }
        if task == nil { openSocket() }
        let request = SATTalkSocketRequest(action: action, payload: payload, owner: owner)
        let budget = timeout ?? Self.timeout(for: action)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let deadline = Task { [weak self] in
                    do { try await Task.sleep(for: budget) } catch { return }
                    self?.finish(request.id, result: .failure(SATTalkError.requestTimedOut))
                }
                let sender = Task { [weak self] in
                    do { try await self?.send(request) }
                    catch { self?.finish(request.id, result: .failure(error)) }
                }
                pending[request.id] = Pending(continuation: continuation, deadline: deadline, sender: sender)
                if Task.isCancelled { finish(request.id, result: .failure(CancellationError())) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(request.id, result: .failure(CancellationError())) }
        }
    }

    static func timeout(for action: SATTalkSocketAction) -> Duration {
        switch action {
        case .close: .seconds(3)
        case .toolCall, .relaySubmitToolResult: .seconds(190)
        default: .seconds(20)
        }
    }

    func send(_ request: SATTalkSocketRequest) async throws {
        try Task.checkCancellation()
        guard isAuthorized() else { throw SATTalkError.ownershipChanged }
        guard let task, !explicitlyClosed else { throw SATTalkError.disconnected }
        let data = try SATTalkWireCodec.encode(request)
        guard let text = String(data: data, encoding: .utf8) else { throw SATTalkError.invalidServerMessage }
        try await task.send(.string(text))
    }

    func sendAudio(_ data: Data) async throws {
        try Task.checkCancellation()
        guard isAuthorized() else { throw SATTalkError.ownershipChanged }
        guard let task, !explicitlyClosed else { throw SATTalkError.disconnected }
        try await task.send(.data(data))
    }

    func disconnect() {
        explicitlyClosed = true
        receiveTask?.cancel()
        receiveTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        continuation?.finish()
        continuation = nil
        for id in Array(pending.keys) { finish(id, result: .failure(CancellationError())) }
    }

    private func openSocket() {
        guard !explicitlyClosed, isAuthorized(),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = "/api/voice/talk/socket"
        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
            continuation?.finish(throwing: APIError.invalidURL)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")
        let socket = makeSocket(request)
        task = socket
        socket.resume()
        receiveTask = Task { [weak self] in await self?.receiveLoop(socket) }
    }

    private func receiveLoop(_ socket: SATTalkSocketConnection) async {
        do {
            while !Task.isCancelled {
                let message = try await socket.receive()
                guard task === socket, !explicitlyClosed, !Task.isCancelled else { return }
                switch message {
                case .data(let data):
                    if let envelope = try? SATTalkWireCodec.decode(data) { deliver(envelope) }
                    else { continuation?.yield(.audio(data)) }
                case .string(let text):
                    guard let data = text.data(using: .utf8) else { throw SATTalkError.invalidServerMessage }
                    deliver(try SATTalkWireCodec.decode(data))
                @unknown default: throw SATTalkError.invalidServerMessage
                }
            }
        } catch {
            guard task === socket, !explicitlyClosed, !Task.isCancelled else { return }
            explicitlyClosed = true
            socket.cancel(with: .goingAway, reason: nil)
            task = nil
            continuation?.finish(throwing: APIError.transport(error))
            continuation = nil
            for id in Array(pending.keys) { finish(id, result: .failure(APIError.transport(error))) }
        }
    }

    private func finish(_ id: String, result: Result<SATTalkSocketEnvelope, Error>) {
        guard let waiting = pending.removeValue(forKey: id) else { return }
        waiting.deadline.cancel()
        waiting.sender.cancel()
        waiting.continuation.resume(with: result)
    }

    private func deliver(_ envelope: SATTalkSocketEnvelope) {
        if envelope.type == "response", let id = envelope.id {
            if let failure = SATTalkGatewayFailure.classify(envelope.error) {
                finish(id, result: .failure(failure))
            } else if envelope.ok == false || envelope.error != nil {
                finish(id, result: .failure(APIError.http(
                    status: envelope.error?.code == "UNAUTHORIZED" ? 401 : 502,
                    message: envelope.error?.message ?? "Voice request failed.",
                    code: envelope.error?.code
                )))
            } else { finish(id, result: .success(envelope)) }
            return
        }
        continuation?.yield(.envelope(envelope))
    }
}
