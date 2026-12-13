import Foundation

enum SATWorkspaceWakeError: LocalizedError {
    case notAccepted(retryAfter: TimeInterval)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .notAccepted: return "Your workspace is starting. Please wait a moment."
        case .timedOut: return "Your workspace is taking longer than expected to open. Try again in a moment."
        }
    }

    /// Only the boot proxy's explicit rejection permits replaying the exchange.
    static func refusal(status: Int, data: Data, retryAfter: String?, requestAcceptedHeader: String? = nil, now: Date = Date()) -> Self? {
        struct Rejection: Decodable {
            let code: String?
            let retryable: Bool?
            let requestAccepted: Bool?
        }
        guard status == 503, requestAcceptedHeader == "false",
              let body = try? JSONDecoder().decode(Rejection.self, from: data),
              body.code == "RUNTIME_STARTING", body.retryable == true, body.requestAccepted == false else { return nil }
        var delay: TimeInterval = 2
        if let retryAfter {
            if let seconds = Double(retryAfter), seconds.isFinite, seconds >= 0 {
                delay = seconds
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                if let date = formatter.date(from: retryAfter) { delay = max(0, date.timeIntervalSince(now)) }
            }
        }
        return .notAccepted(retryAfter: max(0.5, delay))
    }
}

/// Monotonic, cancellable and local to workspace opening. Never retries a
/// transport failure, arbitrary 5xx, accepted request or authentication failure.
struct SATWorkspaceWakePolicy {
    var maximumDuration: TimeInterval = 60
    var maximumAttempts = 30
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var sleep: (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }

    @MainActor
    func run<T>(onWaiting: (Int) -> Void = { _ in }, request: (TimeInterval, Int) async throws -> T) async throws -> T {
        let started = now()
        for attempt in 1...max(1, maximumAttempts) {
            try Task.checkCancellation()
            let remaining = maximumDuration - (now() - started)
            guard remaining > 0 else { throw SATWorkspaceWakeError.timedOut }
            do {
                return try await request(min(15, remaining), attempt)
            } catch SATWorkspaceWakeError.notAccepted(let delay) {
                let remaining = maximumDuration - (now() - started)
                guard attempt < maximumAttempts, delay < remaining else { throw SATWorkspaceWakeError.timedOut }
                onWaiting(attempt)
                try await sleep(delay)
            }
        }
        throw SATWorkspaceWakeError.timedOut
    }
}
