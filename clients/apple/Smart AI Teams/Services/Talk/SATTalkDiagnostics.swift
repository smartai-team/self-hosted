import CryptoKit
import Foundation

/// Sanitized, bounded device diagnostics. Never pass provider payloads or transcript text here.
actor SATTalkDiagnostics {
    static let shared = SATTalkDiagnostics()
    enum Stage: String { case peer, readiness, start, permission, authorization, sessionValidation, tokenRefresh, catalog, create, offer, ready, speechEnd, playbackStart, save, end, failure }
    enum Outcome: String { case started, completed, failed, cancelled }
    private let boot = UUID().uuidString
    private var entries: [[String: String]] = []

    static func scope(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func record(call: String, scope: String, stage: Stage, outcome: Outcome,
                elapsed: Duration = .zero, code: String = "none") {
        let now = Date().timeIntervalSince1970
        let location = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("voice-diagnostics.json")
        if entries.isEmpty, let data = try? Data(contentsOf: location),
           let old = try? JSONDecoder().decode([[String: String]].self, from: data) { entries = old }
        entries = entries.filter { now - (Double($0["time"] ?? "") ?? 0) < 86_400 }
        let milliseconds = elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000
        entries.append(["call": call, "scope": scope, "boot": boot, "time": String(now),
                        "stage": stage.rawValue, "outcome": outcome.rawValue,
                        "elapsedMs": String(milliseconds), "code": code,
                        "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "local"])
        entries = Array(entries.suffix(128))
        do {
            try JSONEncoder().encode(entries).write(to: location, options: [.atomic, .completeFileProtection])
            var url = location
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch { SATLog.error("Voice diagnostic storage failed code=\((error as NSError).code)") }
    }
}
