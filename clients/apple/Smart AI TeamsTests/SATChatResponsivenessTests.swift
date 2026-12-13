import XCTest
import SwiftUI
@testable import Smart_AI_Teams

#if DEBUG
@MainActor
final class SATChatResponsivenessTests: XCTestCase {
    func testTypingInLongHistory() async throws {
        let session = AppSession()
        session.enterPreviewMode()
        let paragraph = String(repeating: "A synthetic planning update with **formatted text**, a [link](https://example.com), and several next steps.\n\n", count: 8)
        let history = (0..<400).map { index in
            ChatThreadView.Bubble(id: "fixture-\(index)", role: index.isMultiple(of: 2) ? .user : .assistant,
                                  text: "Update \(index)\n\n\(paragraph)", author: "main")
        }
        let initialParses = SATChatRenderDiagnostics.planParses
        let host = UIHostingController(rootView: NavigationStack {
            ChatThreadView(target: .session(PreviewData.sessions[0]), previewHistory: history)
        }.environment(session))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .seconds(2))
        let textView = try XCTUnwrap(findTextView(in: host.view))
        XCTAssertGreaterThanOrEqual(SATChatRenderDiagnostics.planParses - initialParses, 200,
                                    "The long history must be loaded before measuring typing")
        let beforeBodies = SATChatRenderDiagnostics.threadBodies
        let beforeParses = SATChatRenderDiagnostics.planParses
        var durations: [Double] = []
        for character in "draft" {
            let start = ContinuousClock.now
            textView.text.append(character)
            textView.selectedRange = NSRange(location: (textView.text as NSString).length, length: 0)
            textView.delegate?.textViewDidChange?(textView)
            // Let SwiftUI render the update, as it does between real key events.
            try await Task.sleep(for: .milliseconds(20))
            let elapsed = start.duration(to: .now).components
            durations.append(Double(elapsed.attoseconds) / 1e15 + Double(elapsed.seconds) * 1_000)
        }
        XCTAssertEqual(textView.text, "draft")
        XCTAssertEqual(SATChatRenderDiagnostics.threadBodies, beforeBodies,
                       "Draft edits must not rerender the transcript")
        XCTAssertEqual(SATChatRenderDiagnostics.planParses, beforeParses,
                       "Draft edits must not reparse saved messages")
        print("CHAT_PERF messages=400 typed=5 bodyDelta=\(SATChatRenderDiagnostics.threadBodies - beforeBodies) planParseDelta=\(SATChatRenderDiagnostics.planParses - beforeParses) maxRenderCycleMs=\(durations.max() ?? 0)")
    }

    private func findTextView(in view: UIView) -> UITextView? {
        if let textView = view as? UITextView { return textView }
        return view.subviews.lazy.compactMap { self.findTextView(in: $0) }.first
    }
}
#endif
