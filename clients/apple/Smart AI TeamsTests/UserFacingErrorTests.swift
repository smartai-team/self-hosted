import XCTest
@testable import Smart_AI_Teams

final class UserFacingErrorTests: XCTestCase {
    func testUnauthorizedMessage() {
        let err = APIError.http(status: 401, message: "nope", code: nil)
        XCTAssertEqual(UserFacingError.message(for: err), "Your session expired. Sign in again.")
    }

    func testPlanLimitMessage() {
        let err = APIError.http(status: 402, message: "limit", code: APIErrorCode.planLimitReached.rawValue)
        XCTAssertTrue(UserFacingError.message(for: err).contains("Plan limit"))
    }

    func testOfflineTransportMessage() {
        let err = APIError.transport(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
        XCTAssertEqual(UserFacingError.message(for: err), "You're offline. Check your connection.")
    }
}
