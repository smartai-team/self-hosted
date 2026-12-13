import Foundation

/// SSE client for `GET /api/chat/runs/:runId/stream` — mirrors web ChatPage timeouts.
enum ChatSSEClient {
    static func stream(
        baseURL: URL,
        runId: String,
        bearerToken: String,
        refreshBearer: (@MainActor () async throws -> String?)? = nil,
        onEvent: @MainActor @Sendable (ChatRunEvent) -> Void
    ) async throws {
        try await streamOnce(
            baseURL: baseURL,
            runId: runId,
            bearerToken: bearerToken,
            refreshBearer: refreshBearer,
            onEvent: onEvent
        )
    }

    private static func streamOnce(
        baseURL: URL,
        runId: String,
        bearerToken: String,
        refreshBearer: (@MainActor () async throws -> String?)?,
        onEvent: @MainActor @Sendable (ChatRunEvent) -> Void,
        retriedUnauthorized: Bool = false
    ) async throws {
        guard let url = URL(string: "/api/chat/runs/\(SATPathEncoding.encodePathComponent(runId))/stream?cursor=0", relativeTo: baseURL) else {
            throw APIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        req.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")

        let firstEventDeadline: UInt64 = 45_000_000_000
        let started = DispatchTime.now()

        let (bytes, response) = try await SATURLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode == 401, !retriedUnauthorized, let refreshBearer {
            if let newToken = try await refreshBearer() {
                try await streamOnce(
                    baseURL: baseURL,
                    runId: runId,
                    bearerToken: newToken,
                    refreshBearer: refreshBearer,
                    onEvent: onEvent,
                    retriedUnauthorized: true
                )
                return
            }
        }
        guard let http = response as? HTTPURLResponse, http.statusCode < 400 else {
            throw APIError.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Stream failed", code: nil)
        }

        var gotRunEvent = false
        var eventName = ""
        var dataLines: [String] = []

        for try await line in bytes.lines {
            if !gotRunEvent, DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds > firstEventDeadline {
                throw APIError.transport(NSError(domain: "ChatSSE", code: 1, userInfo: [NSLocalizedDescriptionKey: "Stream timeout waiting for events"]))
            }
            if line.hasPrefix("event:") {
                eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
            } else if line.isEmpty {
                if eventName == "run_event", !dataLines.isEmpty,
                   let data = dataLines.joined(separator: "\n").data(using: .utf8) {
                    if let ev = try? JSONDecoder.api.decode(ChatRunEvent.self, from: data) {
                        gotRunEvent = true
                        await MainActor.run { onEvent(ev) }
                        if ev.kind == "done" || ev.kind == "error" { return }
                    }
                }
                eventName = ""
                dataLines = []
            }
        }

        // A partial stream may contain progress but still lack a terminal event.
        // Poll the already accepted run to learn its outcome.
        throw URLError(.networkConnectionLost)
    }
}
