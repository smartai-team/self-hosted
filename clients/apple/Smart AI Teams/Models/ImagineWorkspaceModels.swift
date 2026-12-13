import Foundation

struct SATImagineAsset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var handle: String
    var kind: String
    var stillIds: [String]
    var urls: [String]
    var notes: String?
    var createdAt: String
    var updatedAt: String?
}
struct SATImagineAssetBody: Codable, Equatable {
    var name: String = ""
    var kind: String = "cast"
    var stillIds: [String] = []
    var notes: String = ""
    var handle: String = ""
    var valid: Bool { (1...48).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count) && ["cast", "prop", "scene"].contains(kind) && (1...12).contains(stillIds.count) && Set(stillIds).count == stillIds.count && notes.utf16.count <= 400 && handle.utf16.count <= 32 }
    var normalized: Self {
        var body = self
        body.name = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        body.notes = notes.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        body.handle = handle.isEmpty ? "" : SATImagineText.handle(handle)
        return body
    }
    func matches(_ row: SATImagineAsset) -> Bool { row.name == name && row.kind == kind && row.stillIds == stillIds && (row.notes ?? "") == notes && (handle.isEmpty || SATImagineText.matchesUniqueHandle(row.handle, desired: handle)) }
}
struct SATImagineCamera: Decodable, Identifiable, Equatable { let id: String; let label: String; let hint: String; let nativeAvailable: Bool?; let requiresNativeMotion: Bool? }
struct SATImagineLook: Decodable, Identifiable, Equatable {
    struct Contract: Decodable, Equatable { let lighting: String; let palette: [String]; let contrast: String; let grain: String; let texture: String }
    let id: String
    let label: String
    let hint: String
    let prompt: String
    var contract: Contract? = nil
    var resolvedPrompt: String {
        guard let c = contract else { return prompt }
        var parts = ["\(label) look contract — match this grade exactly; new subjects and framing are allowed"]
        if !c.lighting.isEmpty { parts.append("lighting: " + c.lighting) }
        if !c.palette.isEmpty { parts.append("palette: " + c.palette.joined(separator: ", ")) }
        if !c.contrast.isEmpty { parts.append("contrast: " + c.contrast) }
        if !c.grain.isEmpty { parts.append("grain: " + c.grain) }
        if !c.texture.isEmpty { parts.append("texture: " + c.texture) }
        return String(parts.joined(separator: ". ").prefix(800))
    }
}
struct SATImagineMoodboard: Decodable, Identifiable, Equatable {
    let id: String; var name: String; let lookId: String; var assetIds: [String]; let urls: [String]; let createdAt: String
}
struct SATImagineLooksResponse: Decodable { let ok: Bool; let cameras: [SATImagineCamera]; let looks: [SATImagineLook]; let moodboards: [SATImagineMoodboard] }
struct SATImagineAssetsResponse: Decodable { let ok: Bool; let assets: [SATImagineAsset] }
struct SATImagineAssetResponse: Decodable { let ok: Bool; let asset: SATImagineAsset }
struct SATImagineBoardResponse: Decodable { let ok: Bool; let moodboard: SATImagineMoodboard }
struct SATImagineBoardBody: Encodable, Equatable { var name: String; var assetIds: [String]; var retrain: Bool? = nil }

struct SATImagineGraph: Codable, Equatable {
    var nodes: [Node] = []
    var edges: [Edge] = []
    struct Point: Codable, Equatable { var x: Double; var y: Double }
    struct Node: Codable, Equatable, Identifiable {
        var id: String
        var type: String
        var position: Point
        // Preserve all web node fields while editing individual native controls.
        var data: [String: SATJSONValue]
        func text(_ key: String) -> String { data[key]?.stringValue ?? "" }
        func number(_ key: String) -> Double? { if case .number(let v) = data[key] { return v }; return nil }
        func integer(_ key: String) -> Int? { guard let n = number(key), n.isFinite, n.rounded() == n, n >= -1_000_000, n <= 1_000_000 else { return nil }; return Int(n) }
        func flag(_ key: String) -> Bool { data[key] == .bool(true) }
        var label: String { let name = text("name"); let label = text("label"); return !name.isEmpty ? name : !label.isEmpty ? label : Self.titles[type] ?? type.capitalized }
        static let titles = ["cast": "Asset", "prompt": "Prompt", "model": "Model", "shot": "Shot", "camera": "Camera", "moodboard": "Look", "mix": "Mix", "custom": "Custom"]
        var mixKind: String { let raw = text("mixKind").isEmpty ? text("operator") : text("mixKind"); return ["prompt", "mix-prompt"].contains(raw) ? "prompt" : ["camera", "mix-camera"].contains(raw) ? "camera" : "look" }
        var outputs: [String] {
            switch type {
            case "cast": return ["image"]
            case "shot": return text("mimeType").hasPrefix("video/") ? ["image", "lastFrame"] : ["image"]
            case "prompt": return ["prompt"]
            case "model": return ["model"]
            case "camera": return ["camera"]
            case "moodboard": return ["look"]
            case "mix": return [mixKind]
            case "custom": return ["prompt", "look", "camera"]
            default: return []
            }
        }
    }
    struct Edge: Codable, Equatable, Identifiable { var id: String; var source: String; var target: String; var sourceHandle: String?; var targetHandle: String? }
    static func starter(model: String) -> Self {
        Self(nodes: [Node(id: "model_main", type: "model", position: Point(x: 30, y: 30), data: ["modelId": .string(model)]), Node(id: "prompt_main", type: "prompt", position: Point(x: 30, y: 190), data: ["prompt": .string("")]), Node(id: "shot_main", type: "shot", position: Point(x: 360, y: 90), data: ["modelId": .string(model)])], edges: [Edge(id: "e_model_shot", source: "model_main", target: "shot_main", sourceHandle: "model", targetHandle: "model"), Edge(id: "e_prompt_shot", source: "prompt_main", target: "shot_main", sourceHandle: "prompt", targetHandle: "prompt")])
    }
    func source(_ target: String, _ handle: String) -> Node? { guard let edge = edges.first(where: { $0.target == target && $0.targetHandle == handle }) else { return nil }; return nodes.first { $0.id == edge.source } }
    func modelID(_ shot: Node) -> String { let wired = source(shot.id, "model")?.text("modelId") ?? ""; return wired.isEmpty ? shot.text("modelId") : wired }
    func inputs(_ node: Node, models: [SATImagineModel]) -> [String] {
        if node.type == "shot" { return ["prompt", "model", "camera", "cameraMix", "look"] + (models.first { $0.id == modelID(node) }?.capabilities.frames ?? ["reference", "source", "start", "end"]) }
        if node.type == "mix" { return ["a", "b"] }
        if node.type == "custom" { return ["a", "b", "prompt", "look", "camera"] }
        return []
    }
    func outputs(_ node: Node, models: [SATImagineModel]) -> [String] {
        if node.type == "shot", node.text("mimeType").hasPrefix("video/") || models.first(where: { $0.id == modelID(node) })?.kind == "video" { return ["image", "lastFrame"] }
        return node.outputs
    }
    func accepts(source: Node, output: String, target: Node, input: String, models: [SATImagineModel]) -> Bool {
        guard source.id != target.id, outputs(source, models: models).contains(output), inputs(target, models: models).contains(input) else { return false }
        let out = ["image", "lastFrame"].contains(output) ? "image" : output
        let inn = ["reference", "source", "start", "end"].contains(input) ? "image" : input == "cameraMix" ? "camera" : ["a", "b"].contains(input) ? target.mixKind : input
        guard out == inn else { return false }
        // Reject cycles; web prompt/mix evaluation has a depth bound, but a cycle is never useful.
        var visited = Set<String>(); var pending = [target.id]
        while let next = pending.popLast() { if next == source.id { return false }; if visited.insert(next).inserted { pending += edges.filter { $0.source == next && !($0.target == target.id && $0.targetHandle == input) }.map(\.target) } }
        return true
    }
    mutating func connect(source: Node?, output: String?, target: Node, input: String) {
        edges.removeAll { $0.target == target.id && $0.targetHandle == input }
        if let source, let output { edges.append(Edge(id: UUID().uuidString, source: source.id, target: target.id, sourceHandle: output, targetHandle: input)) }
    }
    var editContent: Self {
        var copy = self
        for i in copy.nodes.indices where copy.nodes[i].type == "shot" {
            for key in ["status", "mimeType", "error", "assetUrl"] { copy.nodes[i].data.removeValue(forKey: key) }
        }
        return copy
    }
    var valid: Bool { nodes.count <= 500 && edges.count <= 1000 && Set(nodes.map(\.id)).count == nodes.count && nodes.allSatisfy { Self.Node.titles[$0.type] != nil && !$0.id.isEmpty && $0.position.x.isFinite && $0.position.y.isFinite } && edges.allSatisfy { edge in nodes.contains { $0.id == edge.source } && nodes.contains { $0.id == edge.target } } }
}
struct SATImagineGraphSummary: Decodable, Equatable, Identifiable { var id: String; var name: String; var createdAt: String; var updatedAt: String; var nodeCount: Int }
struct SATImagineGraphResponse: Decodable { let ok: Bool; let graph: SATImagineGraph?; let activeId: String?; let graphs: [SATImagineGraphSummary]? }
struct SATImagineGraphIndex: Decodable { let ok: Bool; let activeId: String?; let graphs: [SATImagineGraphSummary] }
struct SATImagineCustomNode: Decodable, Identifiable { let id: String; let label: String; let `operator`: String; let lookId: String?; let cameraId: String?; let prompt: String? }
struct SATImagineCustomNodesResponse: Decodable { let ok: Bool; let nodes: [SATImagineCustomNode] }

enum SATImagineWriteOutcome {
    static func uncertain(_ error: Error) -> Bool {
        guard let status = (error as? APIError)?.statusCode else { return true }
        // Generic400 can follow paid work/persistence in the existing Imagine routes.
        // Only authentication/access rejection proves the handler did not run.
        return status != 401 && status != 403
    }
}

enum SATImagineText {
    static func name(_ value: String) -> String { value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
    static func handle(_ value: String) -> String {
        let decomposed = value.decomposedStringWithCompatibilityMapping.replacingOccurrences(of: "[\\u0300-\\u036f]", with: "", options: .regularExpression).lowercased()
        let slug = decomposed.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-")).replacingOccurrences(of: "^[0-9]+", with: "", options: .regularExpression)
        return String(slug.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
    static func matchesUniqueHandle(_ actual: String, desired: String) -> Bool {
        let slug = handle(desired); let base = slug.isEmpty ? "asset" : slug
        if actual == base { return true }
        for n in 2..<100 { let suffix = "-\(n)"; if actual == String(base.prefix(32 - suffix.count)) + suffix { return true } }
        let prefix = String(base.prefix(24)) + "-"
        return actual.hasPrefix(prefix) && actual.dropFirst(prefix.count).count == 6 && actual.dropFirst(prefix.count).allSatisfy { $0.isASCII && ($0.isNumber || $0.isLowercase) }
    }
}
