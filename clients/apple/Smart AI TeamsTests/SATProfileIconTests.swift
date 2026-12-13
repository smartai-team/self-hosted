import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATProfileIconTests: XCTestCase {
    func testAllCurrentCharactersAndPickerBodyColorsAreRecognized() throws {
        let bodyColors = ["272b35", "f4f5f7", "ef5363", "ff984d", "f5d65b", "62c995", "65a8f3"]
        for character in SATProfileIcon.AgentCharacter.allCases {
            XCTAssertEqual(SATProfileIcon.visual(iconId: character.rawValue, colorId: nil)?.glyph, .agent(character))
            for body in bodyColors {
                let id = "\(character.rawValue)--\(body)"
                XCTAssertEqual(SATProfileIcon.knownIconId(id), id)
                let visual = try XCTUnwrap(SATProfileIcon.visual(iconId: id, colorId: "#aabbcc"))
                XCTAssertEqual(visual.glyph, .agent(character))
                XCTAssertEqual(visual.characterFillHex, "#\(body)")
                XCTAssertEqual(visual.fillHex, "#aabbcc")
                XCTAssertEqual(visual.characterBackgroundHex, "#aabbcc")
            }
        }
    }

    func testVariantBodyColorIsIndependentOfBackground() throws {
        let pearl = try XCTUnwrap(SATProfileIcon.visual(iconId: "cat--ff984d", colorId: "pearl"))
        let charcoal = try XCTUnwrap(SATProfileIcon.visual(iconId: "cat--ff984d", colorId: "charcoal"))
        XCTAssertEqual(pearl.characterFillHex, "#ff984d")
        XCTAssertEqual(charcoal.characterFillHex, pearl.characterFillHex)
        XCTAssertEqual(pearl.characterBackgroundHex, "#e9e7e2")
        XCTAssertEqual(charcoal.characterBackgroundHex, "#292d35")
        let customBody = try XCTUnwrap(SATProfileIcon.visual(iconId: "sprout--123abc", colorId: nil))
        XCTAssertEqual(customBody.characterFillHex, "#123abc")
        XCTAssertEqual(customBody.characterBackgroundHex, "#edf1f7")
    }

    func testLegacyCharactersUseChosenBodyColorAndNeutralBackground() throws {
        let visual = try XCTUnwrap(SATProfileIcon.visual(iconId: "cloud", colorId: "moss"))
        XCTAssertNil(visual.characterFillHex)
        XCTAssertEqual(visual.fillHex, "#3f6212")
        XCTAssertEqual(visual.characterBackgroundHex, "#edf1f7")
    }

    func testInitialsInheritNamedBackgroundColor() {
        XCTAssertEqual(SATProfileIcon.visual(iconId: "initials", colorId: "sage")?.fillHex, "#0f766e")
        XCTAssertEqual(SATProfileIcon.visual(iconId: nil, colorId: "pearl")?.fillHex, "#e9e7e2")
        XCTAssertEqual(SATProfileIcon.visual(iconId: "initials", colorId: "pearl")?.foreground, "#0f172a")
        XCTAssertEqual(SATProfileIcon.visual(iconId: "initials", colorId: "charcoal")?.foreground, "#f8fafc")
        // A legacy color icon keeps its own preset, matching the web resolver.
        XCTAssertEqual(SATProfileIcon.visual(iconId: "ember", colorId: "sage")?.fillHex, "#c2410c")
    }

    func testMalformedVariantsDoNotBecomeCharacterProfiles() {
        for id in ["cat--", "cat--fff", "cat--zzzzzz", "cat--#ff984d", "cat--ff984d--123abc", "unknown--ff984d", "leaf--ff984d"] {
            XCTAssertNil(SATProfileIcon.knownIconId(id), id)
            XCTAssertNil(SATProfileIcon.visual(iconId: id, colorId: nil), id)
            XCTAssertEqual(SATProfileIcon.visual(iconId: id, colorId: "sage")?.glyph, .initials)
        }
    }

    @MainActor
    func testSavedVariantSurvivesDetailBackfillAndIDOnlyAvatarLookup() async throws {
        let fields = SATProfileIcon.identityFields(in: "**Icon:** bunny--ec91ba\n**Color:** charcoal\n")
        XCTAssertEqual(fields.iconId, "bunny--ec91ba")
        XCTAssertEqual(fields.colorId, "charcoal")
        let directory = SATAgentIdentityDirectory()
        directory.ingest([AgentSummary(id: "research", name: "Research", iconId: "cloud", iconColorId: "aurora")])
        directory.remember(id: "research", name: nil, iconId: fields.iconId, iconColorId: fields.colorId, authoritative: true)
        directory.ingest([AgentSummary(id: "research", iconId: "cloud", iconColorId: "aurora")])
        let resolved = directory.resolve(agentId: "@research", iconId: nil, iconColorId: nil, displayName: nil)
        let visual = try XCTUnwrap(SATProfileIcon.visual(iconId: resolved.iconId, colorId: resolved.colorId))
        XCTAssertEqual(visual.glyph, .agent(.bunny))
        XCTAssertEqual(visual.characterFillHex, "#ec91ba")
        XCTAssertEqual(visual.characterBackgroundHex, "#292d35")
    }

    func testMarkInheritsChosenColor() {
        let visual = SATProfileIcon.visual(iconId: "leaf", colorId: "aurora")
        let aurora = SATProfileIcon.visual(iconId: "aurora", colorId: nil)
        XCTAssertEqual(visual?.glyph, .symbol("leaf"))
        let cloud = SATProfileIcon.visual(iconId: "cloud", colorId: "moss")
        XCTAssertEqual(cloud?.glyph, .agent(.cloud))
        XCTAssertEqual(cloud?.fillHex, "#3f6212")
        XCTAssertEqual(SATProfileIcon.visual(iconId: "bean", colorId: "ember")?.glyph, .agent(.bean))
        XCTAssertEqual(SATProfileIcon.visual(iconId: "screen", colorId: "sage")?.glyph, .agent(.screen))
        XCTAssertEqual(visual?.gradient, aurora?.gradient)
    }

    func testCustomHexColorPaintsInitialsAndMarks() {
        let initials = SATProfileIcon.visual(iconId: "initials", colorId: "#FF8800")
        let leaf = SATProfileIcon.visual(iconId: "leaf", colorId: "#ff8800")
        XCTAssertEqual(initials?.glyph, .initials)
        XCTAssertEqual(leaf?.glyph, .symbol("leaf"))
        XCTAssertEqual(leaf?.gradient, initials?.gradient)
        XCTAssertEqual(initials?.foreground, "#f8fafc")
        XCTAssertNotEqual(leaf?.gradient, SATProfileIcon.visual(iconId: "leaf", colorId: "sage")?.gradient)
        XCTAssertEqual(SATProfileIcon.visual(iconId: "initials", colorId: "#fde047")?.foreground, "#0f172a")
    }

    func testCustomHexStillPaintsWhenTheIconIdIsMissing() {
        let painted = SATProfileIcon.visual(iconId: nil, colorId: "#ff8800")
        XCTAssertEqual(painted?.glyph, .initials)
        XCTAssertEqual(painted?.gradient, SATProfileIcon.visual(iconId: "initials", colorId: "#ff8800")?.gradient)
        XCTAssertEqual(SATProfileIcon.visual(iconId: nil, colorId: "sage")?.glyph, .initials)
        XCTAssertNil(SATProfileIcon.visual(iconId: "not-a-real-icon", colorId: nil))
        XCTAssertNil(SATProfileIcon.visual(iconId: nil, colorId: nil))
    }

    func testIdentityFileWinsOverStaleCloud() {
        let fields = SATProfileIcon.identityFields(in: "**Name:** EA\n**Icon:** spark\n**Color:** #FF8800\n")
        XCTAssertEqual(fields.iconId, "spark")
        XCTAssertEqual(fields.colorId, "#ff8800")
    }

    @MainActor
    func testDirectoryKeepsSavedIconOverStaleCloud() async {
        let directory = SATAgentIdentityDirectory()
        directory.remember(id: "ea", name: "EA", iconId: "cloud", iconColorId: "aurora", authoritative: false)
        directory.remember(id: "ea", name: "EA", iconId: "spark", iconColorId: "rose", authoritative: true)
        directory.remember(id: "ea", name: nil, iconId: "cloud", iconColorId: "aurora", authoritative: false)
        let resolved = directory.resolve(agentId: "ea", iconId: "cloud", iconColorId: "aurora", displayName: "EA")
        XCTAssertEqual(resolved.iconId, "spark")
        XCTAssertEqual(resolved.colorId, "rose")
    }

    @MainActor
    func testDirectoryKeepsCustomHexOverAStalePreset() async {
        let directory = SATAgentIdentityDirectory()
        directory.remember(id: "ea", name: "EA", iconId: "initials", iconColorId: "#FF8800", authoritative: true)
        directory.remember(id: "EA", name: nil, iconId: "bean", iconColorId: "ember", authoritative: false)
        let resolved = directory.resolve(agentId: "@ea", iconId: "bean", iconColorId: "ember", displayName: "ea")
        XCTAssertEqual(resolved.colorId, "#ff8800")
        XCTAssertEqual(resolved.iconId, "initials")
        XCTAssertEqual(resolved.name, "EA")
    }

    func testInitialsFollowDisplayNameAndHandle() {
        XCTAssertEqual(SATProfileIcon.initials(agentId: "ios-dev", displayName: "ios-dev"), "I")
        XCTAssertEqual(SATProfileIcon.initials(agentId: "main", displayName: "Jordan Lee"), "JL")
        // Matching names use one handle letter, just like web agentIdentityAvatarName.
        XCTAssertEqual(SATProfileIcon.initials(agentId: "@scout", displayName: "Scout"), "S")
    }

    func testAgentSummaryKeepsProfileFields() throws {
        let json = """
        {
          "ok": true,
          "agents": [
            {
              "id": "research",
              "name": "Research",
              "iconId": "leaf",
              "iconColorId": "#ff8800",
              "avatarUrl": "https://cdn.example.com/research.png"
            }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.api.decode(AgentsListResponse.self, from: json)
        let agent = try XCTUnwrap(decoded.agents.first)
        XCTAssertEqual(agent.iconId, "leaf")
        XCTAssertEqual(agent.iconColorId, "#ff8800")
        let painted = agent.applyingProfile(name: "EA", iconId: "initials", iconColorId: "#00aa00")
        XCTAssertEqual(painted.iconId, "initials")
        XCTAssertEqual(painted.iconColorId, "#00aa00")
        let detailJSON = """
        {"ok":true,"id":"ea","name":"EA","iconId":"initials","iconColorId":"#ff8800"}
        """.data(using: .utf8)!
        let detail = try JSONDecoder.api.decode(AgentDetailResponse.self, from: detailJSON)
        XCTAssertEqual(detail.name, "EA")
        XCTAssertEqual(detail.iconId, "initials")
        XCTAssertEqual(detail.iconColorId, "#ff8800")
        XCTAssertEqual(agent.profileImageURL?.absoluteString, "https://cdn.example.com/research.png")
        let paused = agent.replacing(disabled: true)
        XCTAssertEqual(paused.disabled, true)
        XCTAssertEqual(paused.iconId, "leaf")
        XCTAssertEqual(paused.profileImageURL, agent.profileImageURL)
    }
}
