import XCTest
import SwiftUI
@testable import Smart_AI_Teams

final class SATChatVisualsTests: XCTestCase {
    private let simple = #"root = SatAnswer("Overview", [SatChart("Leads", "leads", [{label: "Organic", value: 150}])])"#
    private func ready(_ code: String, file: StaticString = #filePath, line: UInt = #line) -> SATChatVisuals.Program? {
        guard case .ready(let program) = SATChatVisuals.parse(code) else { XCTFail("Expected ready", file: file, line: line); return nil }; return program
    }
    func testAllSevenSupportedViewsAndSavedReplay() throws {
        let first = SATChatVisuals.segments(SATChatVisualPreview.sample, streaming: false)
        let second = SATChatVisuals.segments(SATChatVisualPreview.comparisons, streaming: false)
        var count = 0
        for part in first + second {
            if case .visual(let code, true) = part { count += try XCTUnwrap(ready(code)).views.count }
        }
        XCTAssertEqual(count, 7)
        // Reopening a stored message has identical framing and parsed values.
        let saved = try JSONEncoder().encode(SATChatVisualPreview.sample)
        let restored = try JSONDecoder().decode(String.self, from: saved)
        XCTAssertEqual(SATChatVisuals.segments(restored, streaming: false), first)
    }
    func testNoCodeLeaksFromPartialOrInvalidFencesAndProseContinues() {
        let text = "Before\n```openui\nroot = UnknownWidget(\"bad\")\n```\nAfter"
        let parts = SATChatVisuals.segments(text, streaming: false)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts.first, .markdown("Before\n"))
        XCTAssertEqual(parts.last, .markdown("After\n"))
        if case .visual(let code, _) = parts[1] { XCTAssertEqual(SATChatVisuals.parse(code), .failed(.unsupported)) }
        else { XCTFail("Expected visual status") }
        for length in 1..<simple.count {
            let source = String(simple.prefix(length))
            XCTAssertNotEqual(SATChatVisuals.parse(source, streaming: true), .ready(ready(simple)!))
        }
    }
    func testFenceAliasesQuotesTildesAndOrdinaryCodeProtection() {
        for fence in ["```openui", "~~~openui-lang", "> ```openui"] {
            let close = fence.hasPrefix(">") ? "> ```" : fence.hasPrefix("~") ? "~~~" : "```"
            let code = fence.hasPrefix(">") ? "> " + simple : simple
            XCTAssertTrue(SATChatVisuals.segments(fence + "\n" + code + "\n" + close, streaming: false).contains { if case .visual(_, true) = $0 { true } else { false } })
        }
        let codeExample = "````swift\n```openui\n" + simple + "\n```\n````"
        XCTAssertFalse(SATChatVisuals.segments(codeExample, streaming: false).contains { if case .visual = $0 { true } else { false } })
    }
    func testStrictBoundsAndCapabilities() {
        let invalid = [
            simple + " trailing", simple + "\nroot = SatAnswer(\"Again\", [])", simple.replacingOccurrences(of: "150", with: "-1"),
            simple.replacingOccurrences(of: "150", with: "1e309"), simple.replacingOccurrences(of: "150", with: "fetch(\"https://example.com\")"),
            simple.replacingOccurrences(of: "label:", with: "extra: 0, label:"), simple.replacingOccurrences(of: "150", with: "window.location"),
            simple.replacingOccurrences(of: "150", with: "1 // comment"), simple.replacingOccurrences(of: "150", with: "null"),
            #"root = SatAnswer("x", [SatMap("x", [{label:"x", latitude:91, longitude:0, detail:""}])])"#,
            #"root = SatAnswer("x", [SatLineChart("x", "", ["x", "y"], [{label:"x", values:[1]}])])"#,
            #"root = SatAnswer("x", [SatTable("x", ["a"], [["a","b"]])])"#,
        ]
        for code in invalid { if case .ready = SATChatVisuals.parse(code) { XCTFail("Invalid contract accepted") } }
        XCTAssertEqual(SATChatVisuals.parse(String(repeating: "x", count: 16_001)), .failed(.tooLarge))
        XCTAssertEqual(SATChatVisuals.parse("root=" + String(repeating: "[", count: 25)), .failed(.tooComplex))
    }
    func testRichContentPreparationKeepsVisualProgramUnmodified() throws {
        let code = simple.replacingOccurrences(of: "Organic", with: "Hello. Next stepsnow")
        let parsed = SATAgentRichContent.parse("Useful prose.\n```openui\n" + code + "\n```\nContinue here.")
        let visual = SATChatVisuals.segments(parsed.cleanMarkdown, streaming: false).compactMap { part -> String? in if case .visual(let source, _) = part { source } else { nil } }
        XCTAssertEqual(visual.count, 1)
        XCTAssertEqual(ready(try XCTUnwrap(visual.first)), ready(code))
        let markerCode = simple.replacingOccurrences(of: "Organic", with: "ACTIONS_JSON_START {} ACTIONS_JSON_END")
        let markerParsed = SATAgentRichContent.parse("```openui\n" + markerCode + "\n```")
        XCTAssertNil(markerParsed.actionPlan)
        XCTAssertTrue(markerParsed.cleanMarkdown.contains("ACTIONS_JSON_START"))
    }
    func testUnicodeEscapesLiteralLabelsAndDuplicateKeys() throws {
        let literal = simple.replacingOccurrences(of: "Organic", with: #"\u0041\uD83D\uDE80 <script>literal</script>"#)
        let program = try XCTUnwrap(ready(literal))
        guard case .bars(_, let rows) = program.views.first?.content else { return XCTFail() }
        XCTAssertEqual(rows.first?.label, "A🚀 <script>literal</script>")
        XCTAssertEqual(SATChatVisuals.parse(simple.replacingOccurrences(of: "value: 150", with: "value: 150, value: 1")), .failed(.invalid))
    }
    func testBareRecoveryRequiresWholeProgramAndPreservesMixedProse() {
        let mixed = simple + "\n\nHere is the conclusion."
        XCTAssertEqual(SATChatVisuals.segments(mixed, streaming: false), [.markdown(mixed + "\n")])
        XCTAssertEqual(SATChatVisuals.segments(mixed, streaming: true), [.markdown(mixed + "\n")])
        for signature in ["root=SatAnswer(", "root = SatAnswer(", "root\t=\tSatAnswer("] {
            for length in 1...signature.count {
                let parts = SATChatVisuals.segments(String(signature.prefix(length)), streaming: true)
                XCTAssertTrue(parts.allSatisfy { if case .visual = $0 { true } else { false } })
            }
        }
        let saved = SATAgentRichContent.parse(mixed)
        XCTAssertTrue(saved.cleanMarkdown.contains("Here is the conclusion."))
    }
    func testAdversarialPrefixScanningIsBounded() {
        let tabbed = String(repeating: "\t", count: 20_000) + "> ```openui\n" + simple
        let start = ProcessInfo.processInfo.systemUptime
        let parts = SATChatVisuals.segments(tabbed, streaming: false)
        XCTAssertFalse(parts.isEmpty)
        // Generous regression ceiling, far below the reproduced quadratic path.
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
    }
    func testActualRichContentPipelineKeepsBareStreamPendingUntilTerminal() throws {
        for text in ["root=SatA", "root = SatAnswer(\"Overview\", [", simple] {
            let prepared = SATAgentRichContent.parse(text, isStreaming: true).cleanMarkdown
            let segments = SATChatVisuals.segments(prepared, streaming: true)
            let visuals = segments.compactMap { segment -> (String, Bool)? in
                if case .visual(let code, let closed) = segment { (code, closed) } else { nil }
            }
            let visual = try XCTUnwrap(visuals.first)
            XCTAssertFalse(visual.1)
            XCTAssertEqual(SATChatVisuals.parse(visual.0, streaming: !visual.1), .waiting)
            XCTAssertFalse(prepared.contains("SatAnswer"))
        }
        let saved = SATAgentRichContent.parse(simple).cleanMarkdown
        let visual = SATChatVisuals.segments(saved, streaming: false).compactMap { segment -> String? in
            if case .visual(let code, true) = segment { code } else { nil }
        }
        XCTAssertEqual(ready(try XCTUnwrap(visual.first)), ready(simple))
    }
    func testNumericDetailsRetainPrecisionAndTinyNonzeroShares() {
        XCTAssertEqual(visualNumber(1_234_567.89), 1_234_567.89.formatted(.number.precision(.significantDigits(1...17))))
        XCTAssertNotEqual(visualNumber(1e-12), visualNumber(0))
        XCTAssertEqual(visualShare(0.0001, total: 300), "<0.1%")
        XCTAssertEqual(visualShare(0, total: 300), 0.formatted(.percent.precision(.fractionLength(1))))
    }
    func testOfflineMapResourceIsBundledAndBounded() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "SATWorldLand", withExtension: "json"))
        let rings = try JSONDecoder().decode([[[Double]]].self, from: Data(contentsOf: url))
        XCTAssertEqual(rings.count, 128)
        XCTAssertEqual(rings.reduce(0) { $0 + $1.count }, 5143)
        XCTAssertTrue(rings.flatMap { $0 }.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isFinite) })
    }
    @MainActor func testNativePreviewRendersWithoutWebView() async throws {
        let theme = SATTheme(colorScheme: .light)
        let controller = UIHostingController(rootView: SATChatVisualPreview().environment(\.satTheme, theme).satTypography())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = controller; window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(900))
        controller.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(bounds: controller.view.bounds)
        let image = renderer.image { _ in controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image); attachment.name = "Native iOS chat visuals"; attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertGreaterThan(image.pngData()?.count ?? 0, 10_000)
        window.isHidden = true
    }
}
