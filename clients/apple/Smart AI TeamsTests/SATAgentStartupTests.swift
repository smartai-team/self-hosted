import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATAgentStartupTests: XCTestCase {
    func testRequiresGatewayAndWrapperBeyondHTTPHealth() throws {
        func phase(_ json: String) throws -> SATAgentStartup.Phase {
            try JSONDecoder().decode(SATAgentReadiness.self, from: Data(json.utf8)).phase
        }
        XCTAssertEqual(try phase(#"{"ok":true,"service":"smart-ai-teams","openclawGateway":"warming"}"#), .warming)
        XCTAssertEqual(try phase(#"{"ok":true,"service":"smart-ai-teams","openclawGateway":"ready","satCli":{"wrapperOk":true,"version":1}}"#), .ready)
        XCTAssertEqual(try phase(#"{"ok":true,"service":"smart-ai-teams","openclawGateway":"ready"}"#), .unavailable)
        XCTAssertEqual(try phase(#"{"ok":true,"service":"other","openclawGateway":"ready"}"#), .unavailable)
    }
    func testCurrentServerNumericCliVersionContract() throws {
        // SatCliHealthResult.version is number|null, not the OpenClaw release string.
        let data = Data(#"{"ok":true,"service":"smart-ai-teams","openclawGateway":"ready","satCli":{"version":1,"wrapperOk":true}}"#.utf8)
        let response = try JSONDecoder.api.decode(SATAgentReadiness.self, from: data)
        XCTAssertEqual(response.phase, .ready)
        XCTAssertEqual(response.satCli?.version, 1)
        let pending = Data(#"{"ok":true,"service":"smart-ai-teams","openclawGateway":"warming","satCli":{"version":null,"wrapperOk":false}}"#.utf8)
        XCTAssertEqual(try JSONDecoder.api.decode(SATAgentReadiness.self, from: pending).phase, .warming)
    }
    func testKnownTransportFailuresHaveActionableDiagnosticCodes() {
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(URLError(.timedOut)), "timeout")
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(URLError(.notConnectedToInternet)), "offline")
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(URLError(.cancelled)), "cancelled")
        XCTAssertEqual(SATAgentProfileDiagnostics.errorCode(APIError.transport(URLError(.timedOut))), "timeout")
    }
    func testOnlyConfirmedStartupGetsAGlobalNotice() {
        let state = SATAgentStartup()
        for phase in [SATAgentStartup.Phase.checking, .ready, .unavailable] {
            state.phase = phase
            XCTAssertFalse(state.showsNotice)
        }
        for phase in [SATAgentStartup.Phase.warming, .delayed] {
            state.phase = phase
            XCTAssertTrue(state.showsNotice)
        }
    }
    func testObserverNeverTurnsAuthenticationOrPermissionFailuresIntoWarming() {
        for status in [401, 402, 403, 500] {
            for code in ["AGENTS_WAKING", "AGENTS_STARTUP_DELAYED", "RUNTIME_STARTING"] {
                XCTAssertEqual(SATAgentStartup.failurePhase(APIError.http(status: status, message: "", code: code)), .unavailable)
            }
        }
        XCTAssertEqual(SATAgentStartup.failurePhase(APIError.http(status: 503, message: "", code: "AGENTS_WAKING")), .warming)
        XCTAssertEqual(SATAgentStartup.failurePhase(APIError.http(status: 503, message: "", code: "AGENTS_STARTUP_DELAYED")), .delayed)
    }
    func testErrorMessagesKeepAuthenticationAndStartupDistinct() {
        XCTAssertTrue(UserFacingError.message(for: APIError.http(status: 503, message: "", code: "AGENTS_WAKING")).contains("Your agents are waking up"))
        XCTAssertTrue(UserFacingError.message(for: APIError.http(status: 503, message: "", code: "AGENTS_STARTUP_DELAYED")).contains("taking longer"))
        XCTAssertEqual(UserFacingError.message(for: APIError.http(status: 401, message: "", code: "AGENTS_WAKING")), "Your session expired. Sign in again.")
        XCTAssertEqual(UserFacingError.message(for: APIError.http(status: 403, message: "Permission denied", code: "AGENTS_WAKING")), "Permission denied")
        XCTAssertEqual(UserFacingError.message(for: APIError.http(status: 403, message: "Permission denied", code: "AGENTS_STARTUP_DELAYED")), "Permission denied")
    }
}
