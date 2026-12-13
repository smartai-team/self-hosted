import XCTest
@testable import Smart_AI_Teams

private final class HangingReadinessProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { /* Intentionally never send headers or a body. */ }
    override func stopLoading() {}
}

@MainActor
final class SATAgentStartupTransportTests: XCTestCase {
    func testReadinessCancelsANeverFinishingTransport() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HangingReadinessProtocol.self]
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = TenantAPI(baseURL: URL(string: "https://synthetic.invalid")!, accessToken: "synthetic", urlSession: session)
        let began = ContinuousClock.now
        do {
            _ = try await api.fetchAgentReadiness(timeout: 0.05)
            XCTFail("A hung readiness request cannot complete successfully")
        } catch {
            XCTAssertLessThan(SATAgentProfileDiagnostics.elapsed(since: began), 2)
            let underlying: Error
            if case APIError.transport(let nested) = error { underlying = nested } else { underlying = error }
            XCTAssertEqual((underlying as NSError).code, NSURLErrorTimedOut)
        }
    }
    func testCancellationStopsTheActualReadWithoutWaitingForResourceTimeout() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HangingReadinessProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = TenantAPI(baseURL: URL(string: "https://synthetic.invalid")!, accessToken: "synthetic", urlSession: session)
        let began = ContinuousClock.now
        let read = Task { try await api.fetchAgentReadiness() }
        try await Task.sleep(for: .milliseconds(20))
        read.cancel()
        do { _ = try await read.value; XCTFail("Cancelled readiness cannot succeed") }
        catch { XCTAssertLessThan(SATAgentProfileDiagnostics.elapsed(since: began), 2) }
    }
}
