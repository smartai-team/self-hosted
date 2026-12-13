import SwiftUI
import Observation
import XCTest
@testable import Smart_AI_Teams

@MainActor
final class SATAgentProfileTests: XCTestCase {
    func testPlaceholderMarkdownDoesNotOverrideResolvedProfile() throws {
        let data = Data(#"{"ok":true,"id":"research","iconId":"cat--ff984d","iconColorId":"charcoal","identityMd":"**Icon:** initials\n**Color:** initials\n"}"#.utf8)
        let detail = try JSONDecoder.api.decode(AgentDetailResponse.self, from: data)
        XCTAssertNil(SATProfileIcon.identityFields(in: detail.identityMd).iconId)
        XCTAssertNil(SATProfileIcon.identityFields(in: detail.identityMd).colorId)
        XCTAssertEqual(detail.savedProfile.iconId, "cat--ff984d")
        XCTAssertEqual(detail.savedProfile.colorId, "charcoal")
    }

    func testExplicitInitialsAndLegacySavedCharactersRemainSupported() throws {
        let initials = SATProfileIcon.identityFields(in: "**Icon:** initials\n**Color:** #00aa00")
        XCTAssertEqual(initials.iconId, "initials")
        XCTAssertEqual(initials.colorId, "#00aa00")
        let oldServer = Data(#"{"ok":true,"id":"research","iconId":"initials","iconColorId":"atelier","identityMd":"**Icon:** cat--ff984d\n**Color:** charcoal\n"}"#.utf8)
        let detail = try JSONDecoder.api.decode(AgentDetailResponse.self, from: oldServer)
        XCTAssertEqual(detail.savedProfile.iconId, "cat--ff984d")
        XCTAssertEqual(detail.savedProfile.colorId, "charcoal")
    }

    func testDraftMigratesLegacyBodyWithoutChangingAppearance() {
        let draft = SATAgentProfileDraft(name: "Research", iconId: "cloud", colorId: "moss")
        XCTAssertEqual(draft.iconId, "cloud--3f6212")
        XCTAssertEqual(draft.colorId, "#edf1f7")
        XCTAssertEqual(draft.bodyHex, "#3f6212")
    }

    func testBodyAndBackgroundEditsRemainIndependentAndRoundTrip() throws {
        var draft = SATAgentProfileDraft(name: "  Research\n  Lead ", iconId: "cat--ff984d", colorId: "charcoal")
        draft.pickBackground("pearl")
        XCTAssertEqual(draft.iconId, "cat--ff984d")
        draft.pickBodyColor("#65A8F3")
        XCTAssertEqual(draft.iconId, "cat--65a8f3")
        XCTAssertEqual(draft.colorId, "pearl")
        draft.pickCharacter(.bunny)
        XCTAssertEqual(draft.iconId, "bunny--65a8f3")
        XCTAssertEqual(draft.normalizedName, "Research Lead")
        let roundTrip = SATAgentProfileDraft(name: draft.normalizedName, iconId: draft.iconId, colorId: draft.colorId)
        XCTAssertEqual(roundTrip.iconId, draft.iconId)
        XCTAssertEqual(roundTrip.bodyHex, draft.bodyHex)
        draft.iconId = "spark"
        draft.pickBackground("#aabbcc")
        XCTAssertEqual(draft.iconId, "spark")
        XCTAssertEqual(draft.colorId, "#aabbcc")
        XCTAssertEqual(SATProfileIcon.visual(iconId: draft.iconId, colorId: draft.colorId)?.glyph, .symbol("sparkle"))
    }

    func testNamesRespectServerUTF16Limit() {
        XCTAssertFalse(SATAgentProfileDraft(name: "   ", iconId: nil, colorId: nil).isValid)
        XCTAssertTrue(SATAgentProfileDraft(name: String(repeating: "😀", count: 32), iconId: nil, colorId: nil).isValid)
        XCTAssertFalse(SATAgentProfileDraft(name: String(repeating: "😀", count: 33), iconId: nil, colorId: nil).isValid)
    }

    func testWorkspaceSwitchAndOldReadsCannotOverwriteCurrentProfile() async throws {
        let directory = SATAgentIdentityDirectory()
        directory.activate(scope: "tenant-a")
        let old = try XCTUnwrap(directory.readToken(id: "main", scope: "tenant-a"))
        directory.remember(id: "main", name: nil, iconId: "cat--ff984d", iconColorId: "pearl", authoritative: true, scope: "tenant-a")
        directory.activate(scope: "tenant-b")
        directory.remember(id: "main", name: nil, iconId: "bunny--65a8f3", iconColorId: "charcoal", authoritative: true, scope: "tenant-b")
        XCTAssertFalse(directory.isCurrent(old))
        directory.remember(id: "main", name: nil, iconId: "initials", iconColorId: "atelier", authoritative: true, scope: "tenant-a")
        XCTAssertEqual(directory.record(for: "main")?.iconId, "bunny--65a8f3")
        directory.activate(scope: "tenant-a")
        XCTAssertFalse(directory.isCurrent(old))
        XCTAssertNil(directory.record(for: "main"))
        directory.activate(scope: nil)
        directory.prepare(scope: "tenant-a")
        XCTAssertNil(directory.scope, "An obsolete API must not restore a signed-out scope")
    }

    func testSavedEditsInvalidateOlderReads() async throws {
        let directory = SATAgentIdentityDirectory()
        directory.activate(scope: "tenant")
        let old = try XCTUnwrap(directory.readToken(id: "main", scope: "tenant"))
        directory.acceptSaved(id: "main", name: nil, iconId: "cat--ff984d", iconColorId: "pearl", token: old)
        XCTAssertFalse(directory.isCurrent(old))
        XCTAssertEqual(directory.record(for: "main")?.iconId, "cat--ff984d")
    }

    func testNewerReadAndSaveSupersedeDelayedResponses() async throws {
        let directory = SATAgentIdentityDirectory()
        directory.activate(scope: "tenant")
        let roster = try XCTUnwrap(directory.readToken(id: "__roster__", scope: "tenant"))
        let old = try XCTUnwrap(directory.readToken(id: "main", scope: "tenant"))
        let newer = try XCTUnwrap(directory.readToken(id: "main", scope: "tenant"))
        XCTAssertFalse(directory.isCurrent(old))
        XCTAssertTrue(directory.isCurrent(newer))
        let save = try XCTUnwrap(directory.readToken(id: "main", scope: "tenant"))
        let duringSave = try XCTUnwrap(directory.readToken(id: "main", scope: "tenant"))
        directory.acceptSaved(id: "main", name: "Saved New", iconId: "cat--ff984d", iconColorId: "pearl", token: save)
        XCTAssertFalse(directory.isCurrent(duringSave))
        XCTAssertFalse(directory.isCurrent(roster))
        directory.ingest([AgentSummary(id: "main", name: "Stale Old", iconId: "initials", iconColorId: "atelier")], scope: "tenant")
        let resolved = directory.resolve(agentId: "main", iconId: "initials", iconColorId: "atelier", displayName: "Stale Old")
        XCTAssertEqual(resolved.name, "Saved New")
        XCTAssertEqual(resolved.iconId, "cat--ff984d")
    }

    func testInitialsBackgroundPreviewsKeepEveryPresetVisible() throws {
        for initial in ["atelier", "ember", "aurora"] {
            var draft = SATAgentProfileDraft(name: "Research", iconId: initial, colorId: initial)
            draft.pickBackground("sage")
            let fills = Set(SATAgentProfileDraft.backgrounds.compactMap {
                SATProfileIcon.visual(iconId: draft.backgroundPreviewIcon, colorId: $0)?.fillHex
            })
            XCTAssertEqual(fills.count, SATAgentProfileDraft.backgrounds.count)
        }
    }

    func testFailedHydrationRetriesAndSuccessfulHydrationHasBoundedFreshness() async {
        let directory = SATAgentIdentityDirectory()
        directory.activate(scope: "tenant")
        let agents = [AgentSummary(id: "main")]
        XCTAssertEqual(directory.beginBackfill(agents, scope: "tenant", now: 100).count, 1)
        XCTAssertTrue(directory.beginBackfill(agents, scope: "tenant", now: 100).isEmpty)
        directory.completeBackfill(id: "main", scope: "tenant", success: false, now: 101)
        XCTAssertEqual(directory.beginBackfill(agents, scope: "tenant", now: 102).count, 1)
        directory.completeBackfill(id: "main", scope: "tenant", success: true, now: 103)
        XCTAssertTrue(directory.beginBackfill(agents, scope: "tenant", now: 104).isEmpty)
        XCTAssertEqual(directory.beginBackfill(agents + [AgentSummary(id: "new")], scope: "tenant", now: 104).map(\.id), ["new"])
        XCTAssertEqual(directory.beginBackfill(agents, scope: "tenant", force: true, now: 105).count, 1)
        directory.completeBackfill(id: "main", scope: "tenant", success: true, now: 106)
        XCTAssertEqual(directory.beginBackfill(agents, scope: "tenant", now: 137).count, 1)
    }

    func testAPIBackfillPreservesResolvedCharacterWhenMarkdownIsPlaceholder() async throws {
        let api = makeAPI()
        ProfileURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/agents/research")
            return (200, Data(#"{"ok":true,"id":"research","iconId":"cat--ff984d","iconColorId":"charcoal","identityMd":"**Icon:** initials\n**Color:** initials\n"}"#.utf8))
        }
        _ = try await api.fetchAgent(id: "research")
        let profile = SATAgentIdentityDirectory.shared.resolve(agentId: "research", iconId: "initials", iconColorId: "atelier", displayName: nil)
        XCTAssertEqual(SATProfileIcon.visual(iconId: profile.iconId, colorId: profile.colorId)?.glyph, .agent(.cat))
        XCTAssertEqual(profile.colorId, "charcoal")
    }

    func testDelayedDetailCannotOverwriteNewerAPIResponse() async throws {
        let api = makeAPI()
        var pending: [ProfileURLProtocol] = []
        let firstArrived = expectation(description: "first detail request")
        let secondArrived = expectation(description: "second detail request")
        ProfileURLProtocol.onRequest = { request in
            Task { @MainActor in
                pending.append(request)
                if pending.count == 1 { firstArrived.fulfill() }
                else { secondArrived.fulfill() }
            }
        }
        defer { ProfileURLProtocol.onRequest = nil }
        let older = Task { try await api.fetchAgent(id: "research") }
        await fulfillment(of: [firstArrived], timeout: 3)
        let newer = Task { try await api.fetchAgent(id: "research") }
        await fulfillment(of: [secondArrived], timeout: 3)
        XCTAssertEqual(pending.count, 2)
        guard pending.count == 2 else { older.cancel(); newer.cancel(); return }
        pending[1].respond(json: #"{"ok":true,"id":"research","name":"New Name","iconId":"cat--ff984d","iconColorId":"pearl"}"#)
        _ = try await newer.value
        pending[0].respond(json: #"{"ok":true,"id":"research","name":"Old Name","iconId":"initials","iconColorId":"atelier"}"#)
        do { _ = try await older.value; XCTFail("Older response must be superseded") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(SATAgentIdentityDirectory.shared.record(for: "research")?.iconId, "cat--ff984d")
        XCTAssertEqual(SATAgentIdentityDirectory.shared.record(for: "research")?.name, "New Name")
    }

    func testDelayedListCannotOverwriteConfirmedProfileSave() async throws {
        let api = makeAPI()
        var listRequest: ProfileURLProtocol?
        let listArrived = expectation(description: "list request")
        ProfileURLProtocol.onRequest = { request in
            Task { @MainActor in
                if request.request.httpMethod == "PATCH" {
                    request.respond(json: #"{"ok":true,"id":"research","name":"Saved New","iconId":"cat--ff984d","iconColorId":"pearl"}"#)
                } else {
                    listRequest = request
                    listArrived.fulfill()
                }
            }
        }
        defer { ProfileURLProtocol.onRequest = nil }
        let olderList = Task { try await api.fetchAgents() }
        await fulfillment(of: [listArrived], timeout: 3)
        _ = try await api.updateAgentProfile(id: "research", draft: SATAgentProfileDraft(name: "Saved New", iconId: "cat--ff984d", colorId: "pearl"))
        let request = try XCTUnwrap(listRequest)
        request.respond(json: #"{"ok":true,"agents":[{"id":"research","name":"Stale Old","iconId":"initials","iconColorId":"atelier"}]}"#)
        do { _ = try await olderList.value; XCTFail("List preceding Save must be superseded") }
        catch { XCTAssertTrue(error is CancellationError) }
        let resolved = SATAgentIdentityDirectory.shared.resolve(agentId: "research", iconId: nil, iconColorId: nil, displayName: "Stale Old")
        XCTAssertEqual(resolved.name, "Saved New")
        XCTAssertEqual(resolved.iconId, "cat--ff984d")
    }

    func testSaveUsesWebContractAndOnlyConfirmedSaveUpdatesDirectory() async throws {
        let api = makeAPI()
        ProfileURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "PATCH")
            XCTAssertEqual(request.url?.path, "/api/agents/research/identity")
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: ProfileURLProtocol.body(request)) as? [String: String])
            XCTAssertEqual(body, ["name": "Research Lead", "iconId": "cat--ff984d", "iconColorId": "pearl"])
            return (200, Data(#"{"ok":true,"id":"research","name":"Research Lead","iconId":"cat--ff984d","iconColorId":"pearl"}"#.utf8))
        }
        let draft = SATAgentProfileDraft(name: " Research  Lead ", iconId: "cat--ff984d", colorId: "pearl")
        _ = try await api.updateAgentProfile(id: "research", draft: draft)
        XCTAssertEqual(SATAgentIdentityDirectory.shared.record(for: "research")?.iconId, "cat--ff984d")
        ProfileURLProtocol.handler = { _ in (500, Data(#"{"ok":false,"error":"save failed"}"#.utf8)) }
        var changed = draft
        changed.pickCharacter(.bunny)
        do { _ = try await api.updateAgentProfile(id: "research", draft: changed); XCTFail("Save should fail") }
        catch { XCTAssertEqual(SATAgentIdentityDirectory.shared.record(for: "research")?.iconId, "cat--ff984d") }
        ProfileURLProtocol.handler = nil
    }

    func testFailedSaveDuringHydrationAllowsForcedRetry() async throws {
        let api = makeAPI()
        let detailArrived = expectation(description: "hydration started")
        let hydrationCompleted = expectation(description: "hydration adopted")
        let retryArrived = expectation(description: "forced hydration retry")
        var delayedDetail: ProfileURLProtocol?
        var detailCount = 0
        ProfileURLProtocol.onRequest = { request in
            Task { @MainActor in
                if request.request.httpMethod == "PATCH" {
                    request.respond(json: #"{"ok":false,"error":"failed"}"#, status: 500)
                } else if request.request.url?.path == "/api/agents" {
                    request.respond(json: #"{"ok":true,"agents":[{"id":"research"}]}"#)
                } else {
                    detailCount += 1
                    if detailCount == 1 { delayedDetail = request; detailArrived.fulfill() }
                    else {
                        request.respond(json: #"{"ok":true,"id":"research","iconId":"cat--ff984d","iconColorId":"pearl"}"#)
                        retryArrived.fulfill()
                    }
                }
            }
        }
        defer { ProfileURLProtocol.onRequest = nil }
        let hydration = Task { try await api.fetchAgents() }
        await fulfillment(of: [detailArrived], timeout: 3)
        do {
            _ = try await api.updateAgentProfile(id: "research", draft: SATAgentProfileDraft(name: "Research", iconId: "bunny--65a8f3", colorId: "charcoal"))
            XCTFail("Save must fail")
        } catch { XCTAssertEqual((error as? APIError)?.statusCode, 500) }
        withObservationTracking {
            _ = SATAgentIdentityDirectory.shared.revision
        } onChange: { hydrationCompleted.fulfill() }
        try XCTUnwrap(delayedDetail).respond(json: #"{"ok":true,"id":"research","iconId":"cat--ff984d","iconColorId":"pearl"}"#)
        _ = try await hydration.value
        await fulfillment(of: [hydrationCompleted], timeout: 3)
        _ = try await api.fetchAgents(forceProfileRefresh: true)
        await fulfillment(of: [retryArrived], timeout: 3)
        XCTAssertEqual(detailCount, 2, "Failed Save must not strand the hydration reservation")
    }

    func testOldProfileClientDoesNotRefreshAfterWorkspaceOrAccountSwitch() async throws {
        for accountSwitch in [false, true] {
            var persisted: [TenantCredentials] = []
            let session = makeSession { persisted.append($0) }
            let api = try XCTUnwrap(session.makeTenantAPI())
            let patchArrived = expectation(description: "profile patch arrived")
            var delayed: ProfileURLProtocol?
            var requestCount = 0
            ProfileURLProtocol.onRequest = { request in
                Task { @MainActor in
                    requestCount += 1
                    if requestCount == 1 { delayed = request; patchArrived.fulfill() }
                    else { request.respond(json: #"{"ok":false}"#, status: 401) }
                }
            }
            let save = Task { try await api.updateAgentProfile(id: "research", draft: SATAgentProfileDraft(name: "Research", iconId: "cat--ff984d", colorId: "pearl")) }
            await fulfillment(of: [patchArrived], timeout: 3)
            if accountSwitch { session.cpToken = "other-account" }
            else { configure(session, workspace: "tenant-b") }
            try XCTUnwrap(delayed).respond(json: #"{"ok":false}"#, status: 401)
            do { _ = try await save.value; XCTFail("Obsolete client must fail") }
            catch { XCTAssertTrue(error is CancellationError, "An obsolete response is cancelled before it can affect the current account") }
            XCTAssertEqual(requestCount, 1, "An obsolete client must not refresh or replay")
            XCTAssertTrue(persisted.isEmpty)
            ProfileURLProtocol.onRequest = nil
        }
    }

    func testSwitchDuringRefreshCannotInstallPersistOrReplayOldCredentials() async throws {
        var persisted: [TenantCredentials] = []
        let session = makeSession { persisted.append($0) }
        let api = try XCTUnwrap(session.makeTenantAPI())
        let refreshArrived = expectation(description: "refresh started")
        var delayedRefresh: ProfileURLProtocol?
        var requestCount = 0
        ProfileURLProtocol.onRequest = { request in
            Task { @MainActor in
                requestCount += 1
                if request.request.url?.path == "/auth/mobile/refresh" {
                    delayedRefresh = request
                    refreshArrived.fulfill()
                } else { request.respond(json: #"{"ok":false}"#, status: 401) }
            }
        }
        defer { ProfileURLProtocol.onRequest = nil }
        let save = Task { try await api.updateAgentProfile(id: "research", draft: SATAgentProfileDraft(name: "Research", iconId: "cat--ff984d", colorId: "pearl")) }
        await fulfillment(of: [refreshArrived], timeout: 3)
        configure(session, workspace: "tenant-b")
        try XCTUnwrap(delayedRefresh).respond(json: #"{"ok":true,"accessToken":"new-a","refreshToken":"rotated-a","expiresIn":3600,"user":{"email":"test@example.com"}}"#)
        do { _ = try await save.value; XCTFail("Obsolete refresh must fail") }
        catch { XCTAssertEqual(error as? SATTalkError, .ownershipChanged) }
        XCTAssertEqual(session.tenantToken, "access-tenant-b")
        XCTAssertEqual(session.tenantRefreshToken, "refresh-tenant-b")
        XCTAssertTrue(persisted.isEmpty, "A's refresh must not be stored under B")
        XCTAssertEqual(requestCount, 2, "A's PATCH must not replay after a workspace switch")
    }

    func testCurrentSessionRefreshPersistsAndReplaysProfileWithOwnBearer() async throws {
        var persisted: [TenantCredentials] = []
        let session = makeSession { persisted.append($0) }
        let api = try XCTUnwrap(session.makeTenantAPI())
        var patchCount = 0
        ProfileURLProtocol.handler = { request in
            if request.url?.path == "/auth/mobile/refresh" {
                XCTAssertEqual(request.url?.host, "tenant-a.example.com")
                return (200, Data(#"{"ok":true,"accessToken":"new-a","refreshToken":"rotated-a","expiresIn":3600,"user":{"email":"test@example.com"}}"#.utf8))
            }
            patchCount += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), patchCount == 1 ? "Bearer access-tenant-a" : "Bearer new-a")
            return patchCount == 1 ? (401, Data(#"{"ok":false}"#.utf8))
                : (200, Data(#"{"ok":true,"id":"research","name":"Research","iconId":"cat--ff984d","iconColorId":"pearl"}"#.utf8))
        }
        defer { ProfileURLProtocol.handler = nil }
        _ = try await api.updateAgentProfile(id: "research", draft: SATAgentProfileDraft(name: "Research", iconId: "cat--ff984d", colorId: "pearl"))
        XCTAssertEqual(patchCount, 2)
        XCTAssertEqual(session.tenantToken, "new-a")
        XCTAssertEqual(persisted, [TenantCredentials(workspaceId: "tenant-a", tenantBaseURL: "https://tenant-a.example.com", accessToken: "new-a", refreshToken: "rotated-a")])
    }

    private func makeSession(persist: @escaping (TenantCredentials) throws -> Void) -> AppSession {
        let session = AppSession(tenantURLSession: SATURLSession.makeTesting(protocolClasses: [ProfileURLProtocol.self]), persistTenantCredentials: persist)
        session.cpToken = "account-a"
        configure(session, workspace: "tenant-a")
        return session
    }

    private func configure(_ session: AppSession, workspace: String) {
        session.activeWorkspace = WorkspaceRecord(id: workspace, tenantId: nil, workspaceName: nil, status: "active", customDomainUrl: nil, cloudRunUrl: nil)
        session.tenantBaseURL = URL(string: "https://\(workspace).example.com")!
        session.tenantToken = "access-\(workspace)"
        session.tenantRefreshToken = "refresh-\(workspace)"
        session.phase = .active
    }

    private func makeAPI() -> TenantAPI {
        let url = URL(string: "https://profile-tests.example.com")!
        SATAgentIdentityDirectory.shared.activate(scope: nil)
        SATAgentIdentityDirectory.shared.activate(scope: SATAgentProfileDiagnostics.scope(url))
        return TenantAPI(baseURL: url, accessToken: "test-token", urlSession: SATURLSession.makeTesting(protocolClasses: [ProfileURLProtocol.self]))
    }
}

private final class ProfileURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    static var onRequest: ((ProfileURLProtocol) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let onRequest = Self.onRequest { onRequest(self); return }
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (status, data) = try handler(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
    func respond(json: String, status: Int = 200) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    static func body(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
            if count == 0 { break }
            result.append(buffer, count: count)
        }
        return result
    }
}
