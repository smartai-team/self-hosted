import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATTalkOfferTests: XCTestCase {
    override func tearDown() { OfferHTTPFixture.requests = []; OfferHTTPFixture.bodies = []; super.tearDown() }

    func testNativeOfferUsesExistingSATJSONContractAndReturnsSDP() async throws {
        OfferHTTPFixture.reset(status: 200, body: "v=0\r\nfixture-answer\r\n")
        let controller = fixture()
        let offer = "v=0\r\na=fixture-with-quotes:\"value\"\r\n"
        let answer = try await controller.exchangeOffer(offer, descriptor: descriptor())
        XCTAssertEqual(answer, "v=0\r\nfixture-answer\r\n")
        let request = try XCTUnwrap(OfferHTTPFixture.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://tenant.example/api/voice/talk/offer/fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/sdp")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-tenant")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-SAT-Client"), AppConfig.clientHeader)
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(request.value(forHTTPHeaderField: "X-SAT-Request-ID"))))
        let body = try XCTUnwrap(OfferHTTPFixture.bodies.first)
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(decoded, ["offer": offer]) // SAT's real route reads req.body.offer.
        XCTAssertFalse(request.allHTTPHeaderFields?.values.contains("upstream-only-fixture") == true)
        XCTAssertEqual(OfferHTTPFixture.requests.count, 1)
    }

    func testSingleUseOfferIsNotReplayedEvenFor401AndErrorsAreSafe() async throws {
        for status in [400, 401, 410, 502] {
            OfferHTTPFixture.reset(status: status, body: "private-provider-body-must-not-escape")
            let controller = fixture()
            do { _ = try await controller.exchangeOffer("v=0\r\nfixture", descriptor: descriptor()); XCTFail("Expected rejection") }
            catch {
                XCTAssertEqual((error as? SATTalkOfferFailure)?.httpStatus, status)
                XCTAssertEqual((error as? SATTalkOfferFailure)?.diagnosticCode, "voice_offer_http_\(status)")
                XCTAssertEqual(UserFacingError.message(for: error), "Voice couldn’t connect. Try again or continue in chat.")
                XCTAssertFalse(UserFacingError.message(for: error).localizedCaseInsensitiveContains("session expired"))
                XCTAssertFalse(UserFacingError.message(for: error).contains("private-provider-body"))
            }
            XCTAssertEqual(OfferHTTPFixture.requests.count, 1)
        }
    }

    func testBrokerRedirectIsRejectedWithoutSendingToAnotherOrigin() async throws {
        OfferHTTPFixture.reset(status: 307, body: "redirect-body")
        OfferHTTPFixture.redirect = true
        defer { OfferHTTPFixture.redirect = false }
        do { _ = try await fixture().exchangeOffer("v=0\r\nfixture", descriptor: descriptor()); XCTFail("Expected redirect rejection") }
        catch { XCTAssertEqual((error as? SATTalkOfferFailure)?.httpStatus, 307) }
        XCTAssertEqual(OfferHTTPFixture.requests.count, 1)
        XCTAssertEqual(OfferHTTPFixture.requests.first?.url?.host, "tenant.example")
    }

    func testMalformedSuccessfulAnswerNeverReachesThePeerConnection() async throws {
        for answer in ["", "<html>fixture error</html>", "{\"error\":\"private\"}"] {
            OfferHTTPFixture.reset(status: 200, body: answer)
            do { _ = try await fixture().exchangeOffer("v=0\r\nfixture", descriptor: descriptor()); XCTFail("Expected invalid answer") }
            catch { XCTAssertEqual(error as? SATTalkError, .offerFailed) }
        }
    }

    func testOriginAndRevokedAuthorityRejectBeforeAnyOfferRequest() async throws {
        OfferHTTPFixture.reset(status: 200, body: "v=0\r\nfixture-answer")
        let foreign = SATTalkSessionDescriptor(voiceSessionId: "fixture", transport: .webRTC,
            offerURL: "https://other-tenant.example/api/voice/talk/offer/fixture")
        do { _ = try await fixture().exchangeOffer("v=0\r\nfixture", descriptor: foreign); XCTFail("Expected origin guard") }
        catch { XCTAssertEqual(error as? SATTalkError, .offerFailed) }
        do { _ = try await fixture(authorized: false).exchangeOffer("v=0\r\nfixture", descriptor: descriptor()); XCTFail("Expected authority guard") }
        catch { XCTAssertEqual(error as? SATTalkError, .ownershipChanged) }
        XCTAssertTrue(OfferHTTPFixture.requests.isEmpty)
    }

    private func descriptor() -> SATTalkSessionDescriptor {
        .init(voiceSessionId: "fixture", transport: .webRTC, provider: "openai",
              clientSecret: "upstream-only-fixture", offerURL: "/api/voice/talk/offer/fixture",
              offerHeaders: ["Do-Not-Forward": "upstream-only-fixture"])
    }
    private func fixture(authorized: Bool = true) -> SATTalkSessionController {
        SATTalkSessionController(agent: .init(id: "main", name: "Main"), chatSessionID: "fixture",
            baseURL: URL(string: "https://tenant.example")!, bearerToken: "fixture-tenant", preview: true,
            urlSession: SATURLSession.makeTesting(protocolClasses: [OfferHTTPFixture.self]),
            isAuthorized: { authorized }, refreshBearer: { XCTFail("Single-use offer must not refresh/replay"); return nil })
    }
}

private final class OfferHTTPFixture: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = ""
    nonisolated(unsafe) static var redirect = false
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    static func reset(status: Int, body: String) { Self.status = status; Self.body = body; requests = []; bodies = [] }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while true { let n = stream.read(&bytes, maxLength: bytes.count); if n <= 0 { break }; data.append(contentsOf: bytes.prefix(n)) }
        }
        Self.bodies.append(data)
        if Self.redirect {
            let target = URL(string: "https://other-tenant.example/should-never-receive")!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse:
                HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: nil, headerFields: ["Location": target.absoluteString])!)
            // When the delegate declines redirection, the original response still
            // needs to finish; omitting these callbacks would only test a timeout.
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status,
            httpVersion: nil, headerFields: ["Content-Type": "application/sdp"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
