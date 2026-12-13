import XCTest
@testable import Smart_AI_Teams

final class SATAutomationHistoryTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ isoDay: String, hour: Int = 12) -> Date {
        var parts = DateComponents()
        let bits = isoDay.split(separator: "-").map { Int($0)! }
        parts.year = bits[0]
        parts.month = bits[1]
        parts.day = bits[2]
        parts.hour = hour
        parts.timeZone = TimeZone(secondsFromGMT: 0)
        return calendar.date(from: parts)!
    }

    func testBucketsCountThirtyDaysAndClassifyOutcomes() {
        let now = date("2026-09-26")
        let samples = [
            SATAutomationHistorySample(jobId: "pulse-main", at: SATDateFormat.encodeISO(date("2026-09-26", hour: 8)), outcome: "ok"),
            SATAutomationHistorySample(jobId: "pulse-main", at: SATDateFormat.encodeISO(date("2026-09-26", hour: 9)), outcome: "completed"),
            SATAutomationHistorySample(jobId: "daily-ops", at: SATDateFormat.encodeISO(date("2026-09-25", hour: 9)), outcome: "error"),
            SATAutomationHistorySample(jobId: "pulse-main", at: SATDateFormat.encodeISO(date("2026-09-24", hour: 9)), outcome: "skipped"),
            SATAutomationHistorySample(jobId: "pulse-main", at: SATDateFormat.encodeISO(date("2026-08-01", hour: 9)), outcome: "ok"),
            SATAutomationHistorySample(jobId: "pulse-main", at: SATDateFormat.encodeISO(now), outcome: "running"),
        ]

        let buckets = SATAutomationHistory.buckets(samples: samples, now: now, calendar: calendar)
        XCTAssertEqual(buckets.count, 30)
        XCTAssertEqual(buckets.last?.day, "2026-09-26")
        XCTAssertEqual(buckets.last?.succeeded, 2)
        XCTAssertEqual(buckets.last?.running, 1)

        let yesterday = buckets.first { $0.day == "2026-09-25" }
        XCTAssertEqual(yesterday?.failed, 1)
        let skipped = buckets.first { $0.day == "2026-09-24" }
        XCTAssertEqual(skipped?.skipped, 1)
        XCTAssertEqual(skipped?.drawnTotal, 0)
        XCTAssertTrue(buckets.allSatisfy { $0.day >= "2026-08-28" })
    }

    func testBucketsByJobKeepsSeparateSeries() {
        let now = date("2026-09-26")
        let samples = [
            SATAutomationHistorySample(jobId: "pulse-main", at: SATDateFormat.encodeISO(date("2026-09-26", hour: 8)), outcome: "ok"),
            SATAutomationHistorySample(jobId: "daily-ops", at: SATDateFormat.encodeISO(date("2026-09-26", hour: 9)), outcome: "failed"),
        ]
        let grouped = SATAutomationHistory.bucketsByJob(samples: samples, now: now, calendar: calendar)
        XCTAssertEqual(grouped["pulse-main"]?.last?.succeeded, 1)
        XCTAssertEqual(grouped["pulse-main"]?.last?.failed, 0)
        XCTAssertEqual(grouped["daily-ops"]?.last?.failed, 1)
        XCTAssertNil(grouped[""])
    }

    func testTickIndicesIncludeEnds() {
        XCTAssertEqual(SATAutomationHistory.tickIndices(length: 30), [1, 8, 15, 22, 29])
        XCTAssertEqual(SATAutomationHistory.tickIndices(length: 1), [0])
        XCTAssertEqual(SATAutomationHistory.tickIndices(length: 0), [])
    }

    func testLiveJobsAppendARunningSample() {
        let now = date("2026-09-26", hour: 15)
        let run = PulseRunRecord(
            id: "run-1",
            jobId: "pulse-main",
            name: "Pulse",
            agentId: "main",
            startedAt: SATDateFormat.encodeISO(date("2026-09-26", hour: 8)),
            finishedAt: SATDateFormat.encodeISO(date("2026-09-26", hour: 8)),
            outcome: "ok",
            summary: nil,
            error: nil,
            createdAt: nil
        )
        let samples = SATAutomationHistory.samples(runs: [run], liveJobIds: ["pulse-main", "  "], now: now)
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples.last?.outcome, "running")
        let totals = SATAutomationHistory.totals(
            SATAutomationHistory.buckets(samples: samples, now: now, calendar: calendar)
        )
        XCTAssertEqual(totals.succeeded, 1)
        XCTAssertEqual(totals.running, 1)
        XCTAssertEqual(totals.failed, 0)
    }
}
