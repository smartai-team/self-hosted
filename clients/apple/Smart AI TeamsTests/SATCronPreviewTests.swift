import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATCronPreviewTests: XCTestCase {
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func next(_ expression: String, _ now: String, zone: String = "America/Phoenix", interval: String = "12h") throws -> String? {
        try SATCronPreview.nextRun(intervalID: interval, expression: expression, timezone: zone, enabled: true, after: at(now)).map { ISO8601DateFormatter().string(from: $0) }
    }
    private func next(_ now: String, zone: String = "America/Phoenix", interval: String = "12h") throws -> String? {
        try next("0 */12 * * *", now, zone: zone, interval: interval)
    }
    private func hint(_ now: String, zone: String = "America/Phoenix", interval: String = "12h", expression: String = "0 */12 * * *", enabled: Bool = true) -> String {
        SATCronPreview.hint(intervalID: interval, expression: expression, timezone: zone, enabled: enabled, now: at(now))
    }
    func testTwelveHourScheduleUsesMidnightBoundaryRatherThanAddingInterval() throws {
        XCTAssertEqual(try next("2026-10-25T20:00:00Z"), "2026-10-26T07:00:00Z")
        XCTAssertEqual(hint("2026-10-25T20:00:00Z"), "Next run: Oct 26, 12:00am")
    }
    func testNoonAndStrictMatchingInstantBoundary() {
        XCTAssertEqual(hint("2026-10-25T07:00:00Z"), "Next run: 12:00pm")
        XCTAssertEqual(hint("2026-10-25T18:59:59Z"), "Next run: 12:00pm")
        XCTAssertEqual(hint("2026-10-25T19:00:00Z"), "Next run: Oct 26, 12:00am")
    }
    func testSelectedTimezoneControlsInstantAndCalendarDay() throws {
        XCTAssertEqual(try next("2026-10-25T15:00:00Z"), "2026-10-25T19:00:00Z")
        XCTAssertEqual(try next("2026-10-25T15:00:00Z", zone: "Asia/Kolkata"), "2026-10-25T18:30:00Z")
        XCTAssertEqual(hint("2026-10-25T15:00:00Z", zone: "Asia/Kolkata"), "Next run: Oct 26, 12:00am")
    }
    func testWeekdayCadenceSkipsWeekend() throws {
        XCTAssertEqual(try next("0 9 * * 1-5", "2026-10-23T17:00:00Z"), "2026-10-26T16:00:00Z")
    }
    func testBothCombinedCadencesUseEarliestPrimaryOrWeekendRun() throws {
        for id in ["15m_workday_plus_3h_weekend", "30m_office_plus_4h_weekend"] {
            let option = try XCTUnwrap(SATAutomationCatalog.pulseIntervals.first { $0.id == id })
            XCTAssertEqual(try next(option.expr, "2026-10-24T06:30:00Z", interval: id), "2026-10-24T07:00:00Z")
        }
    }
    func testAllPresetSchedulesProduceFutureMatchingCandidates() throws {
        let now = at("2026-10-25T20:10:00Z")
        for preset in SATAutomationCatalog.pulseIntervals where !preset.expr.isEmpty {
            let date = try XCTUnwrap(SATCronPreview.nextRun(intervalID: preset.id, expression: preset.expr, timezone: "America/Phoenix", enabled: true, after: now))
            XCTAssertGreaterThan(date, now, preset.id)
            XCTAssertEqual(try SATCronPreview.nextRun(expression: preset.weekendExpr ?? preset.expr, timezone: "America/Phoenix", after: date.addingTimeInterval(-1)) == date || SATCronPreview.nextRun(expression: preset.expr, timezone: "America/Phoenix", after: date.addingTimeInterval(-1)) == date, true, preset.id)
        }
    }
    func testNamesListsRangesStepsAndInclusiveDayOfMonthOrWeek() throws {
        XCTAssertEqual(try next("30 9 1 OCT MON", "2026-10-20T12:00:00Z"), "2026-10-26T16:30:00Z")
        XCTAssertEqual(try next("0,30 9-17/2 * * MON-FRI", "2026-10-26T16:31:00Z"), "2026-10-26T18:00:00Z")
        XCTAssertEqual(try next("0 9 * * 7", "2026-10-24T16:01:00Z"), "2026-10-25T16:00:00Z")
    }
    func testSpringDSTSkipsMissingWallTime() throws {
        XCTAssertEqual(try next("30 2 * * *", "2026-03-08T06:59:00Z", zone: "America/New_York"), "2026-03-09T06:30:00Z")
    }
    func testFallDSTUsesNextScheduledLocalTime() throws {
        XCTAssertEqual(try next("0 9 * * *", "2026-10-31T14:00:00Z", zone: "America/New_York"), "2026-11-01T14:00:00Z")
    }
    func testOverlapUsesFirstOccurrenceOnly() throws {
        XCTAssertEqual(try next("30 1 * * *", "2026-11-01T04:00:00Z", zone: "America/New_York"), "2026-11-01T05:30:00Z")
        XCTAssertEqual(try next("30 1 * * *", "2026-11-01T05:31:00Z", zone: "America/New_York"), "2026-11-02T06:30:00Z")
        // Keep strict-future behavior even during the second repeated hour.
        XCTAssertEqual(try next("30 1 * * *", "2026-11-01T06:00:00Z", zone: "America/New_York"), "2026-11-02T06:30:00Z")
    }
    func testManualAndPausedNeverInventARun() throws {
        XCTAssertNil(try SATCronPreview.nextRun(intervalID: "manual", expression: "invalid", timezone: "invalid", enabled: true, after: at("2026-10-25T20:00:00Z")))
        XCTAssertEqual(hint("2026-10-25T20:00:00Z", interval: "manual"), "Runs only when you Ping.")
        XCTAssertEqual(hint("2026-10-25T20:00:00Z", enabled: false), "Next run: paused")
    }
    func testLoadingAndInvalidTimezoneAreExplicit() {
        XCTAssertEqual(hint("2026-10-25T20:00:00Z", zone: ""), "Next run: loading timezone…")
        XCTAssertTrue(hint("2026-10-25T20:00:00Z", zone: "Invalid/Zone").hasPrefix("Next run: unavailable"))
    }
    func testUnsupportedDialectAndInvalidFieldsDoNotGetForecast() {
        for expression in ["", "0 25 * * *", "0 0 0 * * *", "0 0 L * *", "0 0 * FOO *", "0 0 * * ?", "0 0 * * MON#1", "0,,1 0 * * *", String(repeating: "x", count: 257), "*/60 * * * *", "0 */24 * * *", "0 0 */32 * *", "0 0 * */13 *", "0 0 * * */8", "*/0 * * * *", "5/10 * * * *", "0 9/2 * * *", "0 9 1/2 * *", "0 9 * 1/2 *", "0 9 * * 1/2", "0 9 * JANFEB MON", "0 9 * * SUNMON"] {
            XCTAssertTrue(hint("2026-10-25T20:00:00Z", expression: expression).hasPrefix("Next run: unavailable"), expression)
        }
    }
    func testImpossibleDateAndCenturyLeapGap() throws {
        XCTAssertEqual(hint("2026-10-25T20:00:00Z", expression: "0 0 30 2 *"), "Next run: no matching date")
        XCTAssertEqual(try next("0 0 29 FEB *", "2096-03-01T00:00:00Z", zone: "UTC"), "2104-02-29T00:00:00Z")
    }
}
