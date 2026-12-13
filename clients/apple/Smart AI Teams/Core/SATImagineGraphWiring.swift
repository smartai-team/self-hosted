import Foundation

struct SATImagineGraphFrame: Equatable { let role: String; let id: String; let captureEnd: Bool? }
struct SATImagineGraphPlan: Equatable { var request: SATImagineRequest; var frames: [SATImagineGraphFrame] }

enum SATImagineGraphWiring {
    static func plan(graph: SATImagineGraph, shotID: String, models: [SATImagineModel], looks: [SATImagineLook], cameras: [SATImagineCamera] = []) throws -> SATImagineGraphPlan {
        guard let shot = graph.nodes.first(where: { $0.id == shotID && $0.type == "shot" }), let model = models.first(where: { $0.id == graph.modelID(shot) }), model.available else { throw issue("Choose an available model for this shot.") }
        guard graph.valid else { throw issue("This graph contains unsupported or invalid nodes.") }
        for edge in graph.edges {
            guard let from = graph.nodes.first(where: { $0.id == edge.source }), let to = graph.nodes.first(where: { $0.id == edge.target }), graph.accepts(source: from, output: edge.sourceHandle ?? "", target: to, input: edge.targetHandle ?? "", models: models) else { throw issue("Disconnect incompatible or circular wires before generating.") }
        }
        func incoming(_ node: SATImagineGraph.Node, _ handle: String) -> SATImagineGraph.Node? { graph.source(node.id, handle) }
        func prompt(_ node: SATImagineGraph.Node?, depth: Int = 0) -> String {
            guard let node, depth <= 8 else { return "" }
            if node.type == "mix", node.mixKind == "prompt" { return [prompt(incoming(node, "a"), depth: depth + 1), prompt(incoming(node, "b"), depth: depth + 1)].filter { !$0.isEmpty }.joined(separator: ". ") }
            let own = node.text("prompt").trimmingCharacters(in: .whitespacesAndNewlines)
            if ["prompt", "custom"].contains(node.type) {
                let a = prompt(incoming(node, "a"), depth: depth + 1)
                let wired = a.isEmpty ? prompt(incoming(node, "prompt"), depth: depth + 1) : a
                return [wired, own].filter { !$0.isEmpty }.joined(separator: ". ")
            }
            return own
        }
        func camera(_ node: SATImagineGraph.Node?, depth: Int = 0) -> [(String, String?)] {
            guard let node, depth <= 8 else { return [] }
            if node.type == "mix", node.mixKind == "camera" { return Array((camera(incoming(node, "a"), depth: depth + 1) + camera(incoming(node, "b"), depth: depth + 1)).prefix(2)) }
            let id = node.text("cameraId")
            guard ["camera", "custom"].contains(node.type), !id.isEmpty else { return [] }
            return [(id, id == "custom" ? String(node.text("cameraPrompt").prefix(100)) : nil)]
        }
        func look(_ node: SATImagineGraph.Node?, depth: Int = 0) -> (String?, String?) {
            guard let node, depth <= 8 else { return (nil, nil) }
            if node.type == "mix", node.mixKind == "look" {
                let a = look(incoming(node, "a"), depth: depth + 1); let b = look(incoming(node, "b"), depth: depth + 1)
                return (a.0 ?? b.0, [a.1, b.1].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". "))
            }
            guard ["moodboard", "custom"].contains(node.type) else { return (nil, nil) }
            let id = node.text("lookId"); let text = looks.first { $0.id == id }?.resolvedPrompt ?? node.text("prompt")
            return (id.isEmpty ? nil : id, text.isEmpty ? nil : text)
        }
        let wiredPrompt = prompt(incoming(shot, "prompt"))
        let text = wiredPrompt.isEmpty ? shot.text("prompt").trimmingCharacters(in: .whitespacesAndNewlines) : wiredPrompt
        guard (3...4000).contains(text.utf16.count) else { throw issue("Write a prompt between 3 and 4000 characters.") }
        let aspect = shot.text("aspectRatio").isEmpty ? model.defaultAspect : shot.text("aspectRatio")
        guard model.aspects.contains(aspect) else { throw issue("Choose an aspect ratio supported by this model.") }
        if shot.number("durationSec") != nil, shot.integer("durationSec") == nil { throw issue("Choose a supported duration.") }
        let duration = shot.integer("durationSec") ?? model.defaultDurationSec
        if model.kind == "video", let duration, (!(2...12).contains(duration) || model.durationSecOptions.map { !SATImagineInputPolicy.durations($0).contains(duration) } == true) { throw issue("Choose a duration supported by this model.") }
        let resolution = shot.text("resolution").isEmpty ? model.capabilities.defaultResolution : shot.text("resolution")
        if let resolution, let options = model.capabilities.resolutionOptions, !options.contains(resolution) { throw issue("Choose a resolution supported by this model.") }
        var request = SATImagineRequest(modelId: model.id, prompt: text, aspectRatio: aspect, durationSec: model.kind == "video" ? duration : nil, resolution: resolution)
        let cams = camera(incoming(shot, "camera")); let mix = camera(incoming(shot, "cameraMix"))
        request.cameraId = cams.first?.0 ?? nonempty(shot.text("cameraId"))
        request.cameraMixId = cams.dropFirst().first?.0 ?? mix.first?.0 ?? nonempty(shot.text("cameraMixId"))
        request.cameraPrompt = cams.first?.1; request.cameraMixPrompt = cams.dropFirst().first?.1 ?? mix.first?.1
        if request.cameraMixId == request.cameraId, request.cameraId != "custom" { request.cameraMixId = nil; request.cameraMixPrompt = nil }
        for id in [request.cameraId, request.cameraMixId].compactMap({ $0 }) {
            if id == "custom" { continue }
            guard let camera = cameras.first(where: { $0.id == id }) else { throw issue("Refresh the camera catalog before generating.") }
            if camera.requiresNativeMotion == true {
                guard camera.nativeAvailable == true else { throw issue("This camera movement is unavailable from your provider.") }
                guard model.id == "higgsfield-dop" else { throw issue("This native camera movement requires Higgsfield DoP.") }
            }
        }
        request.cameraFixed = model.capabilities.cameraFixed == true ? shot.flag("cameraFixed") || request.cameraId == "static" : nil
        request.enhancePrompt = model.capabilities.enhancePrompt == true ? true : nil
        let style = look(incoming(shot, "look")); request.lookId = style.0 ?? nonempty(shot.text("lookId")); request.lookPrompt = style.1
        if let seed = shot.number("seed") { guard seed.rounded() == seed, (1...1_000_000).contains(seed) else { throw issue("Seed must be 1–1000000.") }; request.seed = Int(seed) }
        var frames: [SATImagineGraphFrame] = []
        for role in ["reference", "source", "start", "end"] {
            guard let edge = graph.edges.first(where: { $0.target == shotID && $0.targetHandle == role }) else { continue }
            guard model.capabilities.frames.contains(role) else { throw issue("The wired \(role) frame is unsupported by this model. Disconnect it first.") }
            guard let node = graph.nodes.first(where: { $0.id == edge.source }), ["cast", "shot"].contains(node.type) else { throw issue("Connect a still or a completed shot to \(role).") }
            let id = node.type == "cast" ? node.text("assetId") : nonempty(node.text("jobId")) ?? node.text("assetId")
            guard !id.isEmpty else { throw issue("Generate the connected shot before using it as a frame.") }
            if node.type == "shot", node.text("status") != "completed" { throw issue("Wait for the connected shot to finish.") }
            let video = node.text("mimeType").hasPrefix("video/")
            frames.append(SATImagineGraphFrame(role: role, id: id, captureEnd: video ? edge.sourceHandle == "lastFrame" : nil))
            request.setFrame(role: role, id: id)
        }
        if model.capabilities.requiresStart, !frames.contains(where: { $0.role == "start" }) { throw issue("Connect a starting image to this shot.") }
        return SATImagineGraphPlan(request: request, frames: frames)
    }
    private static func nonempty(_ s: String) -> String? { s.isEmpty ? nil : s }
    static func issue(_ message: String) -> APIError { .http(status: 400, message: message, code: nil) }
}
