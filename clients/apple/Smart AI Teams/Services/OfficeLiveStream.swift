import Foundation

/// SSE client for `GET /api/office/live/stream`.
enum OfficeLiveStream {
    static func listen(
        baseURL: URL,
        bearerToken: String,
        refreshBearer: (@MainActor () async throws -> String?)? = nil,
        onSync: @MainActor @Sendable () -> Void,
        onHeartbeat: @MainActor @Sendable () -> Void = {}
    ) async {
        do {
            try await listenOnce(
                baseURL: baseURL,
                bearerToken: bearerToken,
                refreshBearer: refreshBearer,
                onSync: onSync,
                onHeartbeat: onHeartbeat
            )
        } catch {
            // Stream ended — widget refresh falls back to manual pull-to-refresh.
        }
    }

    private static func listenOnce(
        baseURL: URL,
        bearerToken: String,
        refreshBearer: (@MainActor () async throws -> String?)?,
        onSync: @MainActor @Sendable () -> Void,
        onHeartbeat: @MainActor @Sendable () -> Void,
        retriedUnauthorized: Bool = false
    ) async throws {
        guard let url = URL(string: "/api/office/live/stream", relativeTo: baseURL) else {
            throw APIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        req.setValue(AppConfig.clientHeader, forHTTPHeaderField: "X-SAT-Client")

        let (bytes, response) = try await SATURLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode == 401, !retriedUnauthorized, let refreshBearer {
            if let newToken = try await refreshBearer() {
                try await listenOnce(
                    baseURL: baseURL,
                    bearerToken: newToken,
                    refreshBearer: refreshBearer,
                    onSync: onSync,
                    onHeartbeat: onHeartbeat,
                    retriedUnauthorized: true
                )
                return
            }
        }
        guard let http = response as? HTTPURLResponse, http.statusCode < 400 else {
            throw APIError.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Office stream failed", code: nil)
        }

        var eventName = ""
        var dataLines: [String] = []

        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
            } else if line.isEmpty {
                defer {
                    eventName = ""
                    dataLines = []
                }
                switch eventName {
                case "sync":
                    let payload = dataLines.joined(separator: "\n")
                    if payload.contains("\"reason\":\"tick\"") { continue }
                    await MainActor.run { onSync() }
                case "heartbeat", "hello":
                    await MainActor.run { onHeartbeat() }
                default:
                    continue
                }
            }
        }
    }
}
