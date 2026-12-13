import XCTest
@testable import Smart_AI_Teams

private enum ComposerTestTaskLocal {
    @TaskLocal static var marker = 0
}

@MainActor
final class SATChatComposerLifecycleTests: XCTestCase {
    func testComposerReleasesInsideTaskLocalUIKitCallback() async {
        // Match a synchronous UIKit/SwiftUI callback, outside the current Swift task.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                weak var released: SATChatComposerState?
                weak var releasedStream: ChatRunStreamModel?
                weak var releasedSession: AppSession?
                ComposerTestTaskLocal.$marker.withValue(1) {
                    autoreleasepool {
                        let composer = SATChatComposerState()
                        let stream = ChatRunStreamModel()
                        let session = AppSession(persistTenantCredentials: { _ in })
                        composer.text = "Synthetic draft"
                        released = composer
                        releasedStream = stream
                        releasedSession = session
                        XCTAssertEqual(ComposerTestTaskLocal.marker, 1)
                        XCTAssertFalse(stream.hasVisibleContent)
                        XCTAssertEqual(session.phase, .loading)
                    }
                }
                XCTAssertNil(released, "Composer state must release after the callback")
                XCTAssertNil(releasedStream, "Stream state must release after the callback")
                XCTAssertNil(releasedSession, "The UI host's session must release after the callback")
                continuation.resume()
            }
        }
    }
}
