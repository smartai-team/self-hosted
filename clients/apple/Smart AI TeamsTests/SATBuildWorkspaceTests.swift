import XCTest
import SwiftUI
import Observation
@testable import Smart_AI_Teams

@MainActor
final class SATBuildWorkspaceTests: XCTestCase {
    override func tearDown() { BuildBrowseURLProtocol.handler = nil; BuildBrowseURLProtocol.requests = []; super.tearDown() }
    private func api(refresh: (@MainActor () async throws -> String?)? = nil) -> SATStudioAPI {
        SATStudioAPI(client: APIClient(baseURL: URL(string: "https://tenant.example")!, bearerToken: "fixture", refreshBearer: refresh, urlSession: SATURLSession.makeTesting(protocolClasses: [BuildBrowseURLProtocol.self])))
    }
    private func context(allowed: @escaping () -> Bool = { true }, denied: @escaping () -> Void = {}) -> SATBuildReadContext {
        SATBuildReadContext(scope: .init(workspaceID: "one", baseURL: nil, account: "fixture"), api: { nil }, allowed: allowed, denied: denied)
    }
    func testReadRoutesUseTenantBearerAndEncodeSearchAndAppValues() async throws {
        BuildBrowseURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            let body: String
            switch request.url!.path {
            case "/api/workspace-sql/status": body = #"{"ok":true,"entitled":false,"plan":"core","limits":{"queriesPerHour":0,"storageBytes":0,"backupsEnabled":false},"queriesThisHour":0,"storageBytes":null}"#
            case "/api/workspace-apps": body = #"{"ok":true,"apps":[]}"#
            case "/api/workspace-sql/tables": body = #"{"ok":true,"tables":[]}"#
            case "/api/workspace-sql/tables/leads":
                XCTAssertEqual(components.queryItems?.first { $0.name == "search" }?.value, "A&limit=900#?/+")
                XCTAssertEqual(components.queryItems?.filter { $0.name == "limit" }.map(\.value), ["50"])
                XCTAssertEqual(components.queryItems?.first { $0.name == "offset" }?.value, "50")
                body = #"{"ok":true,"table":"leads","columns":[],"rows":[],"total":50,"limit":50,"offset":50}"#
            case "/api/workspace-apps/usage":
                XCTAssertEqual(components.queryItems?.first { $0.name == "slug" }?.value, "site&range=90d")
                XCTAssertEqual(components.queryItems?.filter { $0.name == "range" }.map(\.value), ["30d"])
                body = #"{"ok":true,"totals":{"pageVisits":0,"apiHits":0,"uniqueVisitors":0},"apps":[]}"#
            default: XCTFail("Unexpected route"); body = "{}"
            }
            return (200, body)
        }
        let api = api()
        let status = try await api.buildStatus(); XCTAssertFalse(status.entitled)
        _ = try await api.liveApps(); _ = try await api.buildTables()
        _ = try await api.buildTable("leads", search: "A&limit=900#?/+", offset: 50)
        _ = try await api.buildUsage(range: "30d", slug: "site&range=90d")
        XCTAssertEqual(BuildBrowseURLProtocol.requests.count, 5)
    }
    func testReadsRetainExistingSingle401Refresh() async throws {
        var refreshes = 0
        BuildBrowseURLProtocol.handler = { _ in BuildBrowseURLProtocol.requests.count == 1 ? (401, #"{"ok":false,"error":"Expired"}"#) : (200, #"{"ok":true,"apps":[]}"#) }
        _ = try await api(refresh: { refreshes += 1; return "fresh" }).liveApps()
        XCTAssertEqual(refreshes, 1); XCTAssertEqual(BuildBrowseURLProtocol.requests.count, 2)
        XCTAssertEqual(BuildBrowseURLProtocol.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer fresh")
    }
    func testInvalidRoutesNeverDispatch() async {
        let api = api()
        for name in ["../status", "..", "name?op=write", "a/b", "a%2Fb", ""] {
            do { _ = try await api.buildTable(name, search: "", offset: 0); XCTFail("Accepted \(name)") } catch {}
        }
        do { _ = try await api.buildTable("leads", search: "", offset: -1); XCTFail() } catch {}
        do { _ = try await api.buildUsage(range: "all", slug: ""); XCTFail() } catch {}
        XCTAssertTrue(BuildBrowseURLProtocol.requests.isEmpty)
    }
    func testTableContractKeepsSnakeCaseFieldNamesAndPaging() throws {
        let raw = #"{"ok":true,"table":"leads","columns":[{"name":"first_name","label":"First name","kind":"text"}],"rows":[{"rowId":"pk:1","values":{"first_name":"Ada","active":true,"amount":2,"note":null,"payload":{"x":1}}}],"total":51,"limit":50,"offset":0}"#
        let page = try JSONDecoder.api.decode(SATBuildTablePage.self, from: Data(raw.utf8))
        XCTAssertEqual(page.rows.first?.rowId, "pk:1")
        XCTAssertEqual(page.rows.first?.values["first_name"], .string("Ada"))
        XCTAssertTrue(page.hasNext); XCTAssertEqual(page.rangeLabel, "1–1 of 51 rows")
        XCTAssertEqual(SATBuildCellDisplay.text(page.rows.first?.values["active"]), "Yes")
        XCTAssertEqual(SATBuildCellDisplay.text(page.rows.first?.values["note"]), "—")
        XCTAssertEqual(SATBuildCellDisplay.text(page.rows.first?.values["payload"]), #"{"x":1}"#)
    }
    func testLiveContractHasNoRequiredSecretsAndRejectsUnsafeLinks() throws {
        let raw = #"{"ok":true,"apps":[{"slug":"site","title":"Site","status":"live","publicUrl":"https://site.example","usage7d":{"pageVisits":1,"apiHits":2,"uniqueVisitors":1}}]}"#
        let apps = try JSONDecoder.api.decode(SATBuildAppsResponse.self, from: Data(raw.utf8)).apps
        XCTAssertEqual(apps.first?.usage7d?.errors, 0); XCTAssertEqual(apps.first?.shareURL?.host, "site.example")
        for value in ["javascript:alert(1)", "file:///etc/passwd", "https://user:secret@site.example", "/api/private", "http://site.example"] {
            let app = SATBuildLiveApp(slug: "site", title: "Site", status: "live", publicUrl: value, apiUrl: nil, usage7d: nil)
            XCTAssertNil(app.shareURL, value)
        }
    }
    func testDeniedReadNeverRunsAndRevokedInflightResultIsDiscarded() async {
        let read = SATBuildReadState<Int>(); var calls = 0; var allowed = false
        let context = context(allowed: { allowed })
        await read.load(context, stage: "fixture") { calls += 1; return 1 }
        XCTAssertEqual(calls, 0); XCTAssertNil(read.value)
        allowed = true
        var resume: CheckedContinuation<Int, Never>?
        let task = Task { await read.load(context, stage: "fixture") { await withCheckedContinuation { resume = $0 } } }
        while resume == nil { await Task.yield() }
        allowed = false; resume?.resume(returning: 42); await task.value
        XCTAssertNil(read.value); XCTAssertNil(read.error); XCTAssertFalse(read.loading)
    }
    func testNewerReadWinsAndObsoleteFailureCannotOverwriteIt() async {
        let read = SATBuildReadState<Int>(); let context = context()
        var resume: CheckedContinuation<Int, Error>?
        let first = Task { await read.load(context, stage: "fixture") { try await withCheckedThrowingContinuation { resume = $0 } } }
        while resume == nil { await Task.yield() }
        await read.load(context, stage: "fixture") { 2 }
        resume?.resume(throwing: APIError.decode); await first.value
        XCTAssertEqual(read.value, 2); XCTAssertNil(read.error); XCTAssertFalse(read.loading)
    }
    func testCancellationDoesNotBecomeFailureAndPlanAndFeatureDenialsDiffer() async {
        let read = SATBuildReadState<Int>(); var denials = 0; let context = context(denied: { denials += 1 })
        await read.load(context, stage: "fixture") { throw CancellationError() }
        XCTAssertNil(read.error); XCTAssertFalse(read.planRequired)
        await read.load(context, stage: "fixture") { throw APIError.http(status: 402, message: "Pro", code: "PAID_PLAN_REQUIRED") }
        XCTAssertTrue(read.planRequired); XCTAssertEqual(denials, 0)
        await read.load(context, stage: "fixture") { throw APIError.http(status: 403, message: "Build unavailable", code: "BUILD_BETA") }
        XCTAssertFalse(read.planRequired); XCTAssertEqual(denials, 1); XCTAssertNotNil(read.error)
        await read.load(context, stage: "fixture") { 7 }
        XCTAssertEqual(read.value, 7); XCTAssertNil(read.error)
    }
    func testStatusRevalidationKeepsKnownValueMountedUntilResponse() async {
        let read = SATBuildReadState<Int>(); let context = context()
        await read.load(context, stage: "fixture") { 1 }
        var resume: CheckedContinuation<Int, Never>?
        let refresh = Task { await read.load(context, stage: "fixture", preserveValue: true) { await withCheckedContinuation { resume = $0 } } }
        while resume == nil { await Task.yield() }
        XCTAssertEqual(read.value, 1); XCTAssertTrue(read.loading)
        resume?.resume(returning: 2); await refresh.value
        XCTAssertEqual(read.value, 2); XCTAssertFalse(read.loading)
        await read.load(context, stage: "fixture", preserveValue: true) { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(read.value, 2); XCTAssertNotNil(read.error)
        await read.load(context, stage: "fixture", preserveValue: true) { throw APIError.http(status: 402, message: "Pro required", code: nil) }
        XCTAssertNil(read.value); XCTAssertTrue(read.planRequired)
    }
    func testCapturedSheetContextRequiresAffirmativeStatusAfterRevalidation() async {
        let status = SATBuildReadState<SATBuildSQLStatus>()
        let base = SATBuildReadContext(scope: .init(workspaceID: "sheet", baseURL: nil, account: "fixture", preview: true), api: { nil }, allowed: { true }, denied: {})
        let retainedSheet = base.requiringStatus(status)
        XCTAssertFalse(retainedSheet.allowed())
        await status.load(base, stage: "fixture") { SATBuildBrowsePreview.status }
        XCTAssertTrue(retainedSheet.allowed())
        await status.load(base, stage: "fixture", preserveValue: true) { throw URLError(.notConnectedToInternet) }
        XCTAssertNotNil(status.value); XCTAssertFalse(retainedSheet.allowed())
        await status.load(base, stage: "fixture", preserveValue: true) { SATBuildBrowsePreview.status }
        XCTAssertTrue(retainedSheet.allowed())
        let denied = SATBuildSQLStatus(ok: true, entitled: false, plan: "core", limits: .init(queriesPerHour: 0, storageBytes: 0, backupsEnabled: false), queriesThisHour: 0, storageBytes: nil)
        await status.load(base, stage: "fixture", preserveValue: true) { denied }
        XCTAssertFalse(retainedSheet.allowed(), "An HTTP200 with entitled:false must revoke already captured sheet authority")
        do {
            _ = try await retainedSheet.read(preview: 1) { _ in XCTFail("Denied read dispatched"); return 1 }
            XCTFail("Denied captured context returned a result")
        } catch is CancellationError {} catch { XCTFail("Unexpected error") }
    }
    func testMountedTableSearchSurvivesTemporaryAccessRevalidation() async throws {
        let access = BuildBrowseAccessFixture()
        let context = SATBuildReadContext(scope: .init(workspaceID: "mounted-build", baseURL: nil, account: "fixture", preview: true), api: { nil }, allowed: { access.allowed }, denied: {})
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let session = AppSession(); session.enterPreviewMode()
        let status = SATBuildReadState<SATBuildSQLStatus>()
        let host = UIHostingController(rootView: SATBuildWorkspaceView(section: .data, context: context, onStudio: {}, status: status).environment(session).environment(\.satTheme, SATTheme()))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        func fields(_ view: UIView) -> [UITextField] { (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        for _ in 0..<100 {
            if fields(host.view).contains(where: { $0.placeholder == "Search rows" }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let field = try XCTUnwrap(fields(host.view).first { $0.placeholder == "Search rows" })
        field.text = "Sam"; field.sendActions(for: .editingChanged)
        access.allowed = false
        try await Task.sleep(for: .milliseconds(80))
        access.allowed = true
        try await Task.sleep(for: .milliseconds(120))
        let restored = try XCTUnwrap(fields(host.view).first { $0.placeholder == "Search rows" })
        XCTAssertTrue(restored === field, "The mounted browser must survive unknown access and the status refresh")
        XCTAssertEqual(restored.text, "Sam")
        await status.load(context, stage: "fixture", preserveValue: true) { throw URLError(.notConnectedToInternet) }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(fields(host.view).contains { $0 === field }, "A transient status failure must retain the hidden browser")
        await status.load(context, stage: "fixture", preserveValue: true) { SATBuildBrowsePreview.status }
        try await Task.sleep(for: .milliseconds(120))
        let recovered = try XCTUnwrap(fields(host.view).first { $0.placeholder == "Search rows" })
        XCTAssertTrue(recovered === field); XCTAssertEqual(recovered.text, "Sam")
        await status.load(context, stage: "fixture", preserveValue: true) {
            SATBuildSQLStatus(ok: true, entitled: false, plan: "core", limits: .init(queriesPerHour: 0, storageBytes: 0, backupsEnabled: false), queriesThisHour: 0, storageBytes: nil)
        }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(fields(host.view).contains { $0 === field }, "Confirmed entitlement denial removes protected content")
        window.backgroundColor = .black; host.view.backgroundColor = .black
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
        let cg = try XCTUnwrap(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let bitmap = try XCTUnwrap(CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let foreground = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 32 && pixels[$0 + 1] > 32 && pixels[$0 + 2] > 32 }.count
        XCTAssertGreaterThan(foreground, 100, "The mounted Pro-required message must render rather than a blank denied panel")
    }
    func testPreviewNeverBuildsARealClient() async throws {
        let context = SATBuildReadContext(scope: .init(workspaceID: "demo", baseURL: nil, account: "fixture", preview: true), api: { XCTFail("Preview client requested"); return nil }, allowed: { true }, denied: {})
        let value = try await context.read(preview: SATBuildBrowsePreview.page()) { _ in XCTFail("Preview network"); return SATBuildBrowsePreview.page() }
        XCTAssertEqual(value.rows.count, 2)
    }
}

private final class BuildBrowseURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        do {
            guard let handler = Self.handler else { throw URLError(.badURL) }
            let (status, body) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@MainActor @Observable
private final class BuildBrowseAccessFixture {
    var allowed = true
    deinit {}
}
