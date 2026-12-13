import Foundation

enum SATOrgChart {
    static let orgStart = "<!-- MC_ORG_CHART_START -->"
    static let orgEnd = "<!-- MC_ORG_CHART_END -->"
    static let humanID = "human"

    struct Node: Equatable {
        let parent: String?
    }

    struct Document: Equatable {
        let version: Int
        let updatedAt: String
        let nodes: [String: Node]
    }

    struct Tree: Equatable {
        let parentBy: [String: String?]
        let childrenBy: [String: [String]]
        let roots: [String]
    }

    static func parseDocument(raw: String?, agentIDs: [String]) -> (doc: Document, warnings: [String]) {
        var warnings: [String] = []
        let ids = Array(Set(agentIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        let empty = Document(version: 1, updatedAt: ISO8601DateFormatter().string(from: Date()), nodes: [:])

        let content = raw ?? ""
        guard let start = content.range(of: orgStart),
              let end = content.range(of: orgEnd),
              start.upperBound < end.lowerBound
        else {
            var nodes: [String: Node] = [:]
            for id in ids { nodes[id] = Node(parent: nil) }
            return (Document(version: 1, updatedAt: empty.updatedAt, nodes: nodes), warnings)
        }

        let inside = String(content[start.upperBound..<end.lowerBound])
        guard let fence = inside.range(of: "```json", options: .caseInsensitive),
              let fenceEnd = inside.range(of: "```", range: fence.upperBound..<inside.endIndex)
        else {
            warnings.append("Org chart block found, but JSON section is missing.")
            var nodes: [String: Node] = [:]
            for id in ids { nodes[id] = Node(parent: nil) }
            return (Document(version: 1, updatedAt: empty.updatedAt, nodes: nodes), warnings)
        }

        let jsonText = String(inside[fence.upperBound..<fenceEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = jsonText.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            warnings.append("Org chart JSON parse failed.")
            var nodes: [String: Node] = [:]
            for id in ids { nodes[id] = Node(parent: nil) }
            return (Document(version: 1, updatedAt: empty.updatedAt, nodes: nodes), warnings)
        }

        let nodesRaw = parsed["nodes"] as? [String: Any] ?? [:]
        var nodes: [String: Node] = [:]
        for id in ids {
            let parent = ((nodesRaw[id] as? [String: Any])?["parent"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            nodes[id] = Node(parent: parent?.isEmpty == false ? parent : nil)
        }
        let unknown = nodesRaw.keys.filter { !ids.contains($0) }
        if !unknown.isEmpty {
            warnings.append("Org chart references unknown agents: \(unknown.sorted().joined(separator: ", "))")
        }
        let updatedAt = (parsed["updatedAt"] as? String) ?? empty.updatedAt
        return (Document(version: 1, updatedAt: updatedAt, nodes: nodes), warnings)
    }

    static func buildTree(doc: Document, agentIDs: [String]) -> Tree {
        let ids = Array(Set(agentIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        var parentBy: [String: String?] = [:]
        var childrenBy: [String: [String]] = [:]
        for id in ids {
            parentBy[id] = doc.nodes[id]?.parent
            childrenBy[id] = []
        }
        for id in ids {
            if let parent = parentBy[id] ?? nil, childrenBy[parent] != nil {
                childrenBy[parent, default: []].append(id)
            }
        }
        for key in childrenBy.keys {
            childrenBy[key] = (childrenBy[key] ?? []).sorted()
        }
        let roots = ids.filter { id in
            guard let parent = parentBy[id] ?? nil else { return true }
            return childrenBy[parent] == nil
        }.sorted()
        return Tree(parentBy: parentBy, childrenBy: childrenBy, roots: roots)
    }

    static func agentIDsForOrgChart(agents: [AgentSummary]) -> [String] {
        let ids = agents
            .filter { $0.disabled != true }
            .map(\.id)
            .filter { !$0.isEmpty && $0 != humanID }
            .sorted()
        return [humanID] + ids
    }

    static func wouldCreateCycle(doc: Document, agentId: String, nextParent: String?) -> Bool {
        guard let nextParent, !nextParent.isEmpty else { return false }
        if nextParent == agentId { return true }
        var seen = Set<String>()
        var current: String? = nextParent
        while let id = current {
            if id == agentId { return true }
            if seen.contains(id) { return true }
            seen.insert(id)
            current = doc.nodes[id]?.parent
        }
        return false
    }

    static func setParent(doc: Document, agentId: String, parent: String?, agentIDs: [String]) -> (doc: Document, error: String?)? {
        guard agentId != humanID else { return (doc, "Cannot change the workspace owner node.") }
        let normalizedParent = parent?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextParent = normalizedParent?.isEmpty == false ? normalizedParent : nil
        if wouldCreateCycle(doc: doc, agentId: agentId, nextParent: nextParent) {
            return (doc, "That move would create a cycle.")
        }
        var nodes = doc.nodes
        for id in agentIDs where nodes[id] == nil {
            nodes[id] = Node(parent: nil)
        }
        nodes[agentId] = Node(parent: nextParent)
        return (
            Document(
                version: 1,
                updatedAt: ISO8601DateFormatter().string(from: Date()),
                nodes: nodes
            ),
            nil
        )
    }

    static func focusNodeIDs(tree: Tree, focusFromHuman: Bool) -> Set<String> {
        guard focusFromHuman else { return Set(tree.parentBy.keys) }
        var ids = Set<String>()
        func walk(_ id: String) {
            ids.insert(id)
            for child in tree.childrenBy[id] ?? [] { walk(child) }
        }
        if tree.parentBy.keys.contains(humanID) {
            walk(humanID)
        } else {
            tree.roots.forEach { walk($0) }
        }
        return ids
    }

    static func formatOverlay(doc: Document) -> String {
        let tree = buildTree(doc: doc, agentIDs: Array(doc.nodes.keys).sorted())
        var lines: [String] = []
        func walk(_ id: String, prefix: String) {
            lines.append("\(prefix)- @\(id)")
            for kid in tree.childrenBy[id] ?? [] { walk(kid, prefix: "\(prefix)  ") }
        }
        if tree.roots.isEmpty {
            lines = ["- (empty)"]
        } else {
            for root in tree.roots { walk(root, prefix: "") }
        }
        let treeMd = lines.joined(separator: "\n") + "\n"
        let sortedNodes = doc.nodes.keys.sorted().reduce(into: [String: [String: String?]]()) { acc, key in
            acc[key] = ["parent": doc.nodes[key]?.parent]
        }
        let payload: [String: Any] = [
            "version": 1,
            "updatedAt": doc.updatedAt,
            "nodes": sortedNodes,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8)
        else { return "" }
        return """
        \(orgStart)
        ## Org chart (managed by Smart AI Team)

        This section defines reporting relationships for collaboration.
        - Parent/child is explicit.
        - Siblings are derived (same parent).

        ```json
        \(json)
        ```

        ### Tree

        \(treeMd)
        \(orgEnd)

        """
    }

    struct CanvasLayout {
        let positions: [String: CGPoint]
        let canvasSize: CGSize
        let edges: [(parent: String, child: String)]
        let nodeSize: CGSize
    }

    static func canvasLayout(
        tree: Tree,
        collapsed: Set<String>,
        nodeSize: CGSize = CGSize(width: 132, height: 102),
        horizontalSpacing: CGFloat = 36,
        verticalSpacing: CGFloat = 142
    ) -> CanvasLayout {
        var positions: [String: CGPoint] = [:]
        var edges: [(String, String)] = []

        func visibleChildren(_ id: String) -> [String] {
            collapsed.contains(id) ? [] : (tree.childrenBy[id] ?? [])
        }

        func subtreeWidth(_ id: String) -> CGFloat {
            let kids = visibleChildren(id)
            if kids.isEmpty { return nodeSize.width }
            let childWidths = kids.map { subtreeWidth($0) }
            let gaps = horizontalSpacing * CGFloat(max(0, kids.count - 1))
            return max(nodeSize.width, childWidths.reduce(0, +) + gaps)
        }

        func place(_ id: String, depth: Int, leftX: CGFloat) {
            let kids = visibleChildren(id)
            let width = subtreeWidth(id)
            let centerX = leftX + width / 2
            positions[id] = CGPoint(x: centerX, y: CGFloat(depth) * verticalSpacing + nodeSize.height / 2)
            if kids.isEmpty { return }
            var cursor = leftX
            for child in kids {
                let childWidth = subtreeWidth(child)
                place(child, depth: depth + 1, leftX: cursor + (childWidth - nodeSize.width) / 2)
                edges.append((id, child))
                cursor += childWidth + horizontalSpacing
            }
        }

        var cursor: CGFloat = 0
        for root in tree.roots {
            let width = subtreeWidth(root)
            place(root, depth: 0, leftX: cursor)
            cursor += width + horizontalSpacing * 2
        }

        let maxX = positions.values.map(\.x).max() ?? nodeSize.width
        let maxY = positions.values.map(\.y).max() ?? nodeSize.height
        let canvasSize = CGSize(
            width: max(maxX + nodeSize.width, 320),
            height: max(maxY + nodeSize.height + 40, 240)
        )
        return CanvasLayout(positions: positions, canvasSize: canvasSize, edges: edges, nodeSize: nodeSize)
    }
}
