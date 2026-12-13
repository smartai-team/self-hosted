import SwiftUI

enum ContextTab: String, CaseIterable, Identifiable {
    case connectors, capabilities, sharedPrompt, files, drive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .connectors: "Connectors"
        case .capabilities: "Capabilities"
        case .sharedPrompt: "Shared Prompt"
        case .files: "Files"
        case .drive: "Drive"
        }
    }

    var icon: String {
        switch self {
        case .connectors: "link"
        case .capabilities: "cpu"
        case .sharedPrompt: "doc.text"
        case .files: "folder"
        case .drive: "externaldrive"
        }
    }

    var webQueryValue: String {
        switch self {
        case .connectors: "connectors"
        case .capabilities: "capabilities"
        case .sharedPrompt: "shared_prompt"
        case .files: "files"
        case .drive: "drive"
        }
    }

    static var segmentOptions: [SATSegmentOption<ContextTab>] {
        allCases.map { SATSegmentOption($0, title: $0.title, systemImage: $0.icon) }
    }
}

struct ContextHubView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var tab: ContextTab = .connectors
    @State private var loading = true
    @State private var error: String?
    @State private var coreLoadWarning: String?
    @State private var infrastructure: WorkspaceInfrastructureState?
    @State private var mobileConnectors: [MobileConnectorItem] = []

    var body: some View {
        ZStack {
            SATBackground()
            VStack(spacing: 0) {
                header
                SATPillTabStrip(options: ContextTab.segmentOptions, selection: $tab)
                    .padding(.bottom, 8)

                Group {
                    if loading {
                        SATShimmerStack(rows: 4).padding(.top, 8)
                    } else if let error {
                        SATEmptyState(
                            icon: "point.3.connected.trianglepath.dotted",
                            title: "Context unavailable",
                            message: error,
                            actionTitle: "Retry",
                            action: { Task { await loadCore() } }
                        )
                    } else {
                        VStack(spacing: 0) {
                            if let coreLoadWarning {
                                coreLoadWarningBanner(coreLoadWarning)
                            }
                            tabContent
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(SATMotion.spring(reduceMotion: reduceMotion), value: tab)
            }
        }
        .navigationTitle("Context")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadCore() }
        .refreshable { await loadCore() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Context")
                .font(.satTitle2)
                .foregroundStyle(theme.palette.text)
            Text("Capabilities, connectors, shared prompts, files, and Drive context that power every agent.")
                .font(.satSubheadline)
                .foregroundStyle(theme.palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .connectors:
            ContextConnectorsPanel(
                connectors: mobileConnectors,
                onReload: { await loadCore() },
                onOpenWeb: { openOnWeb(.connectors) }
            )
        case .capabilities:
            ContextCapabilitiesPanel(
                infrastructure: infrastructure,
                onOpenDestination: openCapabilityDestination,
                onOpenWeb: { openOnWeb(.capabilities) }
            )
        case .sharedPrompt:
            ContextSharedPromptPanel(onOpenWeb: { openOnWeb(.sharedPrompt) })
        case .files:
            ContextFilesPanel(onOpenWeb: { openOnWeb(.files) })
        case .drive:
            ContextDrivePanel(onOpenWeb: { openOnWeb(.drive) })
        }
    }

    @MainActor
    private func loadCore() async {
        loading = true
        error = nil
        coreLoadWarning = nil
        defer { loading = false }

        if session.usePreviewData {
            infrastructure = ContextPreviewData.infrastructure
            mobileConnectors = ContextPreviewData.mobileConnectors
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        var warnings: [String] = []

        // Sequential awaits — parallel `async let` decodes off MainActor and breaks
        // MainActor-isolated Decodable under SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor.
        do {
            infrastructure = try await api.fetchWorkspaceInfrastructure()
        } catch {
            warnings.append("Capabilities: \(UserFacingError.message(for: error))")
        }

        do {
            mobileConnectors = try await api.fetchMobileConnectors()
        } catch {
            warnings.append("Connectors: \(UserFacingError.message(for: error))")
        }

        if !warnings.isEmpty {
            coreLoadWarning = warnings.joined(separator: " ")
        }
    }

    private func coreLoadWarningBanner(_ message: String) -> some View {
        SATCard(padding: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(theme.palette.primaryStrong)
                Text(message)
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Retry") {
                    Task { await loadCore() }
                }
                .font(.satCaption.weight(.semibold))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func openOnWeb(_ tab: ContextTab) {
        guard let base = session.tenantBaseURL else { return }
        var components = URLComponents(url: base.appendingPathComponent("context"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "tab", value: tab.webQueryValue)]
        if let url = components?.url {
            UIApplication.shared.open(url)
        }
    }

    private func openCapabilityDestination(_ capabilityId: String) {
        switch capabilityId {
        case "public_web":
            dismiss()
            SATAppNavigation.setPending(route: .artifacts)
            NotificationCenter.default.post(
                name: .satSwitchMainTab,
                object: nil,
                userInfo: [SATAppNavigation.tabKey: SATAppRoute.artifacts.rawValue]
            )
        case "browser":
            dismiss()
            SATAppNavigation.setPending(route: .chat)
            NotificationCenter.default.post(
                name: .satSwitchMainTab,
                object: nil,
                userInfo: [SATAppNavigation.tabKey: SATAppRoute.chat.rawValue]
            )
        default:
            openOnWeb(.capabilities)
        }
    }
}

// MARK: - Connectors

private struct ContextConnectorsPanel: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let connectors: [MobileConnectorItem]
    let onReload: () async -> Void
    let onOpenWeb: () -> Void

    @State private var selected: MobileConnectorItem?
    @State private var toast: String?

    private var connectedCount: Int {
        connectors.filter { $0.connected == true }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryCard

                if connectors.isEmpty {
                    SATEmptyState(
                        icon: "link",
                        title: "No connectors in registry",
                        message: "Connect apps to give agents Gmail, Slack, GitHub, and more."
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(sortedConnectors.enumerated()), id: \.element.id) { index, connector in
                            Button {
                                SATHaptics.light()
                                selected = connector
                            } label: {
                                connectorCard(connector)
                            }
                            .buttonStyle(SATPressStyle())
                            .satStaggeredAppear(index: min(index, 8))
                        }
                    }
                }

                ContextWebCTA(
                    title: "Advanced connector setup",
                    message: "Multi-instance credentials, API keys, and sharing rules are still on the web.",
                    actionTitle: "Open Connectors",
                    action: onOpenWeb
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: theme.palette.shadowSoft, radius: 12, y: 6)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(SATMotion.spring(reduceMotion: reduceMotion), value: toast)
        .sheet(item: $selected) { connector in
            ConnectorConnectSheet(
                connector: connector,
                onFinished: { message in
                    selected = nil
                    toast = message
                    Task {
                        try? await Task.sleep(for: .seconds(2.4))
                        await MainActor.run { toast = nil }
                    }
                    Task { await onReload() }
                }
            )
            .satModalEnvironments(session: session, theme: theme)
        }
    }

    private var sortedConnectors: [MobileConnectorItem] {
        connectors.sorted { lhs, rhs in
            let lConnected = lhs.connected == true
            let rConnected = rhs.connected == true
            if lConnected != rConnected { return lConnected && !rConnected }
            let lSupported = lhs.supportsInAppOAuth || lhs.supportsInAppManualSetup
            let rSupported = rhs.supportsInAppOAuth || rhs.supportsInAppManualSetup
            if lSupported != rSupported { return lSupported && !rSupported }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private var summaryCard: some View {
        let p = theme.palette
        return SATCard {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(p.primarySoft.opacity(0.7))
                        .frame(width: 52, height: 52)
                    Image(systemName: "link.circle.fill")
                        .font(.title2)
                        .foregroundStyle(p.primaryStrong)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(connectedCount) of \(connectors.count) connected")
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                    Text("Tap a connector to sign in or add API credentials on device.")
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func connectorCard(_ connector: MobileConnectorItem) -> some View {
        let p = theme.palette
        let connected = connector.connected == true
        let actionCount = connector.actionCount ?? 0
        return SATCard(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill((connected ? p.success : p.surfaceMuted).opacity(connected ? 0.16 : 0.55))
                        .frame(width: 44, height: 44)
                    Text(String(connector.title.prefix(1)).uppercased())
                        .font(.satSubheadline.weight(.black))
                        .foregroundStyle(connected ? p.success : p.textMuted)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(connector.title)
                            .font(.satSubheadline.weight(.semibold))
                            .foregroundStyle(p.text)
                        Spacer(minLength: 8)
                        SATLabelPill(
                            text: connected ? "Connected" : statusLabel(connector),
                            tone: connected ? .success : .neutral
                        )
                    }
                    HStack(spacing: 8) {
                        SATLabelPill(
                            text: SATCapabilityPresentation.connectorAuthLabel(connector.authKind),
                            tone: .neutral
                        )
                        if actionCount > 0 {
                            Text("\(actionCount) actions")
                                .font(.satCaption2)
                                .foregroundStyle(p.textMuted)
                        }
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.textMuted)
            }
        }
    }

    private func statusLabel(_ connector: MobileConnectorItem) -> String {
        if connector.connected == true { return "Connected" }
        if connector.supportsInAppOAuth { return "Tap to connect" }
        if connector.supportsInAppManualSetup { return "Add API key" }
        return "Web setup"
    }
}

private enum ConnectorValidationOutcome {
    case passed(String)
    case unavailable
    case failed(String)
}

private struct ConnectorConnectSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let connector: MobileConnectorItem
    let onFinished: (String) -> Void

    @State private var working = false
    @State private var error: String?
    @State private var fieldValues: [String: String] = [:]
    @State private var testingConnection = false
    @State private var testResult: MobileConnectorTestResponse?

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        SATCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(connector.title)
                                        .font(.satTitle3)
                                        .foregroundStyle(p.text)
                                    Spacer(minLength: 0)
                                    SATLabelPill(
                                        text: connector.connected == true ? "Connected" : "Not connected",
                                        tone: connector.connected == true ? .success : .neutral
                                    )
                                }
                                Text("Connect \(connector.title) so agents can use its actions in this workspace.")
                                    .font(.satSubheadline)
                                    .foregroundStyle(p.textMuted)
                                if let count = connector.actionCount, count > 0 {
                                    Text("\(count) agent actions available after connection.")
                                        .font(.satCaption)
                                        .foregroundStyle(p.textMuted)
                                }
                            }
                        }

                        if let error {
                            Text(error)
                                .font(.satCaption)
                                .foregroundStyle(p.danger)
                                .padding(.horizontal, 4)
                        }

                        if let testResult {
                            testStatusCard(testResult)
                        }

                        if connector.connected == true {
                            testButton
                        }

                        if connector.supportsInAppOAuth {
                            if connector.providerReady == false {
                                SATCard(padding: 14) {
                                    Text("OAuth credentials may still need to be enabled on this workspace. Try Connect below; if it fails, use advanced setup.")
                                        .font(.satCaption)
                                        .foregroundStyle(p.textMuted)
                                }
                            }
                            SATButton(
                                title: connector.connected == true ? "Reconnect" : "Connect",
                                systemImage: "link",
                                kind: .primary,
                                isLoading: working,
                                disabled: working || testingConnection
                            ) {
                                Task { await connect() }
                            }
                            SATButton(title: "Advanced setup", systemImage: "slider.horizontal.3", kind: .secondary) {
                                openOnWeb()
                            }
                        } else if connector.supportsInAppManualSetup {
                            manualSetupFields
                            SATButton(
                                title: connector.connected == true ? "Update Credentials" : "Save Credentials",
                                systemImage: "key.fill",
                                kind: .primary,
                                isLoading: working,
                                disabled: working || testingConnection || !manualFieldsReady
                            ) {
                                Task { await saveManualSetup() }
                            }
                            SATButton(title: "Advanced setup", systemImage: "slider.horizontal.3", kind: .secondary) {
                                openOnWeb()
                            }
                        } else {
                            SATCard(padding: 14) {
                                Text("This connector has advanced setup that is still managed in Mission Control on the web.")
                                    .font(.satCaption)
                                    .foregroundStyle(p.textMuted)
                            }
                            SATButton(title: "Open advanced setup", systemImage: "slider.horizontal.3", kind: .secondary) {
                                openOnWeb()
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var testButton: some View {
        SATButton(
            title: "Test Connection",
            systemImage: "checkmark.seal.fill",
            kind: .secondary,
            isLoading: testingConnection,
            disabled: working || testingConnection
        ) {
            Task { await testExistingConnection() }
        }
    }

    private var manualFieldsReady: Bool {
        (connector.setupFields ?? []).allSatisfy { field in
            field.required != true || String(fieldValues[field.secretId] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
    }

    private var manualSetupFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            SATCard(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add credentials")
                        .font(.satHeadline)
                        .foregroundStyle(theme.palette.text)
                    Text("Credentials are saved to this workspace as your private connector connection. Secret values are never shown again after saving.")
                        .font(.satCaption)
                        .foregroundStyle(theme.palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ForEach(connector.setupFields ?? []) { field in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 4) {
                        Text(field.label)
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(theme.palette.text)
                        if field.required == true {
                            Text("Required")
                                .font(.satCaption2.weight(.bold))
                                .foregroundStyle(theme.palette.primaryStrong)
                        }
                    }
                    if field.isSecret == true {
                        SecureField(field.placeholder ?? "Paste credential", text: binding(for: field.secretId))
                            .font(.satSubheadline)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(theme.palette.surface.opacity(0.92))
                            )
                    } else {
                        TextField(field.placeholder ?? "Enter value", text: binding(for: field.secretId))
                            .font(.satSubheadline)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(field.secretId.localizedCaseInsensitiveContains("EMAIL") ? .emailAddress : .default)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(theme.palette.surface.opacity(0.92))
                            )
                    }
                }
            }
        }
    }

    private func testStatusCard(_ result: MobileConnectorTestResponse) -> some View {
        let connected = result.connected == true
        return SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SATLabelPill(
                        text: connected ? "Test passed" : "Needs attention",
                        tone: connected ? .success : .danger
                    )
                    Spacer(minLength: 0)
                }
                Text(result.message ?? (connected ? "Connection test passed." : "Connection test failed."))
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let details = result.details, !details.isEmpty {
                    Text(details.prefix(2).joined(separator: " "))
                        .font(.satCaption2)
                        .foregroundStyle(theme.palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func binding(for secretId: String) -> Binding<String> {
        Binding(
            get: { fieldValues[secretId] ?? "" },
            set: { fieldValues[secretId] = $0 }
        )
    }

    @MainActor
    private func connect() async {
        working = true
        error = nil
        defer { working = false }

        let outcome = await SATConnectorOAuthService.connect(
            connectorId: connector.id,
            session: session
        )

        switch outcome {
        case .success(let connectorId, _):
            let validation = await validateConnection()
            switch validation {
            case .passed(let message):
                SATHaptics.success()
                dismiss()
                onFinished("\(connector.title) connected. \(message)")
            case .unavailable:
                SATHaptics.success()
                dismiss()
                onFinished("\(connector.title) connected")
            case .failed(let message):
                error = "\(connector.title) connected, but the test failed: \(message)"
                return
            }
            NotificationCenter.default.post(
                name: .satConnectorOAuthFinished,
                object: nil,
                userInfo: ["connectorId": connectorId]
            )
        case .cancelled:
            break
        case .failed(let message):
            error = message
        }
    }

    @MainActor
    private func saveManualSetup() async {
        working = true
        error = nil
        defer { working = false }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        let values = fieldValues.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        do {
            let resp = try await api.saveMobileConnectorManualSetup(connectorId: connector.id, values: values)
            guard resp.ok else {
                error = resp.error ?? "Could not save connector credentials"
                return
            }
            let validation = await validateConnection()
            switch validation {
            case .passed(let message):
                SATHaptics.success()
                dismiss()
                onFinished("\(connector.title) credentials saved. \(message)")
            case .unavailable:
                SATHaptics.success()
                dismiss()
                onFinished("\(connector.title) credentials saved")
            case .failed(let message):
                error = "Credentials were saved, but the test failed: \(message)"
            }
        } catch let caught {
            error = UserFacingError.message(for: caught)
        }
    }

    @MainActor
    private func testExistingConnection() async {
        testingConnection = true
        error = nil
        defer { testingConnection = false }

        let validation = await validateConnection()
        switch validation {
        case .passed:
            SATHaptics.success()
        case .unavailable:
            error = "Connection testing is not available for this connector yet."
        case .failed(let message):
            error = message
        }
    }

    @MainActor
    private func validateConnection() async -> ConnectorValidationOutcome {
        guard let api = session.makeTenantAPI() else {
            return .failed("Workspace not connected")
        }

        do {
            let resp = try await api.testMobileConnectorConnection(connectorId: connector.id)
            testResult = resp
            guard resp.ok else {
                return .failed(resp.error ?? "Connection test failed.")
            }
            if resp.connected == true {
                return .passed(resp.message ?? "Connection test passed.")
            }
            return .failed(resp.message ?? "Connection test failed.")
        } catch let api as APIError {
            if case .http(let status, _, _) = api, status == 404 {
                return .unavailable
            }
            return .failed(UserFacingError.message(for: api))
        } catch {
            return .failed(UserFacingError.message(for: error))
        }
    }

    private func openOnWeb() {
        guard let base = session.tenantBaseURL else { return }
        var components = URLComponents(url: base.appendingPathComponent("context"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "tab", value: "connectors"),
            URLQueryItem(name: "connector", value: connector.id),
        ]
        if let url = components?.url {
            UIApplication.shared.open(url)
        }
    }
}


// MARK: - Capabilities

private struct ContextCapabilitiesPanel: View {
    @Environment(\.satTheme) private var theme
    let infrastructure: WorkspaceInfrastructureState?
    let onOpenDestination: (String) -> Void
    let onOpenWeb: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let headline = infrastructure?.headline {
                    Text(headline)
                        .font(.satHeadline)
                        .foregroundStyle(theme.palette.text)
                }
                if let sub = infrastructure?.subheadline {
                    Text(sub)
                        .font(.satSubheadline)
                        .foregroundStyle(theme.palette.textMuted)
                }

                let caps = infrastructure?.capabilities ?? []
                if caps.isEmpty {
                    SATEmptyState(
                        icon: "cpu",
                        title: "No capabilities yet",
                        message: "Workspace infrastructure will appear here once provisioned."
                    )
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(caps.enumerated()), id: \.element.id) { index, cap in
                            capabilityCard(cap)
                                .satStaggeredAppear(index: min(index, 6))
                        }
                    }
                }

                infoCards

                ContextWebCTA(
                    title: "Request capabilities on web",
                    message: "Upgrade paths and capability requests are managed under Context → Capabilities.",
                    actionTitle: "Open Capabilities",
                    action: onOpenWeb
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private var infoCards: some View {
        VStack(spacing: 10) {
            infoCard(
                title: "Free: publish with Artifacts",
                body: "Starter workspaces ship marketing pages and lead magnets through Artifacts — no separate static server."
            )
            infoCard(
                title: "Paid: apps + SQL on your VM",
                body: "Core and Pro provision private Postgres on your Fly volume plus live API handlers agents deploy from Build."
            )
        }
    }

    private func infoCard(title: String, body: String) -> some View {
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                Text(body)
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func capabilityCard(_ cap: WorkspaceInfrastructureCapability) -> some View {
        let p = theme.palette
        let navigable = ["public_web", "browser"].contains(cap.id)
        return Button {
            if navigable {
                SATHaptics.light()
                onOpenDestination(cap.id)
            }
        } label: {
            SATCard(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(p.primarySoft.opacity(0.65))
                                .frame(width: 44, height: 44)
                            Text(SATCapabilityPresentation.glyph(for: cap.id))
                                .font(.caption.weight(.black))
                                .foregroundStyle(p.primaryStrong)
                        }
                        Spacer(minLength: 0)
                        SATLabelPill(
                            text: SATCapabilityPresentation.statusLabel(cap.status),
                            tone: SATCapabilityPresentation.statusTone(cap.status)
                        )
                    }

                    Text(cap.label ?? cap.title ?? cap.id)
                        .font(.satCaption2.weight(.bold))
                        .foregroundStyle(p.textMuted)
                        .textCase(.uppercase)
                        .tracking(0.8)

                    Text(cap.title ?? cap.id)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .multilineTextAlignment(.leading)

                    if let summary = cap.summary {
                        Text(summary)
                            .font(.satCaption)
                            .foregroundStyle(p.textMuted)
                            .multilineTextAlignment(.leading)
                    }

                    Text(SATCapabilityPresentation.promise(for: cap.id))
                        .font(.satCaption2.weight(.semibold))
                        .foregroundStyle(p.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(p.surfaceMuted.opacity(0.65))
                        )

                    if let agentUse = cap.agentUse, !agentUse.isEmpty {
                        Text("Agent use: \(agentUse)")
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                            .multilineTextAlignment(.leading)
                    }

                    if navigable {
                        HStack(spacing: 4) {
                            Text("Open in app")
                                .font(.satCaption.weight(.semibold))
                            Image(systemName: "arrow.up.forward")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(p.primaryStrong)
                    }
                }
            }
        }
        .buttonStyle(SATPressStyle())
        .disabled(!navigable)
    }
}

// MARK: - Shared prompt

private struct ContextSharedPromptPanel: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let onOpenWeb: () -> Void

    @State private var loading = true
    @State private var error: String?
    @State private var customInstructions = ""
    @State private var savedInstructions = ""
    @State private var lastUpdated: String?
    @State private var canEdit = false
    @State private var backendAvailable = false
    @State private var showEditor = false
    @State private var editorDraft = ""
    @State private var saving = false
    @State private var saveError: String?
    @State private var saveSuccess: String?
    @State private var toast: String?

    private var editorConfig: SATDocumentEditorConfiguration {
        SATDocumentEditorConfiguration(
            title: "Custom operating instructions",
            pathLabel: "Shared with all agents",
            intro: "Team-wide preferences (tone, conventions, priorities) shared with every agent in this workspace.",
            placeholder: "Example: Prefer UK spelling. Default to brief replies unless the user asks for depth. Do not schedule external meetings without explicit approval.",
            maxCharacters: SATDocumentLimits.customOperatingInstructionsMax,
            monospace: true,
            supportsMarkdownPreview: true,
            readOnly: false,
            lastUpdated: lastUpdated
        )
    }

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                SATEmptyState(
                    icon: "doc.text",
                    title: "Shared prompt unavailable",
                    message: error,
                    actionTitle: "Retry",
                    action: { Task { await load() } }
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        introCard

                        if !backendAvailable {
                            unavailableBackendCard
                        } else if !canEdit {
                            adminLockCard
                            if !customInstructions.isEmpty {
                                previewCard
                            }
                        } else {
                            previewCard
                            SATButton(
                                title: customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "Add custom instructions"
                                    : "Edit custom instructions",
                                systemImage: "square.and.pencil",
                                kind: .primary
                            ) {
                                editorDraft = customInstructions
                                saveError = nil
                                saveSuccess = nil
                                showEditor = true
                            }
                        }

                        ContextWebCTA(
                            title: canEdit ? "Advanced prompt settings" : "View on web",
                            message: "Open Mission Control on the web for additional shared prompt options.",
                            actionTitle: "Open Shared Prompt",
                            action: onOpenWeb
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: theme.palette.shadowSoft, radius: 12, y: 6)
                    .padding(.bottom, 12)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showEditor) {
            SATDocumentEditorSheet(
                config: editorConfig,
                text: $editorDraft,
                baseline: savedInstructions,
                isSaving: saving,
                saveError: saveError,
                saveSuccess: saveSuccess,
                onSave: { Task { await saveInstructions() } }
            )
            .satModalEnvironments(session: session, theme: theme)
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CURRENT INSTRUCTIONS")
                .font(.satCaption2.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(theme.palette.textMuted)

            if customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SATCard(padding: 16) {
                    Text("No custom instructions yet. Add team preferences every agent should follow.")
                        .font(.satSubheadline)
                        .foregroundStyle(theme.palette.textMuted)
                }
            } else {
                SATCard {
                    SATChatMarkdownText(
                        markdown: customInstructions,
                        style: .assistant
                    )
                }
            }
        }
    }

    private var introCard: some View {
        SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your workspace custom instructions")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                Text("Add team preferences (tone, conventions, priorities). They are shared with all agents in the workspace.")
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var unavailableBackendCard: some View {
        SATCard(padding: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(theme.palette.primaryStrong)
                Text("Custom instructions need Firestore on this workspace (same as timezone settings). Configure storage on the web, then reload.")
                    .font(.satCaption)
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
    }

    private var adminLockCard: some View {
        SATCard(padding: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(theme.palette.primaryStrong)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Administrator only")
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(theme.palette.text)
                    Text("Only workspace owners and admins can view or edit custom operating instructions.")
                        .font(.satCaption)
                        .foregroundStyle(theme.palette.textMuted)
                }
            }
        }
    }

    @MainActor
    private func saveInstructions() async {
        saving = true
        saveError = nil
        saveSuccess = nil
        defer { saving = false }

        if session.usePreviewData {
            customInstructions = editorDraft
            savedInstructions = editorDraft
            saveSuccess = "Saved (preview mode)."
            SATHaptics.success()
            return
        }

        guard let api = session.makeTenantAPI() else {
            saveError = "Workspace not connected"
            return
        }

        do {
            let resp = try await api.saveCustomOperatingInstructions(editorDraft)
            customInstructions = editorDraft
            savedInstructions = editorDraft
            if let mirrored = resp.mirroredToAgents {
                saveSuccess = "Saved and mirrored to \(mirrored) agent workspace(s)."
            } else {
                saveSuccess = "Saved."
            }
            SATHaptics.success()
            toast = "Custom instructions saved"
            showEditor = false
            Task {
                try? await Task.sleep(for: .seconds(2.2))
                await MainActor.run { toast = nil }
            }
            await load()
        } catch {
            saveError = UserFacingError.message(for: error)
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }

        if session.usePreviewData {
            customInstructions = ContextPreviewData.customInstructions
            savedInstructions = ContextPreviewData.customInstructions
            canEdit = true
            backendAvailable = true
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            let resp = try await api.fetchTeamAgentsMdDetail()
            customInstructions = resp.customOperatingInstructions ?? ""
            savedInstructions = customInstructions
            lastUpdated = resp.customOperatingInstructionsUpdatedAt
            canEdit = resp.canEditSharedPrompt == true
            backendAvailable = resp.customOperatingInstructionsBackend == "firestore"
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

// MARK: - Files

private struct ContextFilesPanel: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let onOpenWeb: () -> Void

    @State private var pathStack: [String] = [""]
    @State private var entries: [FSEntry] = []
    @State private var loading = true
    @State private var error: String?
    @State private var searchQuery = ""
    @State private var searchResults: [WorkspaceSearchEntry] = []
    @State private var searching = false
    @State private var selectedFile: FSEntry?
    @State private var fileContent = ""
    @State private var fileCanWrite = false
    @State private var fileLoading = false

    private var currentPath: String { pathStack.last ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            breadcrumb

            Group {
                if loading {
                    SATShimmerStack(rows: 5).padding(.top, 8)
                } else if let error {
                    SATEmptyState(
                        icon: "folder",
                        title: "Files unavailable",
                        message: error,
                        actionTitle: "Retry",
                        action: { Task { await loadDirectory() } }
                    )
                } else if !searchQuery.isEmpty {
                    searchList
                } else if entries.isEmpty {
                    SATEmptyState(
                        icon: "folder",
                        title: "Empty folder",
                        message: currentPath.isEmpty ? "Workspace files will appear here." : "This folder has no visible files."
                    )
                } else {
                    fileList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            ContextWebCTA(
                title: "Full file explorer on web",
                message: "Edit agent workspaces, upload assets, and manage permissions in Mission Control.",
                actionTitle: "Open Files",
                action: onOpenWeb
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .task { await loadDirectory() }
        .onChange(of: currentPath) { _, _ in Task { await loadDirectory() } }
        .sheet(item: $selectedFile) { entry in
            ContextFileEditorSheet(
                entry: entry,
                content: fileContent,
                canWrite: fileCanWrite,
                loading: fileLoading,
                onSaved: { Task { await loadDirectory() } }
            )
            .satModalEnvironments(session: session, theme: theme)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.palette.textMuted)
            TextField("Search workspace files", text: $searchQuery)
                .font(.satSubheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await runSearch() } }
            if searching {
                ProgressView().controlSize(.small)
            } else if !searchQuery.isEmpty {
                Button("Search") { Task { await runSearch() } }
                    .font(.satCaption.weight(.semibold))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.palette.surface.opacity(0.92))
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                breadcrumbButton("Workspace", path: "")
                ForEach(pathComponents, id: \.path) { component in
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(theme.palette.textMuted)
                    breadcrumbButton(component.name, path: component.path)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    private var pathComponents: [(name: String, path: String)] {
        guard !currentPath.isEmpty else { return [] }
        let parts = currentPath.split(separator: "/").map(String.init)
        var built: [(String, String)] = []
        for (index, part) in parts.enumerated() {
            let path = parts[0...index].joined(separator: "/")
            built.append((part, path))
        }
        return built
    }

    private var fileList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    Button {
                        openEntry(entry)
                    } label: {
                        fileRow(entry)
                    }
                    .buttonStyle(.plain)
                    .satStaggeredAppear(index: min(index, 8))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var searchList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(searchResults) { result in
                    Button {
                        openSearchResult(result)
                    } label: {
                        searchRow(result)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func breadcrumbButton(_ title: String, path: String) -> some View {
        Button {
            navigateTo(path)
        } label: {
            Text(title)
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(path == currentPath ? theme.palette.primaryStrong : theme.palette.textMuted)
        }
        .buttonStyle(.plain)
    }

    private func fileRow(_ entry: FSEntry) -> some View {
        let p = theme.palette
        return HStack(spacing: 12) {
            Image(systemName: entry.isDirectory ? "folder.fill" : "doc.text")
                .font(.title3)
                .foregroundStyle(entry.isDirectory ? p.primaryStrong : p.textMuted)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                if let updated = entry.updatedAt {
                    Text(updated)
                        .font(.satCaption2)
                        .foregroundStyle(p.textMuted)
                }
            }
            Spacer(minLength: 0)
            if entry.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.textMuted)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surface.opacity(0.92))
        )
    }

    private func searchRow(_ entry: WorkspaceSearchEntry) -> some View {
        let p = theme.palette
        return HStack(spacing: 12) {
            Image(systemName: entry.kind == "dir" ? "folder.fill" : "doc.text")
                .foregroundStyle(p.primaryStrong)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(entry.path)
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surface.opacity(0.92))
        )
    }

    private func openEntry(_ entry: FSEntry) {
        if entry.isDirectory {
            navigateTo(entry.path)
            return
        }
        selectedFile = entry
        fileContent = ""
        fileCanWrite = false
        Task { await loadFile(entry) }
    }

    private func openSearchResult(_ entry: WorkspaceSearchEntry) {
        if entry.kind == "dir" {
            searchQuery = ""
            searchResults = []
            navigateTo(entry.path)
            return
        }
        let fileEntry = FSEntry(
            name: entry.name,
            path: entry.path,
            kind: "file",
            bytes: entry.bytes,
            updatedAt: entry.updatedAt
        )
        selectedFile = fileEntry
        fileContent = ""
        fileCanWrite = false
        Task { await loadFile(fileEntry) }
    }

    private func navigateTo(_ path: String) {
        if path.isEmpty {
            pathStack = [""]
        } else {
            let parts = path.split(separator: "/").map(String.init)
            var stack: [String] = [""]
            for index in parts.indices {
                stack.append(parts[0...index].joined(separator: "/"))
            }
            pathStack = stack
        }
        searchQuery = ""
        searchResults = []
    }

    @MainActor
    private func loadDirectory() async {
        loading = true
        error = nil
        defer { loading = false }

        if session.usePreviewData {
            entries = ContextPreviewData.fileEntries
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            entries = try await api.listWorkspaceDirectory(path: currentPath)
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }

    @MainActor
    private func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            return
        }
        searching = true
        defer { searching = false }

        if session.usePreviewData {
            searchResults = ContextPreviewData.fileEntries
                .filter { $0.name.localizedCaseInsensitiveContains(q) }
                .map { WorkspaceSearchEntry(path: $0.path, name: $0.name, kind: $0.kind, bytes: $0.bytes, updatedAt: $0.updatedAt) }
            return
        }

        guard let api = session.makeTenantAPI() else { return }
        do {
            searchResults = try await api.searchWorkspaceFiles(query: q, limit: 40)
        } catch {
            searchResults = []
        }
    }

    @MainActor
    private func loadFile(_ entry: FSEntry) async {
        fileLoading = true
        defer { fileLoading = false }

        if session.usePreviewData {
            fileContent = entry.path.hasSuffix(".md")
                ? "# \(entry.name)\n\nPreview workspace file content."
                : "Preview workspace file content."
            fileCanWrite = SATWorkspaceFileRules.isEditableTextPath(entry.path)
            return
        }

        guard let api = session.makeTenantAPI() else { return }
        do {
            let resp = try await api.readWorkspaceFile(path: entry.path)
            fileContent = resp.content ?? "(Binary or unreadable file)"
            fileCanWrite = resp.canWrite == true
        } catch let err {
            fileContent = UserFacingError.message(for: err)
            fileCanWrite = false
        }
    }
}

private struct ContextFileEditorSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let entry: FSEntry
    let content: String
    let canWrite: Bool
    let loading: Bool
    let onSaved: () -> Void

    @State private var draft = ""
    @State private var baseline = ""
    @State private var saving = false
    @State private var saveError: String?
    @State private var saveSuccess: String?

    private var isEditable: Bool {
        SATWorkspaceFileRules.canEditWorkspaceFile(
            path: entry.path,
            content: loading ? nil : content,
            serverCanWrite: canWrite
        )
    }

    private var editorConfig: SATDocumentEditorConfiguration {
        SATDocumentEditorConfiguration(
            title: entry.name,
            pathLabel: entry.path,
            intro: entry.updatedAt.map { "Last updated \($0)" },
            placeholder: "Start typing…",
            maxCharacters: SATWorkspaceFileRules.maxWriteCharacters,
            monospace: !SATWorkspaceFileRules.isMarkdownPath(entry.path),
            supportsMarkdownPreview: SATWorkspaceFileRules.isMarkdownPath(entry.path),
            readOnly: !isEditable,
            lastUpdated: entry.updatedAt,
            managedNote: readOnlyNote
        )
    }

    private var readOnlyNote: String? {
        if isEditable { return nil }
        if SATWorkspaceFileRules.isUnreadablePlaceholder(content) {
            return "Binary files cannot be edited on device. Use Mission Control on the web for uploads and binary assets."
        }
        if !SATWorkspaceFileRules.isEditableTextPath(entry.path) {
            return "This file type is view-only on mobile. Text-based workspace files (.md, .json, .ts, and similar) can be edited here."
        }
        if canWrite != true {
            return "You have read-only access to this file on this workspace."
        }
        return nil
    }

    var body: some View {
        Group {
            if loading {
                NavigationStack {
                    ZStack {
                        SATBackground()
                        ProgressView("Loading file…")
                    }
                    .navigationTitle(entry.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { dismiss() }
                        }
                    }
                }
                .presentationDragIndicator(.visible)
            } else {
                SATDocumentEditorSheet(
                    config: editorConfig,
                    text: $draft,
                    baseline: baseline,
                    isSaving: saving,
                    saveError: saveError,
                    saveSuccess: saveSuccess,
                    onSave: { Task { await saveFile() } }
                )
            }
        }
        .onAppear { syncDraftFromContent() }
        .onChange(of: content) { _, _ in syncDraftFromContent() }
        .onChange(of: loading) { _, isLoading in
            if !isLoading { syncDraftFromContent() }
        }
    }

    private func syncDraftFromContent() {
        guard !loading else { return }
        guard draft.isEmpty, baseline.isEmpty else {
            if draft == baseline {
                draft = content
                baseline = content
            }
            return
        }
        draft = content
        baseline = content
    }

    @MainActor
    private func saveFile() async {
        saving = true
        saveError = nil
        saveSuccess = nil
        defer { saving = false }

        if session.usePreviewData {
            baseline = draft
            saveSuccess = "Saved (preview mode)."
            SATHaptics.success()
            onSaved()
            dismiss()
            return
        }

        guard let api = session.makeTenantAPI() else {
            saveError = "Workspace not connected"
            return
        }

        do {
            try await api.writeWorkspaceFile(path: entry.path, content: draft)
            baseline = draft
            saveSuccess = "Saved."
            SATHaptics.success()
            onSaved()
            dismiss()
        } catch {
            saveError = UserFacingError.message(for: error)
        }
    }
}

// MARK: - Drive

private struct ContextDrivePanel: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let onOpenWeb: () -> Void

    @State private var docs: [DriveDocItem] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        Group {
            if loading {
                SATShimmerStack(rows: 4).padding(.top, 8)
            } else if let error {
                SATEmptyState(
                    icon: "externaldrive",
                    title: "Drive unavailable",
                    message: error,
                    actionTitle: "Retry",
                    action: { Task { await load() } }
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if docs.isEmpty {
                            SATEmptyState(
                                icon: "externaldrive",
                                title: "No Drive docs yet",
                                message: "Import Google Docs and share them with agents from Mission Control."
                            )
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(Array(docs.enumerated()), id: \.element.id) { index, doc in
                                    driveRow(doc)
                                        .satStaggeredAppear(index: min(index, 8))
                                }
                            }
                        }

                        ContextWebCTA(
                            title: "Manage Drive on web",
                            message: "Connect Google Drive, import docs, and set agent sharing rules in Mission Control.",
                            actionTitle: "Open Drive",
                            action: onOpenWeb
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func driveRow(_ doc: DriveDocItem) -> some View {
        let p = theme.palette
        return SATCard(padding: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(p.primarySoft.opacity(0.65))
                        .frame(width: 44, height: 44)
                    Image(systemName: "doc.richtext")
                        .foregroundStyle(p.primaryStrong)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(doc.title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if let type = doc.type, !type.isEmpty {
                            SATLabelPill(text: type, tone: .neutral)
                        }
                        if let updated = doc.updatedAt {
                            Text(updated)
                                .font(.satCaption2)
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }

        if session.usePreviewData {
            docs = ContextPreviewData.driveDocs
            return
        }

        guard let api = session.makeTenantAPI() else {
            error = "Workspace not connected"
            return
        }

        do {
            docs = try await api.fetchDriveDocs()
        } catch let err {
            error = UserFacingError.message(for: err)
        }
    }
}

// MARK: - Shared UI

private struct ContextWebCTA: View {
    @Environment(\.satTheme) private var theme
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(theme.palette.text)
            Text(message)
                .font(.satCaption)
                .foregroundStyle(theme.palette.textMuted)
            SATButton(title: actionTitle, systemImage: "safari", kind: .secondary, action: action)
        }
        .padding(.top, 8)
    }
}

private enum ContextPreviewData {
    static let infrastructure = WorkspaceInfrastructureState(
        headline: "Built for agent teams",
        subheadline: "Apps, email, browser, and public web on your workspace VM.",
        capabilities: [
            WorkspaceInfrastructureCapability(
                id: "apps",
                title: "Workspace Apps",
                label: "Apps + SQL (paid)",
                status: "ready",
                summary: "Deploy API handlers and SQL on your workspace VM.",
                agentUse: "Agents use sat.js app deploy and sat.js sql.",
                endpoint: "/apps",
                owner: "workspace",
                updatedAt: nil,
                notes: nil
            ),
            WorkspaceInfrastructureCapability(
                id: "email",
                title: "Agent and Workspace Email",
                label: "Email included",
                status: "ready",
                summary: "Workspace and agent mailboxes with verified sending.",
                agentUse: "Agents queue auditable mail through verified domains.",
                endpoint: "/email",
                owner: "agents",
                updatedAt: nil,
                notes: nil
            ),
            WorkspaceInfrastructureCapability(
                id: "browser",
                title: "Managed Browser",
                label: "Browser included",
                status: "included",
                summary: "Headless browser access for research and verification.",
                agentUse: "Agents browse and test published pages.",
                endpoint: "/chat",
                owner: "platform",
                updatedAt: nil,
                notes: nil
            ),
            WorkspaceInfrastructureCapability(
                id: "public_web",
                title: "Public Web (Artifacts)",
                label: "Public web included",
                status: "ready",
                summary: "Publish marketing pages via Artifacts on every plan.",
                agentUse: "Agents ship public deliverables with slugs.",
                endpoint: "/artifacts",
                owner: "workspace",
                updatedAt: nil,
                notes: nil
            ),
        ]
    )

    static let mobileConnectors: [MobileConnectorItem] = [
        MobileConnectorItem(
            id: "slack",
            title: "Slack",
            authKind: "oauth2",
            oauthProvider: "slack",
            actionCount: 12,
            oauthCapable: true,
            providerReady: true,
            connected: true,
            mobileConnectSupported: true,
            setupKind: "oauth",
            setupFields: nil
        ),
        MobileConnectorItem(
            id: "github",
            title: "GitHub",
            authKind: "oauth2",
            oauthProvider: "github",
            actionCount: 8,
            oauthCapable: true,
            providerReady: true,
            connected: true,
            mobileConnectSupported: true,
            setupKind: "oauth",
            setupFields: nil
        ),
        MobileConnectorItem(
            id: "google-drive",
            title: "Google Drive",
            authKind: "oauth2",
            oauthProvider: "google-workspace",
            actionCount: 6,
            oauthCapable: true,
            providerReady: true,
            connected: false,
            mobileConnectSupported: true,
            setupKind: "oauth",
            setupFields: nil
        ),
        MobileConnectorItem(
            id: "openai",
            title: "OpenAI",
            authKind: "api_key",
            oauthProvider: nil,
            actionCount: 0,
            oauthCapable: false,
            providerReady: false,
            connected: false,
            mobileConnectSupported: true,
            setupKind: "api_key",
            setupFields: [
                MobileConnectorSetupField(
                    id: "smartai-connector-openai-api-key",
                    label: "OpenAI API Key",
                    secretId: "SMARTAI_CONNECTOR_OPENAI_API_KEY",
                    placeholder: "sk-...",
                    required: true,
                    isSecret: true
                )
            ]
        ),
    ]

    static let customInstructions = "Always confirm high-impact actions with the workspace owner."

    static let fileEntries: [FSEntry] = [
        FSEntry(name: "agents", path: "agents", kind: "dir", bytes: nil, updatedAt: nil),
        FSEntry(name: "notes.md", path: "notes.md", kind: "file", bytes: 420, updatedAt: "2026-06-01T12:00:00Z"),
    ]

    static let driveDocs: [DriveDocItem] = [
        DriveDocItem(id: "doc-1", title: "Q2 Launch Brief", taskId: nil, type: "doc", createdAt: nil, updatedAt: "2026-06-10"),
        DriveDocItem(id: "doc-2", title: "Brand Guidelines", taskId: nil, type: "doc", createdAt: nil, updatedAt: "2026-06-08"),
    ]
}

extension WorkspaceInfrastructureState {
    init(headline: String?, subheadline: String?, capabilities: [WorkspaceInfrastructureCapability]) {
        self.headline = headline
        self.subheadline = subheadline
        self.capabilities = capabilities
    }
}
