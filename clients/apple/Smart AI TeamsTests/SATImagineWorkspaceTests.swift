import XCTest
@testable import Smart_AI_Teams

@MainActor final class SATImagineWorkspaceTests: XCTestCase {
    override func tearDown() { ImagineWorkspaceURLProtocol.handler = nil; ImagineWorkspaceURLProtocol.responseDelay = nil; ImagineWorkspaceURLProtocol.requests = []; super.tearDown() }
    func testGraphRoundTripPreservesUnknownWebNodeFields() throws {
        let json = #"{"nodes":[{"id":"p","type":"prompt","position":{"x":-3,"y":55},"data":{"prompt":"hello","futureField":true,"seed":32}}],"edges":[]}"#
        let graph = try JSONDecoder.api.decode(SATImagineGraph.self, from: Data(json.utf8))
        var changed = graph; changed.nodes[0].data["prompt"] = .string("Updated")
        let copy = try JSONDecoder.api.decode(SATImagineGraph.self, from: JSONEncoder.camelCase.encode(changed))
        XCTAssertEqual(copy.nodes[0].data["futureField"], .bool(true)); XCTAssertEqual(copy.nodes[0].position.x, -3); XCTAssertEqual(copy.nodes[0].number("seed"), 32)
    }
    func testTypedConnectionsRejectWrongKindsUnsupportedFramesAndCycles() {
        let model = SATStudioPreview.models[0]
        var graph = SATImagineGraph.starter(model: model.id)
        let shot = graph.nodes[2], prompt = graph.nodes[1], engine = graph.nodes[0]
        XCTAssertTrue(graph.accepts(source: prompt, output: "prompt", target: shot, input: "prompt", models: [model]))
        XCTAssertFalse(graph.accepts(source: engine, output: "model", target: shot, input: "reference", models: [model]))
        XCTAssertFalse(graph.accepts(source: shot, output: "image", target: shot, input: "reference", models: [model]))
        let cast = SATImagineGraph.Node(id: "cast", type: "cast", position: .init(x: 0, y: 0), data: [:]); graph.nodes.append(cast)
        XCTAssertFalse(graph.accepts(source: cast, output: "image", target: shot, input: "start", models: [model]))
        let a = SATImagineGraph.Node(id: "a", type: "mix", position: .init(x: 0, y: 0), data: ["mixKind": .string("prompt")])
        let b = SATImagineGraph.Node(id: "b", type: "mix", position: .init(x: 0, y: 0), data: ["mixKind": .string("prompt")])
        graph.nodes += [a,b]; graph.edges.append(.init(id: "ab", source: "a", target: "b", sourceHandle: "prompt", targetHandle: "a"))
        XCTAssertFalse(graph.accepts(source: b, output: "prompt", target: a, input: "a", models: [model]))
    }
    func testWiringResolvesMixedPromptsAndReferenceAndIgnoresFallbackModel() throws {
        var graph = SATImagineGraph.starter(model: "demo-image")
        graph.nodes[1].data["prompt"] = .string("Portrait of the founder")
        graph.nodes[2].data["modelId"] = .string("wrong-model")
        let extra = SATImagineGraph.Node(id: "p2", type: "prompt", position: .init(x: 0, y: 0), data: ["prompt": .string("Warm light")])
        let mix = SATImagineGraph.Node(id: "mix", type: "mix", position: .init(x: 0, y: 0), data: ["mixKind": .string("prompt")])
        let cast = SATImagineGraph.Node(id: "cast", type: "cast", position: .init(x: 0, y: 0), data: ["assetId": .string("upl_ref")])
        graph.nodes += [extra,mix,cast]; graph.edges.removeAll { $0.targetHandle == "prompt" }
        graph.edges += [.init(id: "p1mix", source: "prompt_main", target: "mix", sourceHandle: "prompt", targetHandle: "a"), .init(id: "p2mix", source: "p2", target: "mix", sourceHandle: "prompt", targetHandle: "b"), .init(id: "mixshot", source: "mix", target: "shot_main", sourceHandle: "prompt", targetHandle: "prompt"), .init(id: "ref", source: "cast", target: "shot_main", sourceHandle: "image", targetHandle: "reference")]
        let plan = try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: [])
        XCTAssertEqual(plan.request.prompt, "Portrait of the founder. Warm light"); XCTAssertEqual(plan.request.modelId, "demo-image"); XCTAssertEqual(plan.request.referenceAssetId, "upl_ref"); XCTAssertNil(plan.frames[0].captureEnd)
    }
    func testVideoDependencyCapturesLastFrameAndRequiresCompletedInput() throws {
        var graph = SATImagineGraph.starter(model: "demo-video"); graph.nodes[1].data["prompt"] = .string("Continue the shot")
        var video = SATImagineGraph.Node(id: "prior", type: "shot", position: .init(x: 0, y: 0), data: ["jobId": .string("video_job"), "status": .string("running"), "mimeType": .string("video/mp4")]); graph.nodes.append(video)
        graph.edges.append(.init(id: "frame", source: video.id, target: "shot_main", sourceHandle: "lastFrame", targetHandle: "start"))
        XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: []))
        video.data["status"] = .string("completed"); graph.nodes[3] = video
        let plan = try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: [])
        XCTAssertEqual(plan.frames.first?.captureEnd, true); XCTAssertEqual(plan.request.startAssetId, "video_job")
    }
    func testMissingStartAndUnsupportedOldFrameWireBlockGeneration() throws {
        var graph = SATImagineGraph.starter(model: "demo-video"); graph.nodes[1].data["prompt"] = .string("A test scene")
        XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: []))
        graph.nodes[0].data["modelId"] = .string("demo-image")
        graph.nodes.append(.init(id: "c", type: "cast", position: .init(x: 0, y: 0), data: ["assetId": .string("still")]))
        graph.edges.append(.init(id: "start", source: "c", target: "shot_main", sourceHandle: "image", targetHandle: "start"))
        XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: []))
    }
    func testOversizedNumericNodeFieldsFailWithoutIntegerOverflow() {
        var graph = SATImagineGraph.starter(model: "demo-image"); graph.nodes[1].data["prompt"] = .string("A test scene"); graph.nodes[2].data["seed"] = .number(1e100)
        XCTAssertNil(graph.nodes[2].integer("seed")); XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: []))
    }
    func testMediaPathsNeverForwardBearerToArbitraryOrEncodedURLs() {
        for value in ["https://evil.test/api/imagine/assets/a", "//evil.test/api/imagine/assets/a", "/api/imagine/assets/a?x=1", "/api/imagine/assets/%2e%2e", "/api/imagine/assets/../secret", "/api/imagine/assets/a#fragment", "/api/imagine/jobs/a", "/api/imagine/assets/a/b", "/api/imagine/uploads/a\\b"] { XCTAssertFalse(SATImagineMediaPath.valid(value), value) }
        XCTAssertTrue(SATImagineMediaPath.valid("/api/imagine/assets/img_a-1")); XCTAssertTrue(SATImagineMediaPath.valid("/api/imagine/uploads/upl_a"))
    }
    func testDraftsAndUnknownBarriersArePartitionedByWorkspaceHostAndAccount() {
        let a = SATWorkspaceScope(workspaceID: "a", baseURL: URL(string: "https://a.test"), account: "ONE")
        let b = SATWorkspaceScope(workspaceID: "a", baseURL: URL(string: "https://b.test"), account: "ONE")
        let c = SATWorkspaceScope(workspaceID: "a", baseURL: URL(string: "https://a.test"), account: "two")
        let saved = SATImagineWorkspaceMemory.graph(a); saved.uncertainShots.insert("shot")
        XCTAssertTrue(SATImagineWorkspaceMemory.graph(a) === saved); XCTAssertFalse(SATImagineWorkspaceMemory.graph(b) === saved); XCTAssertFalse(SATImagineWorkspaceMemory.graph(c) === saved)
        XCTAssertTrue(SATImagineWorkspaceMemory.graph(a).uncertainShots.contains("shot")); XCTAssertTrue(SATImagineWorkspaceMemory.graph(b).uncertainShots.isEmpty)
    }
    func testEmptyWorkingGraphLoadsWithoutWritingOrHidingEditor() async throws {
        let api = makeAPI()
        ImagineWorkspaceURLProtocol.handler = { request in
            switch request.url!.path {
            case "/api/imagine/graph": return Self.response(request, body: #"{"ok":true,"graph":null}"#)
            case "/api/imagine/graphs": return Self.response(request, body: #"{"ok":true,"activeId":null,"graphs":[]}"#)
            default: return Self.response(request, body: #"{"ok":true,"nodes":[]}"#)
            }
        }
        let state = SATImagineGraphState(); await state.load(ctx(api), model: "demo-image")
        XCTAssertTrue(state.ready); XCTAssertTrue(state.dirty); XCTAssertEqual(state.graph.nodes.count, 3); XCTAssertTrue(ImagineWorkspaceURLProtocol.requests.allSatisfy { $0.httpMethod == "GET" })
    }
    func testSaveDetachesUnnamedGraphWithExplicitNullSessionAndNeverRetries401() async throws {
        var refreshes = 0; let api = makeAPI(refresh: { refreshes += 1; return "new" })
        ImagineWorkspaceURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "PUT"); XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            let body = try JSONSerialization.jsonObject(with: ImagineWorkspaceURLProtocol.body(request)) as! [String: Any]
            XCTAssertTrue(body["sessionId"] is NSNull); XCTAssertNil(body["session_id"])
            return Self.response(request, status: 401, body: #"{"ok":false,"error":"Expired"}"#)
        }
        do { _ = try await api.saveImagineGraph(.starter(model: "demo-image"), sessionID: nil); XCTFail() } catch { XCTAssertEqual((error as? APIError)?.statusCode, 401) }
        XCTAssertEqual(refreshes, 0); XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.count, 1)
    }
    func testUnconfirmedAssetCreationSurvivesFailedReadAndDoesNotReplayPOST() async throws {
        let api = makeAPI(); let state = SATImagineLibraryState(); state.assetDraft = .init(name: "Founder", kind: "cast", stillIds: ["upl_a"], notes: "Consistent wardrobe")
        ImagineWorkspaceURLProtocol.handler = { Self.response($0, status: 500, body: #"{"ok":false,"error":"Unconfirmed"}"#) }
        let saved = await state.saveAsset(ctx(api)); XCTAssertFalse(saved); XCTAssertNotNil(state.pending)
        ImagineWorkspaceURLProtocol.handler = { Self.response($0, status: 401, body: #"{"ok":false,"error":"Expired"}"#) }
        await state.load(ctx(api), force: true); XCTAssertNotNil(state.pending); XCTAssertEqual(state.assetDraft.name, "Founder")
        let retried = await state.saveAsset(ctx(api)); XCTAssertFalse(retried); XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.filter { $0.httpMethod == "POST" }.count, 1)
    }
    func testReadbackConfirmsAssetWriteAndClearsCompletedDraft() async throws {
        let api = makeAPI(); let state = SATImagineLibraryState(); let body = SATImagineAssetBody(name: "Founder", kind: "cast", stillIds: ["upl_a"], notes: "")
        state.assetDraft = body; state.pending = .asset(body, nil, [])
        ImagineWorkspaceURLProtocol.handler = { request in
            if request.url!.path == "/api/imagine/assets" { return Self.response(request, body: #"{"ok":true,"assets":[{"id":"a","name":"Founder","handle":"founder","kind":"cast","stillIds":["upl_a"],"urls":[],"createdAt":""}]}"#) }
            return Self.response(request, body: #"{"ok":true,"looks":[],"cameras":[],"moodboards":[]}"#)
        }
        await state.load(ctx(api), force: true); XCTAssertNil(state.pending); XCTAssertTrue(state.assetDraft.name.isEmpty); XCTAssertEqual(state.assets.count, 1)
    }
    func testUnconfirmedShotCannotBeResubmittedAnd403RevokesAccess() async throws {
        let api = makeAPI(); let state = SATImagineGraphState(); state.graph = .starter(model: "demo-image"); state.graph.nodes[1].data["prompt"] = .string("A test scene"); state.ready = true
        ImagineWorkspaceURLProtocol.handler = { Self.response($0, status: 500, body: #"{"ok":false,"error":"Unknown"}"#) }
        await state.run("shot_main", models: SATStudioPreview.models, looks: [], ctx: ctx(api), onJob: { _ in XCTFail() })
        XCTAssertTrue(state.uncertainShots.contains("shot_main")); await state.run("shot_main", models: SATStudioPreview.models, looks: [], ctx: ctx(api), onJob: { _ in XCTFail() }); XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.count, 1)
        var denied = 0; let second = SATImagineGraphState(); ImagineWorkspaceURLProtocol.handler = { Self.response($0, status: 403, body: #"{"ok":false,"error":"Disabled"}"#) }
        await second.load(ctx(api, denied: { denied += 1 }), model: "demo-image"); XCTAssertGreaterThan(denied, 0); XCTAssertFalse(second.ready)
    }
    func testAssetBoundsAndNoNetworkWhenAccessIsUnknown() async {
        let api = makeAPI(); let state = SATImagineLibraryState(); state.assetDraft = .init(name: "Founder", kind: "cast", stillIds: ["a","a"])
        XCTAssertFalse(state.assetDraft.valid); state.assetDraft.stillIds = ["a"]; XCTAssertTrue(state.assetDraft.valid)
        let scope = SATWorkspaceScope(workspaceID: "a", baseURL: URL(string: "https://tenant.test"), account: "one")
        let saved = await state.saveAsset(.init(scope: scope, api: api, allowed: { false }, denied: {})); XCTAssertFalse(saved); XCTAssertTrue(ImagineWorkspaceURLProtocol.requests.isEmpty)
    }
    func testNewGraphDetachesAnIdenticalSavedGraphAndRemainsSaveable() {
        let state = SATImagineGraphState(); state.ready = true; state.graph = .starter(model: "demo-image"); state.baseline = state.graph; state.activeID = "saved"; state.baselineActiveID = "saved"
        XCTAssertFalse(state.dirty); state.newGraph(model: "demo-image"); XCTAssertTrue(state.dirty); XCTAssertNil(state.activeID); XCTAssertEqual(state.baselineActiveID, "saved")
    }
    func testUnconfirmedRetrainingCannotBeConfirmedByUnchangedMetadata() {
        let state = SATImagineLibraryState(); let ids = (0..<20).map { "still_\($0)" }; let body = SATImagineBoardBody(name: "Film look", assetIds: ids, retrain: true)
        state.boards = [.init(id: "board", name: "Film look", lookId: "look", assetIds: ids, urls: [], createdAt: "")]
        XCTAssertFalse(state.confirmed(.board(body, "board", ["board"])))
    }
    func testVideoModelExposesLastFrameBeforeFirstGeneration() {
        let graph = SATImagineGraph.starter(model: "demo-video")
        XCTAssertEqual(graph.outputs(graph.nodes[2], models: SATStudioPreview.models), ["image", "lastFrame"])
    }
    func testDiscardNewGraphRestoresNamedIdentityAndAllowsOpeningAnother() {
        let state = SATImagineGraphState(); state.ready = true; state.graph = .starter(model: "demo-image"); state.baseline = state.graph; state.activeID = "saved"; state.baselineActiveID = "saved"
        state.newGraph(model: "demo-image"); XCTAssertTrue(state.dirty); state.discard()
        XCTAssertEqual(state.activeID, "saved"); XCTAssertFalse(state.dirty); XCTAssertTrue(state.editable)
    }
    func testAssetAndMoodboardDraftsSurviveReopeningAndSwitchingItems() {
        let state = SATImagineLibraryState()
        let first = SATImagineAsset(id: "first", name: "First", handle: "first", kind: "cast", stillIds: ["a"], urls: [], createdAt: "")
        let second = SATImagineAsset(id: "second", name: "Second", handle: "second", kind: "prop", stillIds: ["b"], urls: [], createdAt: "")
        state.begin(first); state.assetDraft.notes = "Unsaved first notes"; state.begin(second); state.assetDraft.name = "Second draft"; state.begin(first)
        XCTAssertEqual(state.assetDraft.notes, "Unsaved first notes"); state.begin(second); XCTAssertEqual(state.assetDraft.name, "Second draft")
        state.beginFromJob(SATStudioPreview.jobs[0]); state.assetDraft.name = "Generated draft"; state.begin(first); state.beginFromJob(SATStudioPreview.jobs[0]); XCTAssertEqual(state.assetDraft.name, "Generated draft")
        let board = SATImagineMoodboard(id: "board", name: "Film", lookId: "look", assetIds: [], urls: [], createdAt: "")
        state.beginBoard(board); state.boardDraft.name = "Unsaved film"; state.beginBoard(nil); state.boardDraft.name = "New board"; state.beginBoard(board)
        XCTAssertEqual(state.boardDraft.name, "Unsaved film"); state.beginBoard(nil); XCTAssertEqual(state.boardDraft.name, "New board")
    }
    func testCanonicalAssetHandlesMatchServerSlugAndCollisionSuffix() {
        let body = SATImagineAssetBody(name: "Founder", kind: "cast", stillIds: ["a"], notes: "", handle: "ÉA founder!").normalized
        XCTAssertEqual(body.handle, "ea-founder")
        let saved = SATImagineAsset(id: "a", name: "Founder", handle: "ea-founder-2", kind: "cast", stillIds: ["a"], urls: [], createdAt: "")
        XCTAssertTrue(body.matches(saved)); XCTAssertFalse(SATImagineText.matchesUniqueHandle("different", desired: body.handle))
    }
    func testGraphNameCanonicalizedBeforeLostCreateReplyAndReadback() async throws {
        let api = makeAPI(); let state = SATImagineGraphState(); state.ready = true
        let doc = SATImagineGraph.starter(model: "demo-image"); state.graph = doc; state.baseline = doc
        let raw = String(data: try JSONEncoder.camelCase.encode(doc), encoding: .utf8)!
        ImagineWorkspaceURLProtocol.handler = { request in
            if request.httpMethod == "POST" {
                let sent = try JSONSerialization.jsonObject(with: ImagineWorkspaceURLProtocol.body(request)) as! [String: Any]; XCTAssertEqual(sent["name"] as? String, "Founder graph")
                return Self.response(request, status: 500, body: #"{"ok":false}"#)
            }
            if request.url!.path == "/api/imagine/graph" { return Self.response(request, body: "{\"ok\":true,\"graph\":\(raw)}") }
            return Self.response(request, body: #"{"ok":true,"activeId":null,"graphs":[]}"#)
        }
        await state.save(ctx(api), models: SATStudioPreview.models, name: " Founder   graph "); XCTAssertNotNil(state.pending)
        ImagineWorkspaceURLProtocol.handler = { request in
            if request.url!.path == "/api/imagine/graph" { return Self.response(request, body: "{\"ok\":true,\"graph\":\(raw)}") }
            if request.url!.path == "/api/imagine/nodes" { return Self.response(request, body: #"{"ok":true,"nodes":[]}"#) }
            return Self.response(request, body: #"{"ok":true,"activeId":"new","graphs":[{"id":"new","name":"Founder graph","createdAt":"","updatedAt":"","nodeCount":3}]}"#)
        }
        await state.load(ctx(api), model: "demo-image", force: true); XCTAssertNil(state.pending); XCTAssertEqual(state.activeID, "new"); XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.filter { $0.httpMethod == "POST" }.count, 1)
    }
    func testGeneric400AfterTrainingKeepsBarrierAcrossFailedReadbackAndCannotReplay() async {
        for existing in [false, true] {
            ImagineWorkspaceURLProtocol.requests = []
            let api = makeAPI(); let state = SATImagineLibraryState(); state.boardDraft = .init(name: "Film", assetIds: (0..<20).map { "still_\($0)" }, retrain: existing ? true : nil); state.editingBoardID = existing ? "existing" : nil
            ImagineWorkspaceURLProtocol.handler = { Self.response($0, status: 400, body: #"{"ok":false,"error":"Snapshot write failed"}"#) }
            let saved = await state.saveBoard(ctx(api)); XCTAssertFalse(saved); XCTAssertNotNil(state.pending)
            ImagineWorkspaceURLProtocol.handler = { Self.response($0, status: 500, body: #"{"ok":false}"#) }
            await state.load(ctx(api), force: true); XCTAssertNotNil(state.pending)
            let second = await state.saveBoard(ctx(api)); XCTAssertFalse(second)
            XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.filter { ["POST", "PATCH"].contains($0.httpMethod ?? "") }.count, 1)
        }
    }
    func testNormalRunningShotResponseBlocksAnotherGenerationUntilItFinishes() async throws {
        let api = makeAPI(); let state = SATImagineGraphState(); state.graph = .starter(model: "demo-image"); state.graph.nodes[1].data["prompt"] = .string("A still"); state.ready = true
        ImagineWorkspaceURLProtocol.handler = { Self.response($0, body: #"{"ok":true,"job":{"id":"job","status":"running","modelId":"demo-image","prompt":"A still","aspectRatio":"1:1","createdAt":""}}"#) }
        await state.run("shot_main", models: SATStudioPreview.models, looks: [], ctx: ctx(api), onJob: { _ in })
        XCTAssertEqual(state.graph.nodes[2].text("status"), "running")
        await state.run("shot_main", models: SATStudioPreview.models, looks: [], ctx: ctx(api), onJob: { _ in XCTFail() })
        XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.count, 1)
    }
    func testLatestCompletionMergesAfterLoadAndDelayedSaveWithoutMakingReceiptOnlyEditsDirty() async throws {
        let api = makeAPI(); let state = SATImagineGraphState(); state.ready = true
        var stored = SATImagineGraph.starter(model: "demo-image"); stored.nodes[1].data["prompt"] = .string("A still"); stored.nodes[2].data["jobId"] = .string("job"); stored.nodes[2].data["status"] = .string("running")
        state.graph = stored; state.baseline = stored; state.graph.nodes[1].data["prompt"] = .string("Edited still")
        let completed = SATImagineJob(id: "job", status: "completed", modelId: "demo-image", prompt: "A still", aspectRatio: "1:1", durationSec: nil, resolution: nil, createdAt: "", mimeType: "image/jpeg", error: nil)
        let dispatched = expectation(description: "Save dispatched")
        ImagineWorkspaceURLProtocol.responseDelay = { $0.httpMethod == "PUT" ? 0.3 : 0 }
        ImagineWorkspaceURLProtocol.handler = { request in
            if request.httpMethod == "PUT" {
                stored = try JSONDecoder.api.decode(SATImagineGraph.self, from: ImagineWorkspaceURLProtocol.body(request)); dispatched.fulfill()
                let raw = String(data: try JSONEncoder.camelCase.encode(stored), encoding: .utf8)!
                return Self.response(request, body: "{\"ok\":true,\"graph\":\(raw),\"activeId\":null,\"graphs\":[]}")
            }
            if request.url!.path == "/api/imagine/graph" {
                let raw = String(data: try JSONEncoder.camelCase.encode(stored), encoding: .utf8)!
                return Self.response(request, body: "{\"ok\":true,\"graph\":\(raw)}")
            }
            if request.url!.path == "/api/imagine/nodes" { return Self.response(request, body: #"{"ok":true,"nodes":[]}"#) }
            return Self.response(request, body: #"{"ok":true,"activeId":null,"graphs":[]}"#)
        }
        let task = Task { await state.save(ctx(api), models: SATStudioPreview.models) }
        await fulfillment(of: [dispatched], timeout: 2)
        state.applyJobs([completed]); await task.value
        XCTAssertNil(state.pending); XCTAssertEqual(state.graph.nodes[2].text("status"), "completed"); XCTAssertEqual(state.graph.nodes[1].text("prompt"), "Edited still"); XCTAssertFalse(state.dirty)
        // Parent-owned receipts also merge when the graph is first mounted after completion elsewhere.
        await state.load(ctx(api), model: "demo-image", force: true)
        XCTAssertEqual(state.graph.nodes[2].text("status"), "completed"); XCTAssertFalse(state.dirty)
    }
    func testConcurrentGraphAndLibraryDenialsAreObservedBeforeDelayedSiblingError() async {
        for libraryRead in [false, true] {
            let api = makeAPI(); var allowed = true; let denied = expectation(description: "Immediate denial")
            let context = SATImagineContext(scope: .init(workspaceID: "a", baseURL: URL(string: "https://tenant.test"), account: "one"), api: api, allowed: { allowed }, denied: { if allowed { allowed = false; denied.fulfill() } })
            ImagineWorkspaceURLProtocol.responseDelay = { request in ["/api/imagine/graph", "/api/imagine/assets"].contains(request.url!.path) ? 0.5 : 0 }
            ImagineWorkspaceURLProtocol.handler = { request in Self.response(request, status: ["/api/imagine/graph", "/api/imagine/assets"].contains(request.url!.path) ? 500 : 403, body: #"{"ok":false}"#) }
            let task = Task { if libraryRead { await SATImagineLibraryState().load(context) } else { await SATImagineGraphState().load(context, model: "demo-image") } }
            await fulfillment(of: [denied], timeout: 0.3); XCTAssertFalse(allowed); await task.value
        }
    }
    func testGraphRejectsUnsupportedDurationAndUnavailableNativeCameraBeforeDispatch() throws {
        var video = SATStudioPreview.models[1]; video = SATImagineModel(id: video.id, label: video.label, kind: video.kind, description: video.description, available: true, unavailableReason: nil, byok: false, requestUnits: 1, defaultAspect: video.defaultAspect, aspects: video.aspects, defaultDurationSec: 5, durationSecOptions: [5,10,15], capabilities: video.capabilities)
        var graph = SATImagineGraph.starter(model: video.id); graph.nodes[1].data["prompt"] = .string("A video"); graph.nodes[2].data["durationSec"] = .number(15)
        XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: [video], looks: []))
        graph = .starter(model: "demo-image"); graph.nodes[1].data["prompt"] = .string("A still"); graph.nodes[2].data["cameraId"] = .string("whip-pan")
        let unavailable = SATImagineCamera(id: "whip-pan", label: "Whip Pan", hint: "Native", nativeAvailable: false, requiresNativeMotion: true)
        XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: [], cameras: [unavailable]))
        let available = SATImagineCamera(id: "whip-pan", label: "Whip Pan", hint: "Native", nativeAvailable: true, requiresNativeMotion: true)
        XCTAssertThrowsError(try SATImagineGraphWiring.plan(graph: graph, shotID: "shot_main", models: SATStudioPreview.models, looks: [], cameras: [available]))
    }
    func testUndoRedoPreservesCompletionAndDependentFramesAcrossTwoEdits() throws {
        let state = SATImagineGraphState(); state.ready = true; state.graph = .starter(model: "demo-image")
        state.graph.nodes[1].data["prompt"] = .string("Original prompt")
        state.graph.nodes[2].data["jobId"] = .string("job"); state.graph.nodes[2].data["status"] = .string("running")
        let target = SATImagineGraph.Node(id: "next", type: "shot", position: .init(x: 600, y: 0), data: ["modelId": .string("demo-image"), "prompt": .string("Continue the scene")]); state.graph.nodes.append(target)
        state.graph.edges.append(.init(id: "dependency", source: "shot_main", target: "next", sourceHandle: "image", targetHandle: "reference"))
        state.baseline = state.graph
        state.edit { $0.nodes[1].data["prompt"] = .string("First edit") }; state.edit { $0.nodes[1].data["prompt"] = .string("Second edit") }
        state.applyJobs([SATImagineJob(id: "job", status: "completed", modelId: "demo-image", prompt: "Original prompt", aspectRatio: "1:1", durationSec: nil, resolution: nil, createdAt: "", mimeType: "image/jpeg", error: nil)])
        state.undo(); XCTAssertEqual(state.graph.nodes[1].text("prompt"), "First edit"); XCTAssertEqual(state.graph.nodes[2].text("status"), "completed"); XCTAssertTrue(state.dirty)
        let plan = try SATImagineGraphWiring.plan(graph: state.graph, shotID: "next", models: SATStudioPreview.models, looks: [])
        XCTAssertEqual(plan.request.referenceAssetId, "job")
        state.redo(); XCTAssertEqual(state.graph.nodes[1].text("prompt"), "Second edit"); XCTAssertEqual(state.graph.nodes[2].text("status"), "completed")
        XCTAssertNoThrow(try SATImagineGraphWiring.plan(graph: state.graph, shotID: "next", models: SATStudioPreview.models, looks: []))
    }
    func testUndoOfPreGenerationEditCannotEraseRunningReceiptAndUnlockAnotherPOST() async {
        let api = makeAPI(); let state = SATImagineGraphState(); state.ready = true; state.graph = .starter(model: "demo-image"); state.graph.nodes[1].data["prompt"] = .string("Original prompt"); state.baseline = state.graph
        state.edit { $0.nodes[1].data["prompt"] = .string("Updated prompt") }
        ImagineWorkspaceURLProtocol.handler = { Self.response($0, body: #"{"ok":true,"job":{"id":"job","status":"running","modelId":"demo-image","prompt":"Updated prompt","aspectRatio":"1:1","createdAt":""}}"#) }
        await state.run("shot_main", models: SATStudioPreview.models, looks: [], ctx: ctx(api), onJob: { _ in })
        state.undo(); XCTAssertEqual(state.graph.nodes[1].text("prompt"), "Original prompt"); XCTAssertEqual(state.graph.nodes[2].text("jobId"), "job"); XCTAssertEqual(state.graph.nodes[2].text("status"), "running")
        await state.run("shot_main", models: SATStudioPreview.models, looks: [], ctx: ctx(api), onJob: { _ in XCTFail() })
        XCTAssertEqual(ImagineWorkspaceURLProtocol.requests.filter { $0.httpMethod == "POST" }.count, 1)
    }
    private func makeAPI(refresh: (@MainActor @Sendable () async throws -> String?)? = nil) -> SATStudioAPI {
        SATStudioAPI(client: APIClient(baseURL: URL(string: "https://tenant.test")!, bearerToken: "fixture", refreshBearer: refresh, urlSession: SATURLSession.makeTesting(protocolClasses: [ImagineWorkspaceURLProtocol.self])))
    }
    private func ctx(_ api: SATStudioAPI, denied: @escaping () -> Void = {}) -> SATImagineContext { .init(scope: .init(workspaceID: "a", baseURL: URL(string: "https://tenant.test"), account: "one"), api: api, allowed: { true }, denied: denied) }
    private static func response(_ request: URLRequest, status: Int = 200, body: String) -> (HTTPURLResponse, Data) { (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data(body.utf8)) }
}

private final class ImagineWorkspaceURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var requests: [URLRequest] = []
    static var responseDelay: ((URLRequest) -> Double)?
    private var stopped = false
    private let lock = NSLock()
    static func body(_ r: URLRequest) throws -> Data {
        if let data = r.httpBody { return data }; guard let stream = r.httpBodyStream else { return Data() }; stream.open(); defer { stream.close() }; var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while true { let count = stream.read(&buffer, maxLength: buffer.count); if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }; if count == 0 { return data }; data.append(contentsOf: buffer.prefix(count)) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        do {
            let (response, data) = try Self.handler!(request)
            let delay = Self.responseDelay?(request) ?? 0
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
                lock.lock(); let cancelled = stopped; lock.unlock(); guard !cancelled else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed); client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
            }
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}
