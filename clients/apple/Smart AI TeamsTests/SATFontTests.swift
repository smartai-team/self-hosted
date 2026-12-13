import XCTest
@testable import Smart_AI_Teams

final class SATFontTests: XCTest {
    func testRegisterMakesPlayfairAndJakartaAvailable() {
        SATFont.registerIfNeeded()
        XCTAssertNotNil(UIFont(name: "Playfair Display", size: 17))
        XCTAssertNotNil(UIFont(name: "Plus Jakarta Sans", size: 17))
    }
}
