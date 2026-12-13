import Foundation

/// SSE client for `GET /api/workspace/onboarding-workstream/stream`.
enum OnboardingWorkstreamStream {
    static func listen(
        baseURL: URL,
        bearerToken: String,
        refreshBearer: (@MainActor () async throws -> String?)? = nil,
        onUpdate: @MainActor @Sendable (OnboardingWorkstreamState) -> Void
    ) async {
        do {
            try await listenOnce(
                baseURL: baseURL,
                bearerToken: bearerToken,
                refreshBearer: refreshBearer,
                onUpdate: onUpdate
            )
        } catch {
            // Stream ended or failed — caller may restart via polling refresh.
        }
    }

    private static func listenOnce(
        baseURL: URL,
        bearerToken: String,
        refreshBearer: (@MainActor () async throws -> String?)?,
        onUpdate: @MainActor @Sendable (OnboardingWorkstreamState) -> Void,
        retriedUnauthorized: Bool = false
    ) async throws {
        guard let url = URL(string: "/api/workspace/onboarding-workstream/stream", relativeTo: baseURL) else {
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
                    onUpdate: onUpdate,
                    retriedUnauthorized: true
                )
                return
            }
        }
        guard let http = response as? HTTPURLResponse, http.statusCode < 400 else {
            throw APIError.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Workstream stream failed", code: nil)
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
                guard eventName == "state", !dataLines.isEmpty,
                      let data = dataLines.joined(separator: "\n").data(using: .utf8)
                else { continue }
                struct Payload: Decodable {
                    let ok: Bool
                    let workstream: OnboardingWorkstreamState
                }
                if let payload = try? JSONDecoder.api.decode(Payload.self, from: data), payload.ok {
                    await MainActor.run { onUpdate(payload.workstream) }
                }
            }
        }
    }
}
