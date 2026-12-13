import Foundation
import SwiftUI

@Observable
final class AppSession {
    let subscriptionStore = SATSubscriptionStore()
    enum Phase: Equatable {
        case loading
        case signedOut
        case pickingWorkspace
        case active
    }

    var phase: Phase = .loading
    var cpUser: SATUser? {
        didSet { if cpUser != oldValue { tenantSessionGeneration = UUID() } }
    }
    var cpToken: String? {
        didSet { if cpToken != oldValue { tenantSessionGeneration = UUID(); biometricUnlockAttempt = nil; hasFreshControlPlaneMembership = false } }
    }
    var workspaces: [WorkspaceRecord] = []
    var activeWorkspace: WorkspaceRecord? {
        didSet { if activeWorkspace?.id != oldValue?.id { tenantSessionGeneration = UUID() } }
    }
    var tenantBaseURL: URL? {
        didSet { if tenantBaseURL != oldValue { tenantSessionGeneration = UUID() } }
    }
    private var storedTenantToken: String?
    private var storedTenantRefreshToken: String?
    // Raw SSE/WebView callers must not acquire authenticated network authority
    // from a cached shell. The bounded validator uses its captured credentials.
    var tenantToken: String? {
        get { isShowingCachedWorkspace ? nil : storedTenantToken }
        set { storedTenantToken = newValue }
    }
    var tenantRefreshToken: String? {
        get { isShowingCachedWorkspace ? nil : storedTenantRefreshToken }
        set { storedTenantRefreshToken = newValue }
    }
    var lastError: String?
    var workspaceOpeningStatus: String?
    private(set) var isShowingCachedWorkspace = false
    var bannerMessage: String?
    var bannerIsError = false
    var isBiometricLocked = false
    var unreadNotificationCount = 0

    var usePreviewData = false {
        didSet { if usePreviewData != oldValue { tenantSessionGeneration = UUID() } }
    }

    private let cpKeychainService = "com.smartaiteam.controlplane"
    private var tenantSessionGeneration = UUID() {
        didSet {
            talkRecoveries.removeAll()
            factoryFloorStates.removeAll()
            factoryMissingThrough.removeAll()
            factoryAccess = SATFactoryReadAccess()
        }
    }
    private(set) var factoryAccess = SATFactoryReadAccess()
    @ObservationIgnored private var factoryReadSequence = 0
    func beginFactoryRead() -> Int {
        factoryReadSequence += 1
        return factoryReadSequence
    }
    @discardableResult
    func confirmFactoryAccess(_ allowed: Bool, read: Int) -> Bool {
        let accepted = factoryAccess.record(allowed: allowed, read: read)
        if accepted && !allowed { factoryFloorStates.removeAll() }
        return accepted
    }

    var factoryFloorStates: [String: SATFactoryFloorState] = [:]
    @ObservationIgnored private var factoryMissingThrough: [String: Int] = [:]

    func hasFactoryFloor(_ floor: SATFactoryFloorState) -> Bool {
        factoryAccess.allowed && factoryFloorStates[floor.factory.id] === floor
    }

    func markFactoryMissing(_ floor: SATFactoryFloorState, read: Int) {
        guard hasFactoryFloor(floor), read > floor.lastReadSequence else { return }
        factoryMissingThrough[floor.factory.id] = read
        factoryFloorStates.removeValue(forKey: floor.factory.id)
    }

    func installFactoryFloor(_ floor: SATFactoryFloorState, read: Int) {
        let id = floor.factory.id
        guard factoryAccess.allowed, read > factoryAccess.deniedThrough,
              read > (factoryMissingThrough[id] ?? 0), factoryFloorStates[id] == nil else { return }
        factoryMissingThrough.removeValue(forKey: id)
        factoryFloorStates[id] = floor
    }
    private var tenantRefreshFlight: (id: UUID, context: TenantRefreshContext, task: Task<String, Error>)?
    // Failed/pending captions survive ordinary navigation, within this signed-in
    // workspace's memory only. They are never exported to another account or disk.
    private var talkRecoveries: [String: (identity: UUID, call: SATTalkSessionController)] = [:]
    private var workspaceOpenAttempt = UUID()
    private let appLockDefaults: UserDefaults
    private var appLockBackgroundedAt: ContinuousClock.Instant?
    private var biometricUnlockAttempt: (id: UUID, account: String)?
    private let tenantURLSession: URLSession
    private let controlPlaneURLSession: URLSession
    private let persistTenantCredentials: @MainActor (TenantCredentials) throws -> Void
    private let loadTenantCredentials: @MainActor (String) -> TenantCredentials?
    private let clearTenantCredentials: @MainActor (String) -> Void
    private let workspaceCache: SATAuthorizedWorkspaceCache
    private var hasFreshControlPlaneMembership = false
    private var controlPlaneSyncingToken: String?
    var isWorkspaceSynchronizing: Bool {
        isShowingCachedWorkspace && cpToken != nil && controlPlaneSyncingToken == cpToken
    }

    // UI hosts may release this value-owning session inside task-local storage.
    // No actor-bound cleanup is needed; avoid synthesized teardown (swift#88036).
    deinit {}

    init(
        tenantURLSession: URLSession = SATURLSession.shared,
        controlPlaneURLSession: URLSession = SATURLSession.shared,
        appLockDefaults: UserDefaults = .standard,
        persistTenantCredentials: @escaping @MainActor (TenantCredentials) throws -> Void = { try TenantCredentialStore.save($0) },
        loadTenantCredentials: @escaping @MainActor (String) -> TenantCredentials? = { TenantCredentialStore.load(workspaceId: $0) },
        clearTenantCredentials: @escaping @MainActor (String) -> Void = { TenantCredentialStore.clear(workspaceId: $0) },
        workspaceCache: SATAuthorizedWorkspaceCache = .shared
    ) {
        self.tenantURLSession = tenantURLSession
        self.controlPlaneURLSession = controlPlaneURLSession
        self.appLockDefaults = appLockDefaults
        self.persistTenantCredentials = persistTenantCredentials
        self.loadTenantCredentials = loadTenantCredentials
        self.clearTenantCredentials = clearTenantCredentials
        self.workspaceCache = workspaceCache
    }

    private struct TenantRefreshContext {
        let generation: UUID
        let workspaceId: String
        let baseURL: URL
        let refreshToken: String
    }

    private var tenantRefreshContext: TenantRefreshContext? {
        guard !usePreviewData, let workspace = activeWorkspace,
              let baseURL = tenantBaseURL, let refreshToken = storedTenantRefreshToken else { return nil }
        return TenantRefreshContext(generation: tenantSessionGeneration, workspaceId: workspace.id,
                                    baseURL: baseURL, refreshToken: refreshToken)
    }

    private func matchesTenantSession(_ context: TenantRefreshContext) -> Bool {
        !usePreviewData && tenantSessionGeneration == context.generation
            && activeWorkspace?.id == context.workspaceId && tenantBaseURL == context.baseURL
    }

    @MainActor
    func bootstrap() async {
        beginSessionRestore(token: SessionCredentialStore.load(key: "cp-token", service: cpKeychainService))
        guard let cpToken else { return }
        restoreCachedWorkspace(token: cpToken)
        await synchronizeControlPlaneSession(token: cpToken)
    }

    @MainActor
    func synchronizeControlPlaneSession(token cpToken: String) async {
        guard self.cpToken == cpToken, controlPlaneSyncingToken != cpToken else { return }
        controlPlaneSyncingToken = cpToken
        defer { if controlPlaneSyncingToken == cpToken { controlPlaneSyncingToken = nil } }
        do {
            let api = ControlPlaneAPI(token: cpToken, urlSession: controlPlaneURLSession)
            let user = try await api.fetchUser()
            guard self.cpToken == cpToken, !Task.isCancelled else { return }
            if let cachedUser = cpUser, isShowingCachedWorkspace,
               cachedUser.email.lowercased() != user.email.lowercased() {
                workspaceCache.invalidate(token: cpToken)
                clearControlPlaneSession(); phase = .signedOut
                return
            }
            cpUser = user
            try await reloadWorkspaces()
            guard self.cpToken == cpToken, !Task.isCancelled else { return }

            if isShowingCachedWorkspace, let selected = activeWorkspace,
               !workspaces.contains(where: { $0.id == selected.id && $0.status == "active" }) {
                workspaceCache.invalidate(token: cpToken)
                tenantSessionGeneration = UUID()
                tenantToken = nil; tenantRefreshToken = nil; tenantBaseURL = nil; activeWorkspace = nil
                isShowingCachedWorkspace = false; phase = .pickingWorkspace
                return
            }

            let selectedID = isShowingCachedWorkspace ? activeWorkspace?.id : UserDefaults.standard.string(forKey: AppConfig.Keys.selectedWorkspaceId)
            if let savedId = selectedID,
               let ws = workspaces.first(where: { $0.id == savedId }) {
                await openSavedWorkspace(ws)
            } else {
                phase = .pickingWorkspace
                if workspaces.isEmpty {
                    lastError = "No workspaces on this account yet. Create one at app.smartaiteam.com."
                }
            }
        } catch {
            guard self.cpToken == cpToken, !(error is CancellationError), !Task.isCancelled else { return }
            SATLog.error("bootstrap failed code=\(SATAgentProfileDiagnostics.errorCode(error))")
            if let status = (error as? APIError)?.statusCode, status == 401 || status == 403 {
                workspaceCache.invalidate(token: cpToken)
                clearControlPlaneSession(); phase = .signedOut
                lastError = UserFacingError.message(for: error)
            } else if isShowingCachedWorkspace {
                // The inline cached-work notice exposes an explicit retry once
                // this attempt ends; do not imply a reconnect is still running.
                SATLog.debug("workspace_cache stage=sync outcome=retry_available")
            } else {
                // A network outage is not evidence that an existing login expired.
                lastError = UserFacingError.message(for: error); phase = .pickingWorkspace
            }
        }
    }

    @MainActor
    @discardableResult
    func restoreCachedWorkspace(token: String) -> Bool {
        guard cpToken == token, let entry = workspaceCache.loadEntry(token: token),
              let selected = entry.workspaces.first(where: { $0.id == entry.selectedWorkspaceID }),
              let credentials = loadTenantCredentials(selected.id),
              credentials.ownerEmail == entry.user.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let origin = URL(string: credentials.tenantBaseURL), origin.absoluteString == entry.tenantOrigin,
              workspaceCache.scope(token: token, workspaceID: selected.id, origin: origin) != nil else { return false }
        cpUser = entry.user; workspaces = entry.workspaces
        activeWorkspace = selected; tenantBaseURL = origin
        tenantToken = credentials.accessToken; tenantRefreshToken = credentials.refreshToken
        isShowingCachedWorkspace = true
        phase = .active
        // beginSessionRestore established the app lock before any cached UI.
        SATLog.debug("workspace_cache stage=entry outcome=restored read_only=true")
        return true
    }

    @MainActor
    private func saveAuthorizedWorkspaceEntry() {
        guard hasFreshControlPlaneMembership, let token = cpToken, let user = cpUser, let workspace = activeWorkspace,
              let origin = tenantBaseURL, workspaces.contains(where: { $0.id == workspace.id && $0.status == "active" }) else { return }
        workspaceCache.saveEntry(.init(user: user, workspaces: workspaces, selectedWorkspaceID: workspace.id,
                                       tenantOrigin: origin.absoluteString), token: token)
        isShowingCachedWorkspace = false
    }

    @MainActor
    func openSavedWorkspace(_ workspace: WorkspaceRecord, connect: (@MainActor () async throws -> Void)? = nil) async {
        switch await restoreTenantSession(workspace: workspace) {
        case .validated: phase = .active; return
        case .denied, .superseded: return
        case .needsConnection: break
        }
        await reconnectSavedWorkspace(workspace, connect: connect)
    }

    /// Re-validate tenant tokens when app returns to foreground.
    @MainActor
    func reconnectSavedWorkspace(_ workspace: WorkspaceRecord, connect: (@MainActor () async throws -> Void)? = nil) async {
        let account = cpToken
        let generation = tenantSessionGeneration
        do {
            if let connect { try await connect() }
            else { try await connectWorkspace(workspace) }
        } catch {
            // A tenant outage preserves login, but a stale completion cannot
            // undo sign-out or replace the state of a newer account/selection.
            guard cpToken == account, tenantSessionGeneration == generation,
                  !(error is CancellationError), !Task.isCancelled else { return }
            if let api = error as? APIError,
               api.statusCode == 401 || api.statusCode == 403
                || (api.statusCode == 404 && api.code == "WORKSPACE_NOT_FOUND") {
                _ = denyWorkspaceRestore(workspace)
                if api.statusCode == 401 { lastError = UserFacingError.message(for: error) }
                return
            }
            lastError = UserFacingError.message(for: error)
            if isShowingCachedWorkspace {
                SATLog.debug("workspace_cache stage=reconnect outcome=retry_available")
            } else { phase = .pickingWorkspace }
        }
    }

    /// Re-validate tenant tokens when app returns to foreground.
    @MainActor
    func refreshActiveSessionIfNeeded() async {
        guard phase == .active, !usePreviewData, let ws = activeWorkspace else { return }
        if isShowingCachedWorkspace {
            if let cpToken { await synchronizeControlPlaneSession(token: cpToken) }
            return
        }
        switch await restoreTenantSession(workspace: ws) {
        case .validated:
            await SATPushNotifications.syncRegisteredDevice(with: self)
            return
        case .denied, .superseded: return
        case .needsConnection: break
        }
        do {
            try await connectWorkspace(ws)
        } catch {
            showBanner(UserFacingError.message(for: error), isError: true)
        }
    }

    @MainActor
    func completeNativeSignIn(_ result: NativeAuthResult, flow: NativeAuthFlow) async throws {
        lastError = nil
        try storeControlPlaneToken(result.cpToken)
        cpUser = result.user
        try await reloadWorkspaces()
        SATBiometricLock.isEnabled = true
        if workspaces.isEmpty {
            lastError = flow == .signup
                ? "Account created. Finish setup at app.smartaiteam.com, then return here to open your workspace."
                : "No workspaces on this account yet. Create one at app.smartaiteam.com."
        }
        phase = .pickingWorkspace
        isBiometricLocked = false
        SATHaptics.success()
    }

    private var appLockEligible: Bool {
        cpToken != nil && !usePreviewData && phase != .signedOut
            && SATBiometricLock.isEnabled(in: appLockDefaults)
    }

    @MainActor
    func lockForBackgroundIfNeeded(at now: ContinuousClock.Instant = .now) {
        biometricUnlockAttempt = nil
        guard appLockEligible else { appLockBackgroundedAt = nil; return }
        // Duplicate background callbacks must not extend the grace period.
        if appLockBackgroundedAt == nil { appLockBackgroundedAt = now }
        if SATAppLockTimeout.stored(in: appLockDefaults) == .always { isBiometricLocked = true }
        SATLog.debug("app_lock stage=background policy_seconds=\(SATAppLockTimeout.stored(in: appLockDefaults).rawValue) locked=\(isBiometricLocked)")
    }

    #if targetEnvironment(macCatalyst)
    func lockOnMacDeactivation(at now: ContinuousClock.Instant = .now) {
        // A system authentication prompt can temporarily deactivate the app.
        // A genuine background transition still invalidates its pending attempt.
        guard biometricUnlockAttempt == nil else { return }
        lockForBackgroundIfNeeded(at: now)
    }
    #endif

    @MainActor
    func checkAppLockOnForeground(at now: ContinuousClock.Instant = .now) {
        defer { appLockBackgroundedAt = nil }
        guard appLockEligible, !isBiometricLocked, let start = appLockBackgroundedAt else { return }
        let policy = SATAppLockTimeout.stored(in: appLockDefaults)
        if policy.hasExpired(since: start, at: now) { isBiometricLocked = true }
        SATLog.debug("app_lock stage=foreground policy_seconds=\(policy.rawValue) locked=\(isBiometricLocked)")
    }

    @MainActor
    func appLockSettingsChanged(enabled: Bool) {
        appLockDefaults.set(enabled, forKey: AppConfig.biometricLockDefaultsKey)
        if !enabled { isBiometricLocked = false; appLockBackgroundedAt = nil; biometricUnlockAttempt = nil }
    }

    @MainActor
    func beginBiometricUnlock() -> UUID? {
        guard isBiometricLocked, let cpToken, !usePreviewData else { return nil }
        let id = UUID(); biometricUnlockAttempt = (id, cpToken); return id
    }

    @MainActor
    func cancelBiometricUnlock(_ id: UUID) {
        if biometricUnlockAttempt?.id == id { biometricUnlockAttempt = nil }
    }

    @MainActor
    @discardableResult func completeBiometricUnlock(_ id: UUID) -> Bool {
        guard isBiometricLocked, biometricUnlockAttempt?.id == id,
              biometricUnlockAttempt?.account == cpToken else { return false }
        biometricUnlockAttempt = nil
        isBiometricLocked = false
        appLockBackgroundedAt = nil
        return true
    }

    @MainActor
    func beginSessionRestore(token: String?) {
        phase = .loading; lastError = nil; usePreviewData = false
        if cpToken != token {
            cpUser = nil; workspaces = []; activeWorkspace = nil; tenantBaseURL = nil
            tenantToken = nil; tenantRefreshToken = nil; isShowingCachedWorkspace = false
        }
        hasFreshControlPlaneMembership = false
        cpToken = token; isBiometricLocked = false
        if token == nil { phase = .signedOut }
        else { lockIfEligibleAfterRestore() }
    }

    @MainActor
    func lockIfEligibleAfterRestore() {
        // Establish the cold-start gate before any async account/reconnect work.
        appLockBackgroundedAt = nil; biometricUnlockAttempt = nil
        guard cpToken != nil, !usePreviewData, SATBiometricLock.isEnabled(in: appLockDefaults) else { return }
        isBiometricLocked = true
        SATLog.debug("app_lock stage=cold_restore locked=true")
    }

    @MainActor
    func reloadWorkspaces() async throws {
        guard let cpToken else { return }
        let api = ControlPlaneAPI(token: cpToken, urlSession: controlPlaneURLSession)
        let state = try await api.fetchWorkspaces()
        guard self.cpToken == cpToken, !Task.isCancelled else { throw CancellationError() }
        workspaces = state.workspaces ?? []
        if workspaces.isEmpty, let one = state.workspace {
            workspaces = [one]
        }
        hasFreshControlPlaneMembership = cpUser != nil
    }

    @MainActor
    func connectWorkspace(_ workspace: WorkspaceRecord) async throws {
        guard !usePreviewData else { return }
        guard let cpToken else { throw APIError.http(status: 401, message: "Not signed in", code: nil) }

        if workspace.status != "active" {
            throw APIError.http(status: 409, message: "Workspace is not active yet.", code: APIErrorCode.workspaceNotReady.rawValue)
        }

        lastError = nil
        let attempt = UUID()
        workspaceOpenAttempt = attempt
        let generation = tenantSessionGeneration
        workspaceOpeningStatus = "Opening your workspace…"
        let openingBegan = ContinuousClock.now
        defer { if workspaceOpenAttempt == attempt { workspaceOpeningStatus = nil } }
        func checkCurrent() throws {
            try Task.checkCancellation()
            guard self.cpToken == cpToken, self.tenantSessionGeneration == generation,
                  self.workspaceOpenAttempt == attempt, !self.usePreviewData else { throw CancellationError() }
        }
        let cp = ControlPlaneAPI(token: cpToken, urlSession: controlPlaneURLSession)
        let launch = try await cp.issueTenantLaunchToken(workspaceId: workspace.id, diagnosticID: attempt.uuidString, timeout: 15)
        try checkCurrent()
        guard let tenantURL = URL(string: launch.tenantBaseUrl) else {
            throw APIError.invalidURL
        }

        let remaining = 60 - SATAgentProfileDiagnostics.elapsed(since: openingBegan)
        guard remaining > 0 else { throw SATWorkspaceWakeError.timedOut }
        let policy = SATWorkspaceWakePolicy(maximumDuration: min(remaining, Double(max(1, launch.expiresInSeconds - 5))))
        let exchange = try await TenantAPI.exchangeSSO(baseURL: tenantURL, ssoToken: launch.ssoToken,
            urlSession: tenantURLSession, wakePolicy: policy, beforeAttempt: checkCurrent, onWaiting: { _ in
                if self.workspaceOpenAttempt == attempt { self.workspaceOpeningStatus = "Starting your workspace…" }
            })
        try checkCurrent()
        guard exchange.user.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == cpUser?.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            throw APIError.http(status: 403, message: "Please sign in to this workspace again.", code: "TENANT_PRINCIPAL_MISMATCH")
        }
        try applyTenantCredentials(
            workspace: workspace,
            tenantURL: tenantURL,
            accessToken: exchange.accessToken,
            refreshToken: exchange.refreshToken
        )
        phase = .active
        clearBanner()
        await refreshNotificationCount()
        await SATPushNotifications.syncRegisteredDevice(with: self)
    }

    @MainActor
    func cancelWorkspaceOpening() {
        workspaceOpenAttempt = UUID()
        workspaceOpeningStatus = nil
    }

    @MainActor
    func refreshNotificationCount() async {
        guard phase == .active, !usePreviewData else { return }
        guard let api = makeTenantAPI() else { return }
        do {
            let notifications = try await api.fetchNotifications()
            unreadNotificationCount = notifications.filter(\.isUnread).count
        } catch {
            SATLog.error("Failed to refresh notification count: \(error.localizedDescription)")
        }
    }

    private enum TenantRestoreOutcome { case validated, needsConnection, denied, superseded }

    @MainActor
    private func denyWorkspaceRestore(_ workspace: WorkspaceRecord) -> TenantRestoreOutcome {
        let knownOrigin = loadTenantCredentials(workspace.id).flatMap { URL(string: $0.tenantBaseURL) }
            ?? (activeWorkspace?.id == workspace.id ? tenantBaseURL : nil)
        if let token = cpToken, let origin = knownOrigin,
           let scope = workspaceCache.scope(token: token, workspaceID: workspace.id, origin: origin) {
            workspaceCache.reject("/api/chat/sessions", scope: scope)
            workspaceCache.removeEntry(token: token)
        }
        clearTenantCredentials(workspace.id)
        tenantSessionGeneration = UUID()
        tenantToken = nil; tenantRefreshToken = nil; tenantBaseURL = nil; activeWorkspace = nil
        isShowingCachedWorkspace = false; phase = .pickingWorkspace
        lastError = "Please sign in to this workspace again."
        return .denied
    }

    @MainActor
    private func restoreTenantSession(workspace: WorkspaceRecord) async -> TenantRestoreOutcome {
        guard !Task.isCancelled else { return .superseded }
        guard hasFreshControlPlaneMembership, let email = cpUser?.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let creds = loadTenantCredentials(workspace.id), creds.ownerEmail == email,
              let tenantURL = URL(string: creds.tenantBaseURL),
              tenantURL.host != nil
        else { return .needsConnection }

        SATAgentIdentityDirectory.shared.activate(scope: SATAgentProfileDiagnostics.scope(tenantURL))
        activeWorkspace = workspace
        tenantBaseURL = tenantURL
        tenantToken = creds.accessToken
        tenantRefreshToken = creds.refreshToken
        guard let context = tenantRefreshContext else { return .needsConnection }

        let api = TenantAPI(baseURL: tenantURL, accessToken: creds.accessToken, urlSession: tenantURLSession)
        let request = UUID().uuidString
        let scope = SATAgentProfileDiagnostics.scope(tenantURL)
        let began = ContinuousClock.now
        await SATAgentProfileDiagnostics.shared.record(stage: "workspace_restore.validation", outcome: "start", request: request, scope: scope)
        do {
            try await api.validateSession(expectedEmail: email, expectedTenantID: workspace.tenantId)
            await SATAgentProfileDiagnostics.shared.record(stage: "workspace_restore.validation", outcome: "success", request: request, scope: scope,
                elapsed: SATAgentProfileDiagnostics.elapsed(since: began))
            guard matchesTenantSession(context), !Task.isCancelled else { return .superseded }
            saveAuthorizedWorkspaceEntry()
            return .validated
        } catch {
            await SATAgentProfileDiagnostics.shared.record(stage: "workspace_restore.validation", outcome: "failure", request: request, scope: scope,
                elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            guard matchesTenantSession(context), !Task.isCancelled, !(error is CancellationError),
                  (error as? URLError)?.code != .cancelled else { return .superseded }
            if (error as? APIError)?.statusCode == 403 { return denyWorkspaceRestore(workspace) }
            // This is an intermediate restore attempt. The caller's bounded
            // reconnect owns final error presentation if recovery cannot open.
            if (error as? APIError)?.statusCode == 401,
               let refreshed = await refreshTenantAccessToken(silent: true) {
                do {
                    try await TenantAPI(baseURL: tenantURL, accessToken: refreshed, urlSession: tenantURLSession)
                        .validateSession(expectedEmail: email, expectedTenantID: workspace.tenantId)
                    guard matchesTenantSession(context), !Task.isCancelled else { return .superseded }
                    saveAuthorizedWorkspaceEntry()
                    return .validated
                } catch {
                    guard matchesTenantSession(context), !Task.isCancelled, !(error is CancellationError),
                          (error as? URLError)?.code != .cancelled else { return .superseded }
                    if let status = (error as? APIError)?.statusCode, status == 401 || status == 403 {
                        return denyWorkspaceRestore(workspace)
                    }
                    return .needsConnection
                }
            }
            guard matchesTenantSession(context), !Task.isCancelled else { return .superseded }
            return .needsConnection
        }
    }

    @MainActor
    func refreshTenantAccessToken(silent: Bool) async -> String? {
        guard !isShowingCachedWorkspace || hasFreshControlPlaneMembership else { return nil }
        guard let context = tenantRefreshContext else { return nil }
        return await refreshTenantAccessToken(context: context, silent: silent)
    }

    @MainActor
    private func refreshTenantAccessToken(context: TenantRefreshContext, silent: Bool) async -> String? {
        do { return try await refreshTenantAccessTokenChecked(context: context) }
        catch {
            if matchesTenantSession(context), !silent { showBanner(UserFacingError.message(for: error), isError: true) }
            return nil
        }
    }

    /// One refresh rotation per account/workspace. Concurrent consumers share its result.
    @MainActor
    private func refreshTenantAccessTokenChecked(context: TenantRefreshContext) async throws -> String {
        guard matchesTenantSession(context) else { throw SATTalkError.ownershipChanged }
        if storedTenantRefreshToken != context.refreshToken {
            guard let token = storedTenantToken else { throw SATTalkError.ownershipChanged }
            return token
        }
        if let flight = tenantRefreshFlight, matchesTenantSession(flight.context),
           flight.context.refreshToken == context.refreshToken {
            let token = try await flight.task.value
            guard matchesTenantSession(context) else { throw SATTalkError.ownershipChanged }
            return token
        }
        let id = UUID()
        let task = Task { @MainActor [weak self] () throws -> String in
            guard let self, self.matchesTenantSession(context) else { throw SATTalkError.ownershipChanged }
            let response = try await TenantAPI.refresh(baseURL: context.baseURL, refreshToken: context.refreshToken,
                                                       urlSession: self.tenantURLSession)
            guard self.matchesTenantSession(context), self.storedTenantRefreshToken == context.refreshToken else {
                throw SATTalkError.ownershipChanged
            }
            if let email = self.cpUser?.email,
               response.user.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != email.lowercased() {
                throw APIError.http(status: 403, message: "Please sign in again.", code: "TENANT_PRINCIPAL_MISMATCH")
            }
            self.tenantToken = response.accessToken
            self.tenantRefreshToken = response.refreshToken
            try? self.persistTenantCredentials(TenantCredentials(workspaceId: context.workspaceId,
                tenantBaseURL: context.baseURL.absoluteString, accessToken: response.accessToken,
                refreshToken: response.refreshToken, ownerEmail: self.cpUser?.email))
            return response.accessToken
        }
        tenantRefreshFlight = (id, context, task)
        defer { if tenantRefreshFlight?.id == id { tenantRefreshFlight = nil } }
        let token = try await task.value
        guard matchesTenantSession(context) else { throw SATTalkError.ownershipChanged }
        return token
    }

    @MainActor
    private func applyTenantCredentials(workspace: WorkspaceRecord, tenantURL: URL, accessToken: String, refreshToken: String) throws {
        try persistTenantCredentials(
            TenantCredentials(
                workspaceId: workspace.id,
                tenantBaseURL: tenantURL.absoluteString,
                accessToken: accessToken,
                refreshToken: refreshToken,
                ownerEmail: cpUser?.email
            )
        )
        SATAgentIdentityDirectory.shared.activate(scope: SATAgentProfileDiagnostics.scope(tenantURL))
        tenantBaseURL = tenantURL
        tenantToken = accessToken
        tenantRefreshToken = refreshToken
        activeWorkspace = workspace
        saveAuthorizedWorkspaceEntry()
        UserDefaults.standard.set(workspace.displayName, forKey: SATAppNavigation.workspaceDisplayNameKey)
    }

    @MainActor
    func signOut() async {
        cancelWorkspaceOpening()
        biometricUnlockAttempt = nil
        tenantSessionGeneration = UUID()
        await SATPushNotifications.revokeRegisteredDevice(using: self)
        if let base = tenantBaseURL, let refresh = tenantRefreshToken, !usePreviewData {
            await TenantAPI.logout(baseURL: base, refreshToken: refresh)
        }
        if let ws = activeWorkspace {
            TenantCredentialStore.clear(workspaceId: ws.id)
        }
        TenantCredentialStore.clearAll()
        clearControlPlaneSession()
        await SATImaginePreviewCache.shared.invalidate().value
        workspaces = []
        isBiometricLocked = false
        phase = .signedOut
        clearBanner()
    }

    private func clearControlPlaneSession() {
        if let cpToken { workspaceCache.invalidate(token: cpToken) }
        isShowingCachedWorkspace = false
        appLockBackgroundedAt = nil; biometricUnlockAttempt = nil; isBiometricLocked = false
        SATImaginePreviewCache.shared.invalidate()
        tenantSessionGeneration = UUID()
        SATAgentIdentityDirectory.shared.activate(scope: nil)
        #if targetEnvironment(macCatalyst) && SAT_LOCAL_MAC
        SessionCredentialStore.clearAll()
        #else
        SessionCredentialStore.delete(key: "cp-token", service: cpKeychainService)
        #endif
        cpToken = nil
        cpUser = nil
        tenantToken = nil
        tenantRefreshToken = nil
        tenantBaseURL = nil
        activeWorkspace = nil
        usePreviewData = false
        UserDefaults.standard.removeObject(forKey: AppConfig.Keys.selectedWorkspaceId)
        UserDefaults.standard.removeObject(forKey: SATAppNavigation.workspaceDisplayNameKey)
    }

    /// A call can refresh only the account/workspace that created it.
    var tenantSessionIdentity: UUID { tenantSessionGeneration }

    var voiceSessionIdentity: UUID { tenantSessionIdentity }

    @MainActor
    func retainTalkCaptions(_ call: SATTalkSessionController, identity: UUID?) {
        guard identity == tenantSessionGeneration else { return }
        talkRecoveries = talkRecoveries.filter { $0.value.identity == tenantSessionGeneration }
        if call.savingCount > 0 || call.hasSaveWarning { talkRecoveries[call.chatSessionID] = (tenantSessionGeneration, call) }
        else { talkRecoveries.removeValue(forKey: call.chatSessionID) }
    }

    @MainActor
    func recoverTalkCaptions(chatSessionID: String) -> SATTalkSessionController? {
        talkRecoveries = talkRecoveries.filter { $0.value.identity == tenantSessionGeneration }
        guard let recovery = talkRecoveries[chatSessionID], recovery.identity == tenantSessionGeneration else { return nil }
        guard recovery.call.savingCount > 0 || recovery.call.hasSaveWarning else {
            talkRecoveries.removeValue(forKey: chatSessionID); return nil
        }
        return recovery.call
    }

    func makeTalkAuthorization() -> SATTalkAuthorization? {
        guard let baseURL = tenantBaseURL, let token = tenantToken else { return nil }
        if usePreviewData {
            let generation = tenantSessionGeneration
            return SATTalkAuthorization(baseURL: baseURL, bearerToken: token,
                isCurrent: { [weak self] in self?.usePreviewData == true && self?.tenantSessionGeneration == generation },
                refresh: { nil })
        }
        guard !isShowingCachedWorkspace, let captured = tenantRefreshContext else { return nil }
        return SATTalkAuthorization(baseURL: baseURL, bearerToken: token,
            isCurrent: { [weak self] in self?.matchesTenantSession(captured) == true },
            refresh: { [weak self] in
                guard let self, self.matchesTenantSession(captured), let current = self.tenantRefreshContext else { return nil }
                let token = try await self.refreshTenantAccessTokenChecked(context: current)
                guard self.matchesTenantSession(captured) else { throw SATTalkError.ownershipChanged }
                return token
            }, prepare: { [weak self] callID in
                guard let self, self.matchesTenantSession(captured), let token = self.tenantToken else {
                    throw SATTalkError.ownershipChanged
                }
                let scope = SATTalkDiagnostics.scope("\(captured.baseURL.host ?? "")/voice-auth")
                let started = ContinuousClock.now
                await SATTalkDiagnostics.shared.record(call: callID, scope: scope, stage: .sessionValidation, outcome: .started)
                do {
                    // Read-only validation avoids spending/rotating a refresh token on every call.
                    try await TenantAPI(baseURL: captured.baseURL, accessToken: token,
                                        urlSession: self.tenantURLSession).validateSession()
                    guard self.matchesTenantSession(captured) else { throw SATTalkError.ownershipChanged }
                    await SATTalkDiagnostics.shared.record(call: callID, scope: scope, stage: .sessionValidation,
                        outcome: .completed, elapsed: started.duration(to: .now))
                    return token
                } catch {
                    await SATTalkDiagnostics.shared.record(call: callID, scope: scope, stage: .sessionValidation,
                        outcome: .failed, elapsed: started.duration(to: .now), code: SATAgentProfileDiagnostics.errorCode(error))
                    guard (error as? APIError)?.statusCode == 401 else { throw error }
                    guard self.matchesTenantSession(captured), let current = self.tenantRefreshContext else {
                        throw SATTalkError.ownershipChanged
                    }
                    let refreshStarted = ContinuousClock.now
                    await SATTalkDiagnostics.shared.record(call: callID, scope: scope, stage: .tokenRefresh, outcome: .started)
                    do {
                        let refreshed = try await self.refreshTenantAccessTokenChecked(context: current)
                        guard self.matchesTenantSession(captured) else { throw SATTalkError.ownershipChanged }
                        await SATTalkDiagnostics.shared.record(call: callID, scope: scope, stage: .tokenRefresh,
                            outcome: .completed, elapsed: refreshStarted.duration(to: .now))
                        return refreshed
                    } catch {
                        await SATTalkDiagnostics.shared.record(call: callID, scope: scope, stage: .tokenRefresh,
                            outcome: .failed, elapsed: refreshStarted.duration(to: .now), code: SATAgentProfileDiagnostics.errorCode(error))
                        throw error
                    }
                }
            })
    }

    func makeTenantAPI() -> TenantAPI? {
        guard let tenantBaseURL, !usePreviewData else { return nil }
        guard let tenantToken = tenantToken ?? (isShowingCachedWorkspace ? "" : nil) else { return nil }
        SATAgentIdentityDirectory.shared.activate(scope: SATAgentProfileDiagnostics.scope(tenantBaseURL))
        let context = tenantRefreshContext
        let cacheAccess: SATAuthorizedCacheAccess?
        if let token = cpToken, let workspaceID = activeWorkspace?.id,
           let scope = workspaceCache.scope(token: token, workspaceID: workspaceID, origin: tenantBaseURL) {
            cacheAccess = SATAuthorizedCacheAccess(cache: workspaceCache, scope: scope,
                isCurrent: { [weak self] in
                    guard let self, let context else { return false }
                    return self.cpToken == token && self.matchesTenantSession(context)
                }, canUseNetwork: { [weak self] in self?.isShowingCachedWorkspace == false })
        } else { cacheAccess = nil }
        return TenantAPI(baseURL: tenantBaseURL, accessToken: tenantToken, refreshBearer: { @MainActor [weak self] in
            guard let self, let context, self.matchesTenantSession(context) else { throw CancellationError() }
            return try await self.refreshTenantAccessTokenChecked(context: context)
        }, urlSession: tenantURLSession, authorizedCache: cacheAccess)
    }

    @MainActor
    func storeControlPlaneToken(_ token: String) throws {
        try SessionCredentialStore.save(key: "cp-token", value: token, service: cpKeychainService)
        cpToken = token
    }

    @MainActor
    func showBanner(_ message: String, isError: Bool) {
        bannerMessage = message
        bannerIsError = isError
    }

    @MainActor
    func clearBanner() {
        bannerMessage = nil
        bannerIsError = false
    }

    // MARK: - Preview / demo

    @MainActor
    func enterPreviewMode() {
        SATAgentIdentityDirectory.shared.activate(scope: "preview")
        SATAgentIdentityDirectory.shared.ingest(PreviewData.agents)
        usePreviewData = true
        cpUser = SATUser(email: "you@company.com", name: "You", picture: nil)
        workspaces = [
            WorkspaceRecord(id: "demo", tenantId: "demo", workspaceName: "Demo Workspace", status: "active", customDomainUrl: nil, cloudRunUrl: nil),
        ]
        activeWorkspace = workspaces[0]
        tenantBaseURL = URL(string: "https://example.com")!
        tenantToken = "preview"
        tenantRefreshToken = nil
        phase = .active
        clearBanner()
    }
}
