import Foundation

struct SATStudioAPI {
    let client: APIClient
    func imagineModels() async throws -> [SATImagineModel] {
        let r: SATImagineModelsResponse = try await client.request("/api/imagine/models")
        guard r.ok else { throw APIError.decode }; return r.models
    }
    func imagineJobs() async throws -> [SATImagineJob] {
        let r: SATImagineJobsResponse = try await client.request("/api/imagine/jobs")
        guard r.ok else { throw APIError.decode }; return r.jobs
    }
    func imagineJob(_ id: String) async throws -> SATImagineJob {
        let r: SATImagineJobResponse = try await client.request("/api/imagine/jobs/" + SATPathEncoding.encodePathComponent(id))
        guard r.ok else { throw APIError.decode }; return r.job
    }
    func generate(_ request: SATImagineRequest) async throws -> SATImagineJob {
        let r: SATImagineJobResponse = try await client.request("/api/imagine/generate", method: "POST", body: request, retryOnUnauthorized: false, timeout: 180)
        guard r.ok else { throw APIError.decode }; return r.job
    }
    func uploadFrame(_ data: Data) async throws -> String {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw APIError.http(status: 413, message: "Keep images under 8 MB.", code: nil) }
        let r: SATImagineUploadResponse = try await client.uploadStudioImage("/api/imagine/uploads", data: data)
        guard r.ok else { throw APIError.decode }; return r.upload.id
    }
    func imagineAsset(_ id: String, diagnosticID: String? = nil) async throws -> URL {
        try await client.downloadStudioAsset("/api/imagine/assets/" + SATPathEncoding.encodePathComponent(id), diagnosticID: diagnosticID)
    }
    func imagineAssets() async throws -> [SATImagineAsset] {
        let r: SATImagineAssetsResponse = try await client.request("/api/imagine/assets")
        guard r.ok else { throw APIError.decode }; return r.assets
    }
    func imagineLooks() async throws -> SATImagineLooksResponse {
        let r: SATImagineLooksResponse = try await client.request("/api/imagine/looks")
        guard r.ok else { throw APIError.decode }; return r
    }
    func imagineStill(_ path: String, diagnosticID: String? = nil) async throws -> URL {
        // URLs from graph/library documents are untrusted; only these two tenant routes carry media.
        guard SATImagineMediaPath.valid(path) else { throw APIError.invalidURL }
        return try await client.downloadStudioAsset(path, maximumBytes: 25 * 1024 * 1024, diagnosticID: diagnosticID)
    }
    func saveImagineAsset(_ body: SATImagineAssetBody, id: String?) async throws -> SATImagineAsset {
        guard body.valid else { throw APIError.http(status: 400, message: "Name the asset and choose 1–12 different stills.", code: nil) }
        let r: SATImagineAssetResponse = try await client.request("/api/imagine/assets" + (id.map { "/" + SATPathEncoding.encodePathComponent($0) } ?? ""), method: id == nil ? "POST" : "PATCH", body: body, retryOnUnauthorized: false)
        guard r.ok else { throw APIError.decode }; return r.asset
    }
    func deleteImagineAsset(_ id: String) async throws { try await imagineDelete("assets", id: id) }
    func saveImagineBoard(_ body: SATImagineBoardBody, id: String?) async throws -> SATImagineMoodboard {
        let r: SATImagineBoardResponse = try await client.request("/api/imagine/moodboards" + (id.map { "/" + SATPathEncoding.encodePathComponent($0) } ?? ""), method: id == nil ? "POST" : "PATCH", body: body, retryOnUnauthorized: false, timeout: 180)
        guard r.ok else { throw APIError.decode }; return r.moodboard
    }
    func deleteImagineBoard(_ id: String) async throws { try await imagineDelete("moodboards", id: id) }
    private func imagineDelete(_ collection: String, id: String) async throws {
        let r: APIEnvelope = try await client.request("/api/imagine/" + collection + "/" + SATPathEncoding.encodePathComponent(id), method: "DELETE", retryOnUnauthorized: false)
        guard r.ok == true else { throw APIError.decode }
    }
    func imagineGraph() async throws -> SATImagineGraph {
        let r: SATImagineGraphResponse = try await client.request("/api/imagine/graph")
        guard r.ok else { throw APIError.decode }; return r.graph ?? SATImagineGraph()
    }
    func imagineGraphs() async throws -> SATImagineGraphIndex {
        let r: SATImagineGraphIndex = try await client.request("/api/imagine/graphs")
        guard r.ok else { throw APIError.decode }; return r
    }
    func saveImagineGraph(_ graph: SATImagineGraph, sessionID: String?) async throws -> SATImagineGraphResponse {
        struct Body: Encodable { let nodes: [SATImagineGraph.Node]; let edges: [SATImagineGraph.Edge]; let sessionId: String?; enum CodingKeys: String, CodingKey { case nodes, edges, sessionId }; func encode(to encoder: Encoder) throws { var c = encoder.container(keyedBy: CodingKeys.self); try c.encode(nodes, forKey: .nodes); try c.encode(edges, forKey: .edges); try c.encode(sessionId, forKey: .sessionId) } }
        let r: SATImagineGraphResponse = try await client.request("/api/imagine/graph", method: "PUT", body: Body(nodes: graph.nodes, edges: graph.edges, sessionId: sessionID), retryOnUnauthorized: false)
        guard r.ok, r.graph != nil else { throw APIError.decode }; return r
    }
    func createImagineGraph(_ graph: SATImagineGraph, name: String) async throws -> SATImagineGraphResponse {
        struct Body: Encodable { let name: String; let nodes: [SATImagineGraph.Node]; let edges: [SATImagineGraph.Edge] }
        let r: SATImagineGraphResponse = try await client.request("/api/imagine/graphs", method: "POST", body: Body(name: name, nodes: graph.nodes, edges: graph.edges), retryOnUnauthorized: false)
        guard r.ok, r.graph != nil else { throw APIError.decode }; return r
    }
    func openImagineGraph(_ id: String) async throws -> SATImagineGraphResponse {
        let r: SATImagineGraphResponse = try await client.request("/api/imagine/graphs/" + SATPathEncoding.encodePathComponent(id) + "/open", method: "POST", retryOnUnauthorized: false)
        guard r.ok, r.graph != nil else { throw APIError.decode }; return r
    }
    func renameImagineGraph(_ id: String, name: String) async throws -> SATImagineGraphIndex {
        struct Body: Encodable { let name: String }
        let r: SATImagineGraphIndex = try await client.request("/api/imagine/graphs/" + SATPathEncoding.encodePathComponent(id), method: "PATCH", body: Body(name: name), retryOnUnauthorized: false)
        guard r.ok else { throw APIError.decode }; return r
    }
    func deleteImagineGraph(_ id: String) async throws -> SATImagineGraphIndex {
        let r: SATImagineGraphIndex = try await client.request("/api/imagine/graphs/" + SATPathEncoding.encodePathComponent(id), method: "DELETE", retryOnUnauthorized: false)
        guard r.ok else { throw APIError.decode }; return r
    }
    func imagineCustomNodes() async throws -> [SATImagineCustomNode] {
        let r: SATImagineCustomNodesResponse = try await client.request("/api/imagine/nodes")
        guard r.ok else { throw APIError.decode }; return r.nodes
    }
    func builds() async throws -> [SATBuildProject] {
        let r: SATBuildRegistryResponse = try await client.request("/api/build/registry")
        guard r.ok else { throw APIError.decode }; return r.builds
    }
    func files(agent: String, path: String, root: String) async throws -> [FSEntry] {
        guard SATBuildPaths.contains(path, root: root) else { throw APIError.invalidURL }
        let r: FSListResponse = try await client.request("/api/fs/\(SATPathEncoding.encodePathComponent(agent))?op=list&build=1&p=\(SATBuildPaths.query(path))")
        guard r.ok == true else { throw APIError.decode }
        return (r.entries ?? []).filter { SATBuildPaths.contains($0.path, root: root) && !$0.name.hasPrefix(".") }
    }
    func read(agent: String, path: String, root: String) async throws -> String {
        guard SATBuildPaths.contains(path, root: root) else { throw APIError.invalidURL }
        let url = try await client.downloadStudioAsset("/api/fs/\(SATPathEncoding.encodePathComponent(agent))?op=raw&p=\(SATBuildPaths.query(path))", maximumBytes: 200_000)
        defer { try? FileManager.default.removeItem(at: url) }
        return try SATStudioFileContent.read(url)
    }
    func mutate(agent: String, op: String, path: String, root: String, content: String? = nil) async throws {
        guard SATBuildPaths.contains(path, root: root), ["create", "write", "mkdir"].contains(op) else { throw APIError.invalidURL }
        struct Body: Encodable { let op: String; let p: String; let content: String? }
        let r: FSWriteResponse = try await client.request("/api/fs/\(SATPathEncoding.encodePathComponent(agent))", method: "POST", body: Body(op: op, p: path, content: content), retryOnUnauthorized: false)
        guard r.ok == true else { throw APIError.http(status: 400, message: r.error ?? "Could not save this file.", code: nil) }
    }
    func register(_ project: SATBuildProject) async throws {
        struct Body: Encodable { let sitesPath: String; let title: String; let agentIds: [String] }
        let r: APIEnvelope = try await client.request("/api/build/registry", method: "POST", body: Body(sitesPath: project.sitesPath, title: project.title, agentIds: project.agentIds), retryOnUnauthorized: false)
        guard r.ok == true else { throw APIError.decode }
    }
    func assist(agent: String, path: String, root: String, content: String, instruction: String) async throws -> String {
        guard SATBuildPaths.contains(path, root: root) else { throw APIError.invalidURL }
        guard content.utf8.count <= 48_000, (1...8000).contains(instruction.utf16.count) else { throw APIError.http(status: 413, message: "Use AI suggestions with files under 48 KB and instructions under 8000 characters.", code: nil) }
        struct Body: Encodable { let agentId: String; let path: String; let content: String; let instruction: String }
        let r: SATBuildAssistResponse = try await client.request("/api/web-ide/ai-assist", method: "POST", body: Body(agentId: agent, path: path, content: content, instruction: instruction), retryOnUnauthorized: false, timeout: 180)
        guard r.ok else { throw APIError.decode }; return r.reply
    }
    func previewAsset(agent: String, path: String, root: String) async throws -> Data {
        guard SATBuildPaths.contains(path, root: root) else { throw APIError.invalidURL }
        let url = try await client.downloadStudioAsset("/api/fs/\(SATPathEncoding.encodePathComponent(agent))?op=raw&p=\(SATBuildPaths.query(path))", maximumBytes: 25 * 1024 * 1024)
        defer { try? FileManager.default.removeItem(at: url) }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 25 * 1024 * 1024 else { throw APIError.http(status: 413, message: "Preview asset is too large.", code: nil) }
        return try Data(contentsOf: url)
    }
}
