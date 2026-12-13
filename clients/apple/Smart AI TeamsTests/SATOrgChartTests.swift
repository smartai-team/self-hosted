import XCTest
@testable import Smart_AI_Teams

final class SATOrgChartTests: XCTestCase {
    func testParsesOrgOverlayAndBuildsTree() {
        let overlay = """
        <!-- MC_ORG_CHART_START -->
        ```json
        {
          "version": 1,
          "updatedAt": "2026-06-01T12:00:00.000Z",
          "nodes": {
            "human": { "parent": null },
            "main": { "parent": "human" },
            "research": { "parent": "main" }
          }
        }
        ```
        <!-- MC_ORG_CHART_END -->
        """
        let ids = ["human", "main", "research"]
        let parsed = SATOrgChart.parseDocument(raw: overlay, agentIDs: ids)
        XCTAssertEqual(parsed.doc.nodes["main"]?.parent, "human")
        let tree = SATOrgChart.buildTree(doc: parsed.doc, agentIDs: ids)
        XCTAssertEqual(tree.roots, ["human"])
        XCTAssertEqual(tree.childrenBy["human"], ["main"])
        XCTAssertEqual(tree.childrenBy["main"], ["research"])
    }

    func testMissingOverlayCreatesFlatRoots() {
        let ids = ["human", "main"]
        let parsed = SATOrgChart.parseDocument(raw: "", agentIDs: ids)
        let tree = SATOrgChart.buildTree(doc: parsed.doc, agentIDs: ids)
        XCTAssertTrue(tree.roots.contains("human"))
        XCTAssertTrue(tree.roots.contains("main"))
    }

    func testSetParentRejectsCycles() {
        let ids = ["human", "main", "research"]
        var doc = SATOrgChart.Document(version: 1, updatedAt: "t", nodes: [
            "human": .init(parent: nil),
            "main": .init(parent: "human"),
            "research": .init(parent: "main"),
        ])
        let bad = SATOrgChart.setParent(doc: doc, agentId: "human", parent: "research", agentIDs: ids)
        XCTAssertNotNil(bad?.error)
        if let ok = SATOrgChart.setParent(doc: doc, agentId: "research", parent: "human", agentIDs: ids) {
            doc = ok.doc
            XCTAssertNil(ok.error)
            XCTAssertEqual(doc.nodes["research"]?.parent, "human")
        } else {
            XCTFail("expected setParent success")
        }
    }

    func testCanvasLayoutCentersChildren() {
        let ids = ["human", "main", "research", "ops"]
        let doc = SATOrgChart.Document(version: 1, updatedAt: "t", nodes: [
            "human": .init(parent: nil),
            "main": .init(parent: "human"),
            "research": .init(parent: "main"),
            "ops": .init(parent: "main"),
        ])
        let tree = SATOrgChart.buildTree(doc: doc, agentIDs: ids)
        let layout = SATOrgChart.canvasLayout(tree: tree, collapsed: [])
        XCTAssertLessThan(layout.positions["human"]!.y, layout.positions["main"]!.y)
        XCTAssertNotEqual(layout.positions["research"]?.x, layout.positions["ops"]?.x)
    }

    func testFocusFromHumanIncludesDescendants() {
        let ids = ["human", "main", "research"]
        let doc = SATOrgChart.Document(version: 1, updatedAt: "t", nodes: [
            "human": .init(parent: nil),
            "main": .init(parent: "human"),
            "research": .init(parent: "main"),
        ])
        let tree = SATOrgChart.buildTree(doc: doc, agentIDs: ids)
        let focus = SATOrgChart.focusNodeIDs(tree: tree, focusFromHuman: true)
        XCTAssertTrue(focus.contains("human"))
        XCTAssertTrue(focus.contains("research"))
    }
}
