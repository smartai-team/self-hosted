import Foundation
import CryptoKit

/// Bounded, local Debug diagnostics. No tokens, payloads, names or identity text.
actor SATAgentProfileDiagnostics {
    static let shared = SATAgentProfileDiagnostics()
    private let boot = UUID().uuidString
    private var entries: [[String: String]] = []

    static func scope(_ url: URL) -> String {
        // Hash only the tenant origin; omit URL user info, query and fragment.
        let origin = "\(url.scheme ?? "https")://\(url.host?.lowercased() ?? ""):\(url.port ?? (url.scheme == "http" ? 80 : 443))"
        return SHA256.hash(data: Data(origin.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func record(stage: String, outcome: String, request: String, scope: String, elapsed: Double = 0, fields: [String: String] = [:]) {
        #if DEBUG
        let now = Date().timeIntervalSince1970
        let location = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("agent-profile-diagnostics.json")
        if entries.isEmpty, let data = try? Data(contentsOf: location),
           let old = try? JSONDecoder().decode([[String: String]].self, from: data) { entries = old }
        entries = entries.filter { now - (Double($0["time"] ?? "") ?? 0) < 86_400 }
        var event = fields
        event.merge(["stage": stage, "outcome": outcome, "request": request, "scope": scope,
                     "boot": boot, "time": String(now), "elapsedMs": String(Int(elapsed * 1_000)),
                     "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "local"], uniquingKeysWith: { _, new in new })
        entries.append(event)
        entries = Array(entries.suffix(128))
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: location, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { SATLog.error("Profile diagnostic storage failed code=\((error as NSError).code)") }
        #endif
    }

    static func elapsed(since start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now)
        return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Only media families are diagnostic, never arbitrary response header values.
    static func mediaKind(_ mime: String?) -> String {
        if mime?.hasPrefix("image/") == true { return "image" }
        if mime?.hasPrefix("video/") == true { return "video" }
        return mime == nil ? "missing" : "other"
    }

    static func errorCode(_ error: Error) -> String {
        let cause: Error
        if case APIError.transport(let nested) = error { cause = nested } else { cause = error }
        let ns = cause as NSError
        if cause is CancellationError || (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled) { return "cancelled" }
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return "timeout"
            case NSURLErrorNotConnectedToInternet: return "offline"
            case NSURLErrorNetworkConnectionLost: return "connection_lost"
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "dns"
            case NSURLErrorCannotConnectToHost: return "connection_refused"
            default: return "transport_\(ns.code)"
            }
        }
        if let api = error as? APIError {
            switch api {
            case .decode: return "decode"
            case .invalidURL: return "invalid_url"
            case .http(let status, _, _): return "http_\(status)"
            case .transport(let cause): return "transport_\((cause as NSError).code)"
            }
        }
        return error is CancellationError ? "cancelled" : "unknown_\((error as NSError).code)"
    }
}
