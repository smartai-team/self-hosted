import XCTest
import WebKit
@testable import Smart_AI_Teams

@MainActor
final class SATChatStudioTests: XCTestCase {
    override func tearDown() {
        StudioURLProtocol.handler = nil
        StudioURLProtocol.requests = []
        super.tearDown()
    }
    func testOnlyExplicitPerUserFlagsEnableStudios() throws {
        XCTAssertEqual(SATChatStudioSection.available(nil), [.chat])
        for (imagine, build, expected) in [(false, false, [SATChatStudioSection.chat]), (true, false, [.chat, .imagine]), (false, true, [.chat, .build]), (true, true, [.chat, .imagine, .build])] {
            let data = Data("{\"ok\":true,\"featureAccess\":{\"imagine\":\(imagine),\"build\":\(build)}}".utf8)
            let me = try JSONDecoder.api.decode(PlatformMeResponse.self, from: data)
            XCTAssertEqual(SATChatStudioSection.available(me.featureAccess), expected)
        }
        for raw in [#"{"ok":true}"#, #"{"ok":true,"featureAccess":{}}"#, #"{"ok":true,"featureAccess":{"imagine":null,"build":false}}"#] {
            let me = try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data(raw.utf8))
            XCTAssertEqual(SATChatStudioSection.available(me.featureAccess), [.chat])
            XCTAssertEqual(SATChatStudioSection.imagine.resolved(me.featureAccess), .chat)
        }
        XCTAssertThrowsError(try JSONDecoder.api.decode(PlatformMeResponse.self, from: Data(#"{"ok":true,"featureAccess":{"build":"true"}}"#.utf8)))
    }
    func testProjectPathsRejectTraversalAndQueryValuesCannotEscape() {
        for path in ["../private", "/etc", "x/../y", "x//y", "x/./y", "x\\y", "%2e%2e/x", "x%252fsecret", "x\0y"] {
            XCTAssertFalse(SATBuildPaths.validRelative(path), path)
        }
        XCTAssertTrue(SATBuildPaths.contains("build/site/assets/main.js", root: "build/site"))
        XCTAssertFalse(SATBuildPaths.contains("build/site-other/a", root: "build/site"))
        XCTAssertEqual(SATBuildPaths.query("a&op=write+#/?%"), "a%26op%3Dwrite%2B%23%2F%3F%25")
        XCTAssertNil(SATBuildPaths.root("../other"))
    }
    func testImagineEditUsesOnlySelectedFrameRoleWithCamelCaseKeys() throws {
        var request = SATImagineRequest(modelId: "image-model", prompt: "Update the lighting", aspectRatio: "1:1")
        request.setFrame(role: "reference", id: "still1")
        request.setFrame(role: "start", id: "still2")
        request.setFrame(role: "unknown", id: "ignored")
        request.setFrame(role: "start", id: nil)
        let data = try JSONEncoder.camelCase.encode(request)
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(j["referenceAssetId"] as? String, "still1")
        XCTAssertEqual(j["modelId"] as? String, "image-model")
        XCTAssertNil(j["startAssetId"]); XCTAssertNil(j["reference_asset_id"]); XCTAssertNil(j["unknown"])
    }
    func testGenerationIsOneAttemptEvenOn401AndPreservesAuth() async throws {
        var refreshes = 0
        let api = api(refresh: { refreshes += 1; return "new" })
        StudioURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/imagine/generate")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertEqual(request.timeoutInterval, 180)
            return Self.response(request, status: 401, body: #"{"ok":false,"error":"Expired"}"#)
        }
        do { _ = try await api.generate(SATImagineRequest(modelId: "image-model", prompt: "A test still", aspectRatio: "1:1")); XCTFail("Expected401") }
        catch { XCTAssertEqual((error as? APIError)?.statusCode, 401) }
        XCTAssertEqual(StudioURLProtocol.requests.count, 1); XCTAssertEqual(refreshes, 0)
    }
    func testPaidGeneration500DoesNotAutomaticallyReplay() async throws {
        let api = api()
        StudioURLProtocol.handler = { request in Self.response(request, status: 500, body: #"{"ok":false,"error":"Unknown outcome"}"#) }
        do { _ = try await api.generate(SATImagineRequest(modelId: "model", prompt: "A test", aspectRatio: "1:1")); XCTFail("Expected failure") } catch { }
        XCTAssertEqual(StudioURLProtocol.requests.count, 1)
    }
    func testOversizedUploadIsRejectedBeforeNetwork() async {
        let api = api()
        do { _ = try await api.uploadFrame(Data(repeating: 0, count: 8 * 1024 * 1024 + 1)); XCTFail("Expected size error") }
        catch { XCTAssertEqual((error as? APIError)?.statusCode, 413) }
        XCTAssertTrue(StudioURLProtocol.requests.isEmpty)
    }
    func testRawUploadIsAuthenticatedJpegAndNotRetried() async throws {
        let api = api()
        StudioURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertEqual(try StudioURLProtocol.body(request), Data([1,2,3]))
            return Self.response(request, body: #"{"ok":true,"upload":{"id":"up1"}}"#)
        }
        let id = try await api.uploadFrame(Data([1,2,3])); XCTAssertEqual(id, "up1")
    }
    func testFilesystemQueryValueCannotIntroduceAnotherOperation() async throws {
        let api = api()
        StudioURLProtocol.handler = { request in
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.filter { $0.name == "p" }.first?.value, "build/site/a&op=write.html")
            XCTAssertEqual(items?.filter { $0.name == "op" }.count, 1)
            return Self.response(request, body: #"{"ok":true,"entries":[]}"#)
        }
        _ = try await api.files(agent: "main", path: "build/site/a&op=write.html", root: "build/site")
    }
    func testFileBasedEditorReadRejectsOversizeBeforeBuffering() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 201000); try handle.close()
        XCTAssertThrowsError(try SATStudioFileContent.read(url)) { XCTAssertEqual(($0 as? APIError)?.statusCode, 413) }
        try Data("normal file\n".utf8).write(to: url)
        XCTAssertEqual(try SATStudioFileContent.read(url), "normal file\n")
    }
    func testFileCreationKeepsCreateSemanticsAndInvalidWritesNeverDispatch() async throws {
        let api = api()
        StudioURLProtocol.handler = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: StudioURLProtocol.body(request)) as? [String:Any])
            XCTAssertEqual(body["op"] as? String, "create")
            XCTAssertEqual(body["p"] as? String, "build/site/new.html")
            return Self.response(request, body: #"{"ok":true}"#)
        }
        try await api.mutate(agent: "main", op: "create", path: "build/site/new.html", root: "build/site", content: "new")
        do { try await api.mutate(agent: "main", op: "write", path: "build/site/../../secret", root: "build/site", content: "bad"); XCTFail("Expected reject") } catch { }
        XCTAssertEqual(StudioURLProtocol.requests.count, 1)
    }
    func testOnlyAnUnambiguousCompleteFileProposalCanBeApplied() {
        XCTAssertEqual(SATBuildPaths.proposal("Changed.\n```html\n<h1>New</h1>\n```"), "<h1>New</h1>")
        XCTAssertNil(SATBuildPaths.proposal("No code needed"))
        XCTAssertNil(SATBuildPaths.proposal("```html\na\n```\n```css\nb\n```"))
        XCTAssertFalse(SATBuildPaths.starter(title: "<script>bad</script>").contains("<script>bad</script>"))
    }
    func testDemoCreationAndSavePersistOnlyWithinPreviewScope() {
        let scope = SATWorkspaceScope(workspaceID: "fixture", baseURL: nil, account: "one", preview: true)
        let other = SATWorkspaceScope(workspaceID: "fixture", baseURL: nil, account: "two", preview: true)
        let project = SATBuildProject(id: UUID().uuidString, sitesPath: UUID().uuidString, title: "My project", agentIds: ["main"])
        SATStudioPreview.create(project, scope: scope)
        let path = project.root! + "/index.html"
        XCTAssertTrue(SATStudioPreview.read(path: path, root: project.root!, scope: scope).contains("My project"))
        SATStudioPreview.write(path: path, content: "Edited", scope: scope)
        XCTAssertEqual(SATStudioPreview.read(path: path, root: project.root!, scope: scope), "Edited")
        XCTAssertEqual(SATStudioPreview.read(path: path, root: project.root!, scope: other), "")
        XCTAssertTrue(SATStudioPreview.allProjects(scope: scope).contains(project))
        XCTAssertFalse(SATStudioPreview.allProjects(scope: other).contains(project))
    }
    func testCanonicalSavedTextSupportsTwoSavesWithoutFalseConflict() {
        let firstDraft = "<h1>First</h1>"
        let firstSaved = SATBuildPaths.canonicalSavedText(firstDraft)
        XCTAssertEqual(firstSaved, firstDraft + "\n")
        let secondDraft = firstSaved.replacingOccurrences(of: "First", with: "Second")
        let remote = SATBuildPaths.canonicalSavedText(firstDraft)
        XCTAssertEqual(remote, firstSaved, "A second Save must compare against canonical server text")
        XCTAssertEqual(SATBuildPaths.canonicalSavedText(secondDraft), secondDraft)
    }
    func testDraftMemorySurvivesUnknownAccessAndIsolatesAccounts() {
        let one = SATWorkspaceScope(workspaceID: "studio", baseURL: URL(string: "https://studio.example"), account: "one")
        let two = SATWorkspaceScope(workspaceID: "studio", baseURL: one.baseURL, account: "two")
        let file = SATBuildEditorDraft(content: "unsaved", baseline: "saved", instruction: "Change title", reply: "proposal", assistantUncertain: false)
        SATStudioDraftMemory.storeFile(file, key: "main:build/site/index.html", scope: one)
        XCTAssertFalse(SATChatStudioSection.build.enabled(by: nil))
        XCTAssertEqual(SATStudioDraftMemory.file("main:build/site/index.html", scope: one), file)
        XCTAssertNil(SATStudioDraftMemory.file("main:build/site/index.html", scope: two))
        let image = SATImagineDraft(prompt: "unsaved creative", modelID: "image", aspect: "1:1", duration: 5, resolution: "", frames: ["reference":"frame"], uncertain: true)
        SATStudioDraftMemory.storeImage(image, key: "new", scope: one)
        XCTAssertEqual(SATStudioDraftMemory.image("new", scope: one), image)
        XCTAssertNil(SATStudioDraftMemory.image("new", scope: two))
    }
    func testPhotoSourceLimitRejectsSparseOversizeFileBeforeDecode() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: 33 * 1024 * 1024); try file.close()
        XCTAssertThrowsError(try SATImaginePhotoFile.validateSource(url)) { XCTAssertEqual(($0 as NSError).code, 413) }
    }
    func testPreviewCspIsInsertedBeforeUserCodeAndRejectsUnreadableHtml() throws {
        let html = "<!doctype html><html><head><script>userCode()</script></head></html>"
        let secured = String(data: try SATBuildPreviewPolicy.html(Data(html.utf8)), encoding: .utf8)!
        XCTAssertTrue(secured.hasPrefix("<!doctype html>"))
        XCTAssertLessThan(secured.range(of: "Content-Security-Policy")!.lowerBound, secured.range(of: "userCode")!.lowerBound)
        XCTAssertTrue(secured.contains("object-src 'none'"))
        XCTAssertFalse(secured.contains("Authorization"))
        XCTAssertThrowsError(try SATBuildPreviewPolicy.html(Data([0xff, 0xfe, 0xff])))
    }
    func testEditSourceCarriesAcrossModelRolesAndCannotSilentlyBecomeTextOnly() {
        let switched = SATImagineInputPolicy.frames(["reference":"original"], roles: ["source"], editSource: "original")
        XCTAssertEqual(switched, ["source":"original"])
        XCTAssertTrue(SATImagineInputPolicy.validEdit(roles: ["source"], frames: switched, requiresStart: false))
        XCTAssertFalse(SATImagineInputPolicy.validEdit(roles: ["source"], frames: [:], requiresStart: false))
        XCTAssertFalse(SATImagineInputPolicy.validEdit(roles: ["start","end"], frames: ["end":"last"], requiresStart: true))
        XCTAssertFalse(SATImagineInputPolicy.acceptsUpload(modelID: "demo-image", currentModel: SATStudioPreview.models[1], role: "reference"))
        XCTAssertTrue(SATImagineInputPolicy.acceptsUpload(modelID: "demo-image", currentModel: SATStudioPreview.models[0], role: "reference"))
    }
    func testDurationChoicesStayWithinExistingGenerationEndpointRange() {
        // Seedance advertises 5,10,15, but generate currently accepts only2...12.
        XCTAssertEqual(SATImagineInputPolicy.durations([5,10,15]), [5,10])
        XCTAssertEqual(SATImagineInputPolicy.durations([1,2,12,13]), [2,12])
    }
    func testExplicitDiscardRemovesOnlyThatScopedFileDraft() {
        let scope = SATWorkspaceScope(workspaceID: "discard", baseURL: nil, account: "one")
        let draft = SATBuildEditorDraft(content: "discarded", baseline: "remote", instruction: "", reply: nil, assistantUncertain: false)
        SATStudioDraftMemory.storeFile(draft, key: "file-a", scope: scope)
        SATStudioDraftMemory.storeFile(draft, key: "file-b", scope: scope)
        SATStudioDraftMemory.clearFile("file-a", scope: scope)
        XCTAssertNil(SATStudioDraftMemory.file("file-a", scope: scope))
        XCTAssertEqual(SATStudioDraftMemory.file("file-b", scope: scope), draft)
    }
    func testPreviewSchemePassesOwnedPathThroughAsyncLoader() async throws {
        let root = "build/async-preview"
        let scope = SATWorkspaceScope(workspaceID: "preview-async", baseURL: nil, account: "fixture", preview: true)
        let path = root + "/index.html"
        SATStudioPreview.write(path: path, content: "<html><head></head><body>Owned path</body></html>", scope: scope)
        let completed = expectation(description: "Scheme response completes")
        let task = StudioSchemeTask { completed.fulfill() }
        let coordinator = SATBuildIsolatedPreview.Coordinator(root: root, load: { supplied in
            XCTAssertEqual(supplied, path)
            return Data(SATStudioPreview.read(path: supplied, root: root, scope: scope).utf8)
        }, onError: { XCTFail($0) })
        let webView = WKWebView(frame: .zero)
        coordinator.webView(webView, start: task)
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertNil(task.failure)
        let text = try XCTUnwrap(String(data: task.bytes, encoding: .utf8))
        XCTAssertTrue(text.contains("Owned path"))
        XCTAssertTrue(text.contains("Content-Security-Policy"))
        coordinator.cancel()
    }
    private func api(refresh: (@MainActor @Sendable () async throws -> String?)? = nil) -> SATStudioAPI {
        StudioURLProtocol.requests = []
        let client = APIClient(baseURL: URL(string: "https://tenant.example")!, bearerToken: "fixture", refreshBearer: refresh, urlSession: SATURLSession.makeTesting(protocolClasses: [StudioURLProtocol.self]))
        return SATStudioAPI(client: client)
    }
    private static func response(_ request: URLRequest, status: Int = 200, body: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!, Data(body.utf8))
    }
}

private final class StudioURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var requests: [URLRequest] = []
    static func body(_ request: URLRequest) throws -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var bytes = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            if count == 0 { return bytes }
            bytes.append(contentsOf: buffer.prefix(count))
        }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        do {
            guard let handler = Self.handler else { throw URLError(.badURL) }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

@MainActor
private final class StudioSchemeTask: NSObject, WKURLSchemeTask {
    let request = URLRequest(url: URL(string: "sat-preview://project/index.html")!)
    var bytes = Data()
    var failure: Error?
    let complete: () -> Void
    init(complete: @escaping () -> Void) { self.complete = complete }
    deinit { }
    func didReceive(_ response: URLResponse) { }
    func didReceive(_ data: Data) { bytes.append(data) }
    func didFinish() { complete() }
    func didFailWithError(_ error: Error) { failure = error; complete() }
}
