import SwiftUI
import AVFoundation
import UIKit

@MainActor
struct SATImagineContext {
    let scope: SATWorkspaceScope
    let api: SATStudioAPI?
    let allowed: () -> Bool
    let denied: () -> Void
    var current: Bool { !Task.isCancelled && allowed() }
    func check() throws { guard current else { throw CancellationError() } }
    func report(_ error: Error) { if current, (error as? APIError)?.statusCode == 403 { denied() } }
    func trace(_ stage: String, _ outcome: String, id: String, started: ContinuousClock.Instant, error: Error? = nil) async {
        guard let url = scope.baseURL else { return }
        let seconds = Double(started.duration(to: .now).components.attoseconds) / 1e18 + Double(started.duration(to: .now).components.seconds)
        await SATAgentProfileDiagnostics.shared.record(stage: "imagine_" + stage, outcome: outcome, request: id, scope: SATAgentProfileDiagnostics.scope(url), elapsed: seconds, fields: ["code": error.map(SATAgentProfileDiagnostics.errorCode) ?? "none"])
    }
}

/// Kept by workspace/account so tab changes and entitlement revalidation never discard drafts or uncertain receipts.
@MainActor
enum SATImagineWorkspaceMemory {
    private static var graphs: [SATWorkspaceScope: SATImagineGraphState] = [:]
    private static var libraries: [SATWorkspaceScope: SATImagineLibraryState] = [:]
    static func graph(_ scope: SATWorkspaceScope) -> SATImagineGraphState { if let saved = graphs[scope] { return saved }; let saved = SATImagineGraphState(); graphs[scope] = saved; return saved }
    static func library(_ scope: SATWorkspaceScope) -> SATImagineLibraryState { if let saved = libraries[scope] { return saved }; let saved = SATImagineLibraryState(); libraries[scope] = saved; return saved }
}

@MainActor @Observable
final class SATImagineGraphState {
    var graph = SATImagineGraph()
    var baseline = SATImagineGraph()
    var activeID: String?
    var baselineActiveID: String?
    var sessions: [SATImagineGraphSummary] = []
    var customNodes: [SATImagineCustomNode] = []
    var ready = false
    var busy = false
    var error: String?
    var pending: Pending?
    var uncertainShots = Set<String>()
    private var latestJobs: [SATImagineJob] = []
    private var demoSaved: [String: SATImagineGraph] = [:]
    private var undoStack: [SATImagineGraph] = []
    private var redoStack: [SATImagineGraph] = []
    deinit {}
    enum Pending {
        case save(SATImagineGraph, String?)
        case create(SATImagineGraph, String, Set<String>)
        case open(String)
        case rename(String, String)
        case delete(String)
    }
    var dirty: Bool { graph.editContent != baseline.editContent || activeID != baselineActiveID }
    var editable: Bool { ready && !busy && pending == nil }
    var name: String { sessions.first { $0.id == activeID }?.name ?? "Untitled graph" }
    var canUndo: Bool { !undoStack.isEmpty && editable }
    var canRedo: Bool { !redoStack.isEmpty && editable }
    func edit(_ change: (inout SATImagineGraph) -> Void) {
        guard editable else { return }
        undoStack.append(graph); undoStack = Array(undoStack.suffix(30)); redoStack = []; change(&graph)
    }
    func undo() { guard canUndo, let last = undoStack.popLast() else { return }; redoStack.append(graph); restoreHistory(last) }
    func redo() { guard canRedo, let last = redoStack.popLast() else { return }; undoStack.append(graph); restoreHistory(last) }
    private func restoreHistory(_ snapshot: SATImagineGraph) {
        // Undo applies to graph authoring, not to receipts for already admitted work.
        let receipts = Dictionary(graph.nodes.filter { $0.type == "shot" && !$0.text("jobId").isEmpty }.map { ($0.id, $0.data) }, uniquingKeysWith: { first, _ in first })
        graph = snapshot
        for i in graph.nodes.indices where graph.nodes[i].type == "shot" {
            guard let receipt = receipts[graph.nodes[i].id] else { continue }
            for key in ["jobId", "status", "mimeType", "error", "assetUrl"] {
                if let value = receipt[key] { graph.nodes[i].data[key] = value }
            }
        }
        applyJobs(latestJobs)
    }
    func newGraph(model: String) { guard editable, !dirty else { return }; activeID = nil; graph = .starter(model: model); undoStack = []; redoStack = [] }
    func update(_ node: SATImagineGraph.Node) { edit { graph in if let i = graph.nodes.firstIndex(where: { $0.id == node.id }) { graph.nodes[i] = node } } }
    func add(type: String, model: String, asset: SATImagineAsset? = nil, custom: SATImagineCustomNode? = nil) -> String? {
        guard editable, graph.nodes.count < 500 else { return nil }
        let id = UUID().uuidString
        var data: [String: SATJSONValue] = ["modelId": .string(model)]
        if type == "mix" { data["mixKind"] = .string("look") }
        if let asset, let still = asset.stillIds.first { data = ["assetId": .string(still), "name": .string(asset.name), "kind": .string(asset.kind), "handle": .string(asset.handle), "url": .string(asset.urls.first ?? SATImagineMediaPath.path(id: still))] }
        if let custom { data = ["defId": .string(custom.id), "label": .string(custom.label), "operator": .string(custom.operator), "lookId": .string(custom.lookId ?? ""), "cameraId": .string(custom.cameraId ?? ""), "prompt": .string(custom.prompt ?? "")] }
        let n = graph.nodes.count
        edit { $0.nodes.append(.init(id: id, type: type, position: .init(x: Double(n % 3) * 300 + 30, y: Double(n / 3) * 170 + 30), data: data)) }
        return id
    }
    func remove(_ id: String) { edit { $0.nodes.removeAll { $0.id == id }; $0.edges.removeAll { $0.source == id || $0.target == id } } }
    func applyJobs(_ jobs: [SATImagineJob]) {
        latestJobs = jobs
        for job in jobs {
            for i in graph.nodes.indices where graph.nodes[i].text("jobId") == job.id {
                graph.nodes[i].data.merge(["status": .string(job.status), "mimeType": .string(job.mimeType ?? ""), "error": .string(job.error ?? ""), "assetUrl": .string(SATImagineMediaPath.path(id: job.id))], uniquingKeysWith: { _, new in new })
            }
        }
    }
    func load(_ ctx: SATImagineContext, model: String, force: Bool = false) async {
        guard ctx.current, !busy, !ready || force else { return }
        busy = true; error = nil; defer { busy = false }
        if ctx.scope.preview {
            if !ready { graph = .starter(model: model); graph.nodes[1].data["prompt"] = .string("A calm workspace with warm afternoon light"); baseline = graph; ready = true }
            return
        }
        guard let api = ctx.api else { error = "Workspace not connected."; return }
        do {
            async let doc = SATWorkflowAccessRead.result(operation: { try await api.imagineGraph() }, onDenied: { ctx.report(APIError.http(status: 403, message: "Access denied", code: nil)) })
            async let index = SATWorkflowAccessRead.result(operation: { try await api.imagineGraphs() }, onDenied: { ctx.report(APIError.http(status: 403, message: "Access denied", code: nil)) })
            let (docResult, indexResult) = await (doc, index)
            let loaded = try docResult.get(); let saved = try indexResult.get()
            try ctx.check()
            if let pending {
                guard confirmed(pending, graph: loaded, index: saved) else { sessions = saved.graphs; error = "The change is still unconfirmed. Check again before making another change."; return }
                self.pending = nil
            } else if dirty && ready { error = "Save your edits before reloading, or discard them below."; return }
            graph = loaded.nodes.isEmpty ? .starter(model: model) : loaded; baseline = loaded
            sessions = saved.graphs; activeID = saved.activeId; baselineActiveID = saved.activeId; ready = true; undoStack = []; redoStack = []; applyJobs(latestJobs)
            do { customNodes = try await api.imagineCustomNodes() } catch { ctx.report(error) }
        } catch { ctx.report(error); self.error = UserFacingError.message(for: error) }
    }
    func confirmed(_ pending: Pending, graph: SATImagineGraph, index: SATImagineGraphIndex) -> Bool {
        switch pending {
        case .save(let sent, let id): return sent == graph && index.activeId == id
        case .create(let sent, let name, let before): return sent == graph && index.graphs.contains { !before.contains($0.id) && $0.id == index.activeId && $0.name == name }
        case .open(let id): return index.activeId == id
        case .rename(let id, let name): return index.graphs.contains { $0.id == id && $0.name == name }
        case .delete(let id): return !index.graphs.contains { $0.id == id }
        }
    }
    func discard() { guard editable else { return }; graph = baseline; activeID = baselineActiveID; applyJobs(latestJobs); undoStack = []; redoStack = [] }
    func save(_ ctx: SATImagineContext, models: [SATImagineModel] = [], name rawName: String? = nil) async {
        let name = rawName.map(SATImagineText.name)
        guard ctx.current, editable else { return }
        guard graph.valid else { error = "This graph contains unsupported nodes or invalid positions. Remove the unsupported node before saving."; return }
        for edge in graph.edges {
            guard let from = graph.nodes.first(where: { $0.id == edge.source }), let to = graph.nodes.first(where: { $0.id == edge.target }), graph.accepts(source: from, output: edge.sourceHandle ?? "", target: to, input: edge.targetHandle ?? "", models: models) else { error = "Disconnect incompatible or circular wires before saving."; return }
        }
        if let name, !(1...48).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count) { error = "Use a graph name of 1–48 characters."; return }
        busy = true; error = nil; defer { busy = false }
        let sent = graph
        if ctx.scope.preview {
            if let name { let id = UUID().uuidString; activeID = id; sessions.insert(.init(id: id, name: name, createdAt: "", updatedAt: "", nodeCount: sent.nodes.count), at: 0) }
            if let id = activeID { demoSaved[id] = sent }; baseline = sent; baselineActiveID = activeID; return
        }
        guard let api = ctx.api else { error = "Workspace not connected."; return }
        let attempt: Pending = name.map { .create(sent, $0, Set(sessions.map(\.id))) } ?? .save(sent, activeID)
        let id = UUID().uuidString; let clock = ContinuousClock.now
        await ctx.trace("graph_save", "start", id: id, started: clock)
        do {
            // Detect web changes before overwriting the shared working graph.
            async let remote = SATWorkflowAccessRead.result(operation: { try await api.imagineGraph() }, onDenied: { ctx.report(APIError.http(status: 403, message: "Access denied", code: nil)) })
            async let index = SATWorkflowAccessRead.result(operation: { try await api.imagineGraphs() }, onDenied: { ctx.report(APIError.http(status: 403, message: "Access denied", code: nil)) })
            let (remoteResult, indexResult) = await (remote, index)
            let doc = try remoteResult.get(); let saved = try indexResult.get(); try ctx.check()
            guard name != nil || (doc == baseline && saved.activeId == baselineActiveID) else { error = "This graph changed on another device. Save a copy after reloading, or discard your local edits and reload."; return }
            // Mark before dispatch, retaining the barrier if access changes during the request.
            pending = attempt
            let result = try await (name == nil ? api.saveImagineGraph(sent, sessionID: activeID) : api.createImagineGraph(sent, name: name!))
            guard let graph = result.graph, graph == sent else { throw APIError.decode }
            self.graph = graph; baseline = graph; activeID = result.activeId; baselineActiveID = result.activeId; sessions = result.graphs ?? sessions; pending = nil; applyJobs(latestJobs)
            await ctx.trace("graph_save", "complete", id: id, started: clock)
        } catch {
            if pending != nil, !SATImagineWriteOutcome.uncertain(error) { pending = nil }
            ctx.report(error); self.error = pending == nil ? UserFacingError.message(for: error) : "Save unconfirmed. Check status before saving again. Your local graph is kept."
            await ctx.trace("graph_save", pending == nil ? "failed" : "unconfirmed", id: id, started: clock, error: error)
        }
    }
    func sessionAction(_ rawAction: Pending, _ ctx: SATImagineContext) async {
        let action: Pending
        if case .rename(let id, let rawName) = rawAction {
            let name = SATImagineText.name(rawName)
            guard (1...48).contains(name.utf16.count) else { error = "Use a graph name of 1–48 characters."; return }
            action = .rename(id, name)
        } else { action = rawAction }
        guard ctx.current, editable, !dirty else { error = "Save or discard your edits first."; return }
        busy = true; error = nil; defer { busy = false }
        if ctx.scope.preview {
            switch action {
            case .rename(let id, let name): if let i = sessions.firstIndex(where: { $0.id == id }) { sessions[i].name = name }
            case .delete(let id): sessions.removeAll { $0.id == id }; if activeID == id { activeID = nil }
            case .open(let id): if let doc = demoSaved[id] { graph = doc; baseline = doc; activeID = id; baselineActiveID = id }
            default: break
            }; return
        }
        guard let api = ctx.api else { return }
        do {
            try ctx.check(); pending = action
            switch action {
            case .open(let id): let r = try await api.openImagineGraph(id); guard let doc = r.graph else { throw APIError.decode }; graph = doc; baseline = doc; activeID = r.activeId; sessions = r.graphs ?? sessions
            case .rename(let id, let name): let r = try await api.renameImagineGraph(id, name: name); sessions = r.graphs; activeID = r.activeId
            case .delete(let id): let r = try await api.deleteImagineGraph(id); sessions = r.graphs; activeID = r.activeId
            default: pending = nil; return
            }
            pending = nil; baselineActiveID = activeID; applyJobs(latestJobs); undoStack = []; redoStack = []
        } catch { if !SATImagineWriteOutcome.uncertain(error) { pending = nil }; ctx.report(error); self.error = pending == nil ? UserFacingError.message(for: error) : "Change unconfirmed. Check status before continuing." }
    }
    func run(_ shotID: String, models: [SATImagineModel], looks: [SATImagineLook], cameras: [SATImagineCamera] = [], ctx: SATImagineContext, onJob: (SATImagineJob) -> Void) async {
        guard ctx.current, editable, !uncertainShots.contains(shotID), let node = graph.nodes.first(where: { $0.id == shotID }), !["queued", "running", "unconfirmed"].contains(node.text("status")) else { return }
        busy = true; error = nil; defer { busy = false }
        var submitted = false
        do {
            var plan = try SATImagineGraphWiring.plan(graph: graph, shotID: shotID, models: models, looks: looks, cameras: cameras)
            if ctx.scope.preview {
                let job = SATImagineJob(id: UUID().uuidString, status: "completed", modelId: plan.request.modelId, prompt: plan.request.prompt, aspectRatio: plan.request.aspectRatio, durationSec: plan.request.durationSec, resolution: plan.request.resolution, createdAt: SATDateFormat.encodeISO(Date()), mimeType: models.first { $0.id == plan.request.modelId }?.kind == "video" ? "video/mp4" : "image/jpeg", error: nil)
                attach(job, to: shotID); onJob(job); return
            }
            guard let api = ctx.api else { throw SATImagineGraphWiring.issue("Workspace not connected.") }
            for frame in plan.frames where frame.captureEnd != nil {
                let file = try await api.imagineAsset(frame.id); defer { try? FileManager.default.removeItem(at: file) }
                try ctx.check()
                let asset = AVURLAsset(url: file)
                let duration = try await asset.load(.duration)
                let generator = AVAssetImageGenerator(asset: asset); generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width: 1800, height: 1800)
                let seconds = frame.captureEnd == true ? max(0, duration.seconds - 0.05) : 0
                guard seconds.isFinite else { throw APIError.decode }
                let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
                guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { throw APIError.decode }
                try ctx.check(); let id = try await api.uploadFrame(data); try ctx.check(); plan.request.setFrame(role: frame.role, id: id)
            }
            try ctx.check(); submitted = true; uncertainShots.insert(shotID)
            let job = try await api.generate(plan.request)
            attach(job, to: shotID); uncertainShots.remove(shotID)
            if ctx.current { onJob(job) }
        } catch {
            if !submitted || !SATImagineWriteOutcome.uncertain(error) { uncertainShots.remove(shotID) }
            ctx.report(error); self.error = uncertainShots.contains(shotID) ? "Generation unconfirmed. Check the Composer gallery; this shot is locked to prevent a duplicate charge." : UserFacingError.message(for: error)
        }
    }
    private func attach(_ job: SATImagineJob, to id: String) {
        guard let i = graph.nodes.firstIndex(where: { $0.id == id }) else { return }
        graph.nodes[i].data.merge(["jobId": .string(job.id), "status": .string(job.status), "assetUrl": .string(SATImagineMediaPath.path(id: job.id)), "mimeType": .string(job.mimeType ?? ""), "error": .string(job.error ?? "")], uniquingKeysWith: { _, value in value })
    }
}

@MainActor @Observable
final class SATImagineLibraryState {
    var assets: [SATImagineAsset] = []
    var looks: [SATImagineLook] = []
    var cameras: [SATImagineCamera] = []
    var boards: [SATImagineMoodboard] = []
    var loaded = false
    var busy = false
    var error: String?
    var assetDraft = SATImagineAssetBody()
    var editingID: String?
    var boardDraft = SATImagineBoardBody(name: "", assetIds: [])
    var editingBoardID: String?
    var pending: Pending?
    private var assetDraftKey: String? = "new"
    private var boardDraftKey: String? = "new"
    private var assetDrafts: [String: SATImagineAssetBody] = [:]
    private var boardDrafts: [String: SATImagineBoardBody] = [:]
    deinit {}
    enum Pending { case asset(SATImagineAssetBody, String?, Set<String>); case board(SATImagineBoardBody, String?, Set<String>); case deleteAsset(String); case deleteBoard(String) }
    var editable: Bool { !busy && pending == nil }
    func begin(_ asset: SATImagineAsset?) {
        guard editable else { return }
        stashAsset()
        let key = asset?.id ?? "new"; assetDraftKey = key; editingID = asset?.id
        assetDraft = assetDrafts[key] ?? asset.map { .init(name: $0.name, kind: $0.kind, stillIds: $0.stillIds, notes: $0.notes ?? "", handle: $0.handle) } ?? .init()
    }
    func beginFromJob(_ job: SATImagineJob) {
        guard editable else { return }
        stashAsset()
        let key = "job:" + job.id; assetDraftKey = key; editingID = nil
        assetDraft = assetDrafts[key] ?? .init(name: String(job.prompt.prefix(48)), kind: "cast", stillIds: [job.id])
    }
    func beginBoard(_ board: SATImagineMoodboard?) {
        guard editable else { return }
        if let key = boardDraftKey { boardDrafts[key] = boardDraft }
        let key = board?.id ?? "new"; boardDraftKey = key; editingBoardID = board?.id
        boardDraft = boardDrafts[key] ?? board.map { .init(name: $0.name, assetIds: $0.assetIds) } ?? .init(name: "", assetIds: [])
    }
    func discardAssetDraft() { guard editable else { return }; finishAssetDraft() }
    func discardBoardDraft() { guard editable else { return }; finishBoardDraft() }
    private func stashAsset() { if let key = assetDraftKey { assetDrafts[key] = assetDraft } }
    private func finishAssetDraft() { if let key = assetDraftKey { assetDrafts.removeValue(forKey: key) }; assetDraftKey = nil; assetDraft = .init(); editingID = nil }
    private func finishBoardDraft() { if let key = boardDraftKey { boardDrafts.removeValue(forKey: key) }; boardDraftKey = nil; boardDraft = .init(name: "", assetIds: []); editingBoardID = nil }
    func load(_ ctx: SATImagineContext, force: Bool = false) async {
        guard ctx.current, !busy, !loaded || force else { return }
        busy = true; error = nil; defer { busy = false }
        if ctx.scope.preview {
            if !loaded {
                assets = [.init(id: "demo-cast", name: "Studio founder", handle: "founder", kind: "cast", stillIds: ["demo-still"], urls: [SATImagineMediaPath.path(id: "demo-still")], createdAt: "")]
                looks = [.init(id: "film-still", label: "Film still", hint: "Fine grain and cinematic color", prompt: "35mm film still, fine grain, cinematic color")]
                cameras = [.init(id: "static", label: "Static", hint: "Locked camera", nativeAvailable: true, requiresNativeMotion: false), .init(id: "custom", label: "Custom", hint: "Describe a movement", nativeAvailable: true, requiresNativeMotion: false)]
                loaded = true
            }; return
        }
        guard let api = ctx.api else { error = "Workspace not connected."; return }
        do {
            async let a = SATWorkflowAccessRead.result(operation: { try await api.imagineAssets() }, onDenied: { ctx.report(APIError.http(status: 403, message: "Access denied", code: nil)) })
            async let l = SATWorkflowAccessRead.result(operation: { try await api.imagineLooks() }, onDenied: { ctx.report(APIError.http(status: 403, message: "Access denied", code: nil)) })
            let (assetResult, lookResult) = await (a, l)
            let rows = try assetResult.get(); let catalog = try lookResult.get(); try ctx.check()
            assets = rows; looks = catalog.looks; cameras = catalog.cameras; boards = catalog.moodboards; loaded = true
            if let pending {
                if confirmed(pending) {
                    self.pending = nil; error = nil
                    switch pending {
                    case .asset: finishAssetDraft()
                    case .board: finishBoardDraft()
                    default: break
                    }
                }
                else { error = "The previous change is still unconfirmed. Check status before saving again." }
            }
        } catch { ctx.report(error); self.error = UserFacingError.message(for: error) }
    }
    func confirmed(_ pending: Pending) -> Bool {
        switch pending {
        case .asset(let body, let id, let before): return assets.contains { (id != nil ? $0.id == id : !before.contains($0.id)) && body.matches($0) }
        case .board(let body, let id, let before): return body.retrain != true && boards.contains { (id != nil ? $0.id == id : !before.contains($0.id)) && $0.name == body.name && $0.assetIds == body.assetIds }
        case .deleteAsset(let id): return !assets.contains { $0.id == id }
        case .deleteBoard(let id): return !boards.contains { $0.id == id }
        }
    }
    func saveAsset(_ ctx: SATImagineContext) async -> Bool {
        guard ctx.current, editable, assetDraft.valid else { return false }
        busy = true; error = nil; defer { busy = false }
        let body = assetDraft.normalized; let id = editingID
        if ctx.scope.preview {
            assets.removeAll { $0.id == id }; assets.insert(.init(id: id ?? UUID().uuidString, name: body.name, handle: body.handle.isEmpty ? "demo-asset" : body.handle, kind: body.kind, stillIds: body.stillIds, urls: body.stillIds.map { SATImagineMediaPath.path(id: $0) }, notes: body.notes, createdAt: ""), at: 0)
            finishAssetDraft(); return true
        }
        guard let api = ctx.api else { return false }
        do {
            try ctx.check(); pending = .asset(body, id, Set(assets.map(\.id)))
            let saved = try await api.saveImagineAsset(body, id: id)
            assets.removeAll { $0.id == saved.id }; assets.insert(saved, at: 0); pending = nil; finishAssetDraft(); return ctx.current
        } catch { failed(error, ctx: ctx); return false }
    }
    func saveBoard(_ ctx: SATImagineContext) async -> Bool {
        var body = boardDraft; body.name = SATImagineText.name(body.name); let id = editingBoardID
        let minimum = id == nil || body.retrain == true ? 20 : 0
        guard ctx.current, editable, (1...48).contains(body.name.utf16.count), (minimum...80).contains(body.assetIds.count), Set(body.assetIds).count == body.assetIds.count else { return false }
        busy = true; error = nil; defer { busy = false }
        if ctx.scope.preview { boards.insert(.init(id: id ?? UUID().uuidString, name: body.name, lookId: "film-still", assetIds: body.assetIds, urls: [], createdAt: ""), at: 0); finishBoardDraft(); return true }
        guard let api = ctx.api else { return false }
        do {
            try ctx.check(); pending = .board(body, id, Set(boards.map(\.id)))
            let saved = try await api.saveImagineBoard(body, id: id)
            boards.removeAll { $0.id == saved.id }; boards.insert(saved, at: 0); pending = nil; finishBoardDraft(); loaded = false; return ctx.current
        } catch { failed(error, ctx: ctx); return false }
    }
    func delete(_ id: String, board: Bool, ctx: SATImagineContext) async {
        guard ctx.current, editable else { return }
        busy = true; error = nil; defer { busy = false }
        if ctx.scope.preview { if board { boards.removeAll { $0.id == id } } else { assets.removeAll { $0.id == id } }; return }
        guard let api = ctx.api else { return }
        do {
            try ctx.check(); pending = board ? .deleteBoard(id) : .deleteAsset(id)
            if board { try await api.deleteImagineBoard(id); boards.removeAll { $0.id == id } }
            else { try await api.deleteImagineAsset(id); assets.removeAll { $0.id == id } }
            pending = nil
        } catch { failed(error, ctx: ctx) }
    }
    private func failed(_ failure: Error, ctx: SATImagineContext) {
        if !SATImagineWriteOutcome.uncertain(failure) { pending = nil }
        ctx.report(failure); error = pending == nil ? UserFacingError.message(for: failure) : "Change unconfirmed. Your draft is kept. Check status before trying again."
    }
}
