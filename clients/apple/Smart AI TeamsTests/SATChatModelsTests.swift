import XCTest
@testable import Smart_AI_Teams

final class SATChatModelsTests: XCTestCase {
    func testPickerIncludesAutoLadderAheadOfCatalog() {
        let ids = SATChatModels.pickerModelIDs(
            catalog: ["openai/gpt-6-sol", "moonshot/kimi-k3"],
            extras: ["anthropic/claude-sonnet-5", "__auto__", ""]
        )
        XCTAssertEqual(
            Array(ids.prefix(4)),
            [
                "openai/gpt-6-luna",
                "openai/gpt-6-sol",
                "openai/gpt-6-astra",
                "google/gemini-3.1-pro-preview",
            ]
        )
        XCTAssertTrue(ids.contains("moonshot/kimi-k3"))
        XCTAssertTrue(ids.contains("anthropic/claude-sonnet-5"))
        XCTAssertFalse(ids.contains("__auto__"))
        XCTAssertEqual(ids.filter { $0 == "openai/gpt-6-sol" }.count, 1)
    }

    func testPublicCatalogRejectsConnectionState() throws {
        let catalog = SATSupportedModelCatalog.bundled
        let bundledOptions = Set(SATChatModels.pickerModelIDs(catalog: []))
        XCTAssertTrue(bundledOptions.isSuperset(of: ["zai/glm-5.3", "openai/gpt-6.2-sol", "google/gemini-4-hydrogen"]))
        let encoded = try JSONEncoder().encode(catalog)
        XCTAssertEqual(SATSupportedModelCatalog.parse(encoded)?.models, catalog.models)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["providers"] = ["credential": "forbidden"]
        XCTAssertNil(SATSupportedModelCatalog.parse(try JSONSerialization.data(withJSONObject: object)))
    }

    func testDisplayTitles() {
        XCTAssertEqual(SATChatModels.displayTitle(for: "openai/gpt-6-sol"), "GPT 6 Sol")
        XCTAssertEqual(SATChatModels.displayTitle(for: "openai/gpt-6-luna"), "GPT 6 Luna")
        XCTAssertEqual(SATChatModels.displayTitle(for: "openai/gpt-6.2-sol"), "GPT 6.2 Sol")
        XCTAssertEqual(SATChatModels.displayTitle(for: "google/gemini-4-hydrogen"), "Gemini 4 Hydrogen")
        XCTAssertEqual(SATChatModels.displayTitle(for: "anthropic/claude-fable-5-2"), "Claude Fable 5.2")
        XCTAssertEqual(SATChatModels.displayTitle(for: "anthropic/claude-opus-5-5"), "Claude Opus 5.5")
        XCTAssertEqual(SATChatModels.displayTitle(for: "anthropic/claude-sonnet-5-5"), "Claude Sonnet 5.5")
        XCTAssertEqual(SATChatModels.displayTitle(for: "xai/grok-4.7"), "Grok 4.7")
        XCTAssertEqual(SATChatModels.displayTitle(for: "moonshot/kimi-k2.7-code"), "Kimi K2.7 Code")
    }

    func testMissingRoutingPrefersAuto() {
        XCTAssertTrue(SATChatModels.prefersWorkspaceAuto(modelRouting: nil))
        XCTAssertTrue(SATChatModels.prefersWorkspaceAuto(modelRouting: "auto"))
        XCTAssertFalse(SATChatModels.prefersWorkspaceAuto(modelRouting: "manual"))
    }
}
