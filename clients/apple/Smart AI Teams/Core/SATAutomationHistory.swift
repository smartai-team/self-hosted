import Foundation

struct SATAutomationHistorySample: Equatable {
    var jobId: String
    var at: String
    var outcome: String?
}

struct SATAutomationDayBucket: Equatable, Identifiable {
    var day: String
    var succeeded: Int
    var failed: Int
    var skipped: Int
    var running: Int

    var id: String { day }
    var drawnTotal: Int { succeeded + failed + running }
}

enum SATAutomationHistory {
    static func buckets(
        samples: [SATAutomationHistorySample],
        days: Int = 30,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [SATAutomationDayBucket] {
        let keys = dayKeys(count: days, now: now, calendar: calendar)
        var map = Dictionary(uniqueKeysWithValues: keys.map {
            ($0, SATAutomationDayBucket(day: $0, succeeded: 0, failed: 0, skipped: 0, running: 0))
        })
        for sample in samples {
            guard let date = SATDateFormat.parseISO(sample.at) else { continue }
            let key = dayKey(date, calendar: calendar)
            guard var bucket = map[key] else { continue }
            switch classified(sample.outcome) {
            case .succeeded: bucket.succeeded += 1
            case .failed: bucket.failed += 1
            case .skipped: bucket.skipped += 1
            case .running: bucket.running += 1
            }
            map[key] = bucket
        }
        return keys.compactMap { map[$0] }
    }

    static func bucketsByJob(
        samples: [SATAutomationHistorySample],
        days: Int = 30,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [String: [SATAutomationDayBucket]] {
        var grouped: [String: [SATAutomationHistorySample]] = [:]
        for sample in samples {
            let key = sample.jobId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            grouped[key, default: []].append(sample)
        }
        return grouped.mapValues { buckets(samples: $0, days: days, now: now, calendar: calendar) }
    }

    static func totals(_ buckets: [SATAutomationDayBucket]) -> (succeeded: Int, failed: Int, running: Int) {
        buckets.reduce(into: (succeeded: 0, failed: 0, running: 0)) { acc, bucket in
            acc.succeeded += bucket.succeeded
            acc.failed += bucket.failed
            acc.running += bucket.running
        }
    }

    /// Weekly ticks from the latest day, plus the first day when it is not crowded.
    static func tickIndices(length: Int, step: Int = 7) -> [Int] {
        guard length > 0 else { return [] }
        if length == 1 { return [0] }
        var ticks = Set<Int>()
        var index = length - 1
        while index >= 0 {
            ticks.insert(index)
            index -= step
        }
        if let firstTick = ticks.min(), firstTick > 2 {
            ticks.insert(0)
        }
        return ticks.sorted()
    }

    static func chartDayLabel(_ dayKey: String, calendar: Calendar = .current) -> String {
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else { return dayKey }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return dayKey }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func samples(
        runs: [PulseRunRecord],
        liveJobIds: some Sequence<String>,
        now: Date = Date()
    ) -> [SATAutomationHistorySample] {
        var samples = runs.compactMap { run -> SATAutomationHistorySample? in
            guard let at = run.finishedAt ?? run.createdAt ?? run.startedAt else { return nil }
            return SATAutomationHistorySample(jobId: run.jobId ?? "", at: at, outcome: run.outcome)
        }
        let stamp = SATDateFormat.encodeISO(now)
        for jobId in liveJobIds {
            let trimmed = jobId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            samples.append(SATAutomationHistorySample(jobId: trimmed, at: stamp, outcome: "running"))
        }
        return samples
    }

    private enum OutcomeClass {
        case succeeded
        case failed
        case skipped
        case running
    }

    private static func classified(_ outcome: String?) -> OutcomeClass {
        switch (outcome ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ok", "completed", "succeeded":
            return .succeeded
        case "error", "failed":
            return .failed
        case "skipped", "cancelled", "canceled":
            return .skipped
        default:
            return .running
        }
    }

    private static func dayKeys(count: Int, now: Date, calendar: Calendar) -> [String] {
        let total = max(1, min(366, count))
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        var keys: [String] = []
        keys.reserveCapacity(total)
        for offset in stride(from: total - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: noon) else { continue }
            keys.append(dayKey(day, calendar: calendar))
        }
        return keys
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
