import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATPlatformAccessDiagnosticsTests: XCTestCase {
    func testDecodeReportNamesOnlyKnownSchemaKeys() {
        let context = DecodingError.Context(codingPath: [Key("usage"), Key("month"), Key("requests")], debugDescription: "Sensitive value must never be recorded")
        XCTAssertEqual(SATPlatformDecodeDiagnostics.fields(DecodingError.typeMismatch(Int.self, context)), ["code":"decode_type_mismatch", "field":"usage.month.requests"])
    }
    func testUnknownKeysAndPayloadDescriptionsAreRedacted() {
        let context = DecodingError.Context(codingPath: [Key("private@example.com"), Key("secret-token")], debugDescription: "password=do-not-emit")
        let fields = SATPlatformDecodeDiagnostics.fields(DecodingError.dataCorrupted(context))
        XCTAssertEqual(fields, ["code":"decode_corrupted", "field":"other.other"])
        XCTAssertFalse(String(describing: fields).contains("password"))
    }
    func testBodyShapeSeparatesHtmlFromJsonWithoutLoggingValues() {
        XCTAssertEqual(SATPlatformDecodeDiagnostics.bodyShape(Data("<!doctype html><html>private</html>".utf8)), ["bodyFormat":"html"])
        XCTAssertEqual(SATPlatformDecodeDiagnostics.bodyShape(Data(#"{"usage":{"month":{"requests":1.25}}}"#.utf8)), ["bodyFormat":"json_object", "numericField":"usage.month.requests", "numericIssue":"fractional_number"])
        XCTAssertEqual(SATPlatformDecodeDiagnostics.bodyShape(Data(#"{"private@example.com":"secret-token"}"#.utf8)), ["bodyFormat":"json_object"])
    }
    func testFractionalUsageDoesNotBlockFeatureAccess() throws {
        let body = Data(#"{"ok":true,"featureAccess":{"workflows":true,"imagine":true,"build":true},"tenant":{"plan":"pro"},"limits":{"monthlyRequests":5000.5,"baseMonthlyRequests":500,"storageBytes":50000000000},"usage":{"month":{"requests":9,"platformBillableRequests":1.25},"day":{"requests":3,"platformBillableRequests":0.125}}}"#.utf8)
        let me = try JSONDecoder.api.decode(PlatformMeResponse.self, from: body)
        XCTAssertEqual(SATChatStudioSection.available(me.featureAccess), [.chat, .imagine, .build])
        XCTAssertEqual(SATAutomationSection.available(workflowsEnabled: me.featureAccess?.workflows), [.pulses, .scheduledJobs, .workflows])
        XCTAssertEqual(Double(try XCTUnwrap(me.usage?.month?.platformBillableRequests)), 1.25, accuracy: 0.000001)
        XCTAssertEqual(Double(try XCTUnwrap(me.usage?.day?.platformBillableRequests)), 0.125, accuracy: 0.000001)
        XCTAssertEqual(Double(try XCTUnwrap(me.limits?.monthlyRequests)), 5000.5, accuracy: 0.000001)
    }
    func testWholeMissingAndNullUsageUnitsRemainCompatible() throws {
        for value in ["0", "12", "null"] {
            let me = try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data("{\"ok\":true,\"featureAccess\":{\"build\":false},\"usage\":{\"month\":{\"platformBillableRequests\":\(value)}}}".utf8))
            XCTAssertEqual(SATChatStudioSection.available(me.featureAccess), [.chat])
        }
        let missing = try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data(#"{"ok":true,"featureAccess":{"imagine":true}}"#.utf8))
        XCTAssertEqual(SATChatStudioSection.available(missing.featureAccess), [.chat, .imagine])
    }
    func testCancelledRequestsAreDistinctFromUnknownErrors() {
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(URLError(.cancelled)), "cancelled")
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(APIError.transport(URLError(.cancelled))), "cancelled")
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(CancellationError()), "cancelled")
    }
    func testSubscriptionComparisonKeepsFractionalCurrentEnvelope() {
        XCTAssertEqual(SATSubscriptionCatalog.usageComparisonLine(plan: .core, currentPlan: nil, currentMonthlyUsage: 30.5), "9.8× your current included usage")
    }
    func testMissingKeyIsReportedAtBoundedSchemaPath() {
        let context = DecodingError.Context(codingPath: Array(repeating: Key("tenant"), count: 20), debugDescription: "")
        let fields = SATPlatformDecodeDiagnostics.fields(DecodingError.keyNotFound(Key("plan"), context))
        XCTAssertEqual(fields["field"]?.split(separator: ".").count, 8)
    }
}
private struct Key: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
