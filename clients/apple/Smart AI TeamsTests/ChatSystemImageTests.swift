import XCTest
import UIKit
@testable import Smart_AI_Teams

final class ChatSystemImageTests: XCTestCase {
    func testChatThreadSystemImagesResolve() {
        let symbols = [
            "chevron.left",
            "pin.fill",
            "pin",
            "info.circle",
            "arrow.clockwise.circle",
            "ellipsis.circle.fill",
            "arrow.up.circle.fill",
            "paperclip",
            "arrow.triangle.2.circlepath",
            "arrow.clockwise",
            "photo",
            "doc.richtext",
            "doc",
            "xmark.circle.fill",
            "checkmark.circle.fill",
            "doc.on.doc",
            "sparkles",
            "bubble.left.fill",
            "person.fill",
        ]

        for symbol in symbols {
            XCTAssertNotNil(UIImage(systemName: symbol), "Missing SF Symbol: \(symbol)")
        }
    }
}
