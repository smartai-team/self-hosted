import XCTest
import WebKit
@testable import Smart_AI_Teams

@MainActor
final class SATServerChoiceTests: XCTestCase {
    func testOnlyHTTPSOrLocalhostOrigins() throws {
        for url in ["http://localhost:3780", "http://127.0.0.1:3780", "https://workspace.example/"] {
            XCTAssertNoThrow(try SelfHostedConnection.origin(for: url))
        }
        for url in ["http://work.example", "https://a@work.example", "file:///tmp/work",
                    "https://work.example#secret", "https://work.example?owner=hidden",
                    "https://work.example/api", "https://work.example:99999",
                    "http://127.0.0.1.attacker.invalid", "http://127.0.0.1%2f@outside.invalid"] {
            XCTAssertThrowsError(try SelfHostedConnection.origin(for: url))
        }
    }

    func testDisconnectInvalidatesTheConnection() async throws {
        let c = try SelfHostedConnection(address: "https://example.invalid", password: "fixture")
        XCTAssertFalse(c.web.configuration.websiteDataStore.isPersistent)
        c.disconnect()
        do { try await c.connect(); XCTFail("A disconnected session ran a request") }
        catch is CancellationError {}
    }

    func testCloudConfiguration() async throws {
        guard ProcessInfo.processInfo.environment["SAT_QA_LIVE"] == "1" else {
            throw XCTSkip("Opt in to the public Cloud configuration check")
        }
        let config = try await ControlPlaneAPI().fetchMobileConfig()
        XCTAssertTrue(config.ok)
    }

    func testSelfHostedWorkspaceLoadsInWebKit() async throws {
        guard let port = ProcessInfo.processInfo.environment["SAT_QA_PORT"],
              let token = ProcessInfo.processInfo.environment["SAT_QA_OWNER"], let number = UInt16(port) else {
            throw XCTSkip("Requires a temporary loopback workspace")
        }
        let url = "http://127.0.0.1:\(number)"
        let invalid = try SelfHostedConnection(address: url, password: "invalid")
        do { try await invalid.connect(); XCTFail("Invalid owner was allowed") }
        catch { XCTAssertTrue(error.localizedDescription.contains("declined")) }
        invalid.disconnect()
        let c = try SelfHostedConnection(address: url, password: token)
        defer { c.disconnect() }
        try await c.connect()
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(200))
            let ready = try? await c.web.evaluateJavaScript(
                "!!(document.querySelector('nav a[href=\"/tasks\"]') && document.querySelector('#setup:not([hidden]) input[value=lightweight]'))"
            )
            if ready as? Bool == true { return }
        }
        XCTFail("Workspace navigation and runtime options did not become visible")
    }
}
