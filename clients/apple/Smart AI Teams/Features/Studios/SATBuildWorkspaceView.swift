import SwiftUI

struct SATBuildWorkspaceView: View {
    @Environment(\.satTheme) private var theme
    let section: SATBuildSection
    let context: SATBuildReadContext
    var onStudio: () -> Void
    @State private var status = SATBuildReadState<SATBuildSQLStatus>()
    @State private var dataSection = SATBuildDataSection.tables
    init(section: SATBuildSection, context: SATBuildReadContext, onStudio: @escaping () -> Void, status: SATBuildReadState<SATBuildSQLStatus>? = nil) {
        self.section = section; self.context = context; self.onStudio = onStudio
        _status = State(initialValue: status ?? SATBuildReadState())
    }
    private var panelsAllowed: Bool { panelContext.allowed() }
    private var browsingBlocked: Bool { status.value?.entitled == true && !panelsAllowed }
    private var panelContext: SATBuildReadContext { context.requiringStatus(status) }
    var body: some View {
        Group {
            if let value = status.value, value.entitled {
                    VStack(spacing: 8) {
                        if section == .live {
                            SATBuildLiveAppsView(context: panelContext, onStudio: onStudio)
                        } else {
                            Picker("Data section", selection: $dataSection) {
                                ForEach(SATBuildDataSection.allCases) { Text($0.title).tag($0) }
                            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 8)
                            if dataSection == .tables { SATBuildTablesView(context: panelContext) }
                            else { SATBuildUsageView(context: panelContext, selectedApp: "") }
                        }
                    }
                } else if status.value?.entitled == false || status.planRequired { SATBuildPlanRequiredView() }
                else { SATBuildReadFeedback(loading: status.loading, error: status.error, planRequired: status.planRequired, retry: { Task { await loadStatus() } }) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(theme.palette.text)
            .opacity(context.allowed() && !browsingBlocked ? 1 : 0)
            .allowsHitTesting(context.allowed() && !browsingBlocked)
            .accessibilityHidden(!context.allowed() || browsingBlocked)
            .overlay {
                if !context.allowed() { SATStudioAccessPlaceholder() }
                else if browsingBlocked {
                    SATBuildReadFeedback(loading: status.loading, error: status.error, planRequired: status.planRequired, retry: { Task { await loadStatus() } })
                }
            }
            .task(id: context.allowed()) { await loadStatus() }
    }
    private func loadStatus() async {
        await status.load(context, stage: "build.status", preserveValue: true) { try await context.read(preview: SATBuildBrowsePreview.status) { try await $0.buildStatus() } }
    }
}

struct SATBuildReadFeedback: View {
    @Environment(\.satTheme) private var theme
    let loading: Bool
    let error: String?
    let planRequired: Bool
    var retry: () -> Void
    var body: some View {
        if planRequired { SATBuildPlanRequiredView() }
        else if loading { ProgressView().frame(maxWidth: .infinity).padding(24).accessibilityLabel("Loading Build") }
        else if let error {
            VStack(spacing: 12) {
                Text(error).font(.satBody).foregroundStyle(theme.palette.textMuted).multilineTextAlignment(.center)
                Button("Retry", action: retry).frame(minHeight: 44)
            }.padding(24)
        }
    }
}
struct SATBuildPlanRequiredView: View {
    var body: some View {
        SATEmptyState(icon: "server.rack", title: "Pro required", message: "Live apps, APIs and your private database are included with Pro.").padding(16)
    }
}

private struct SATBuildLiveAppsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let context: SATBuildReadContext
    var onStudio: () -> Void
    @State private var apps = SATBuildReadState<[SATBuildLiveApp]>()
    @State private var analytics: SATBuildLiveApp?
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                SATBuildReadFeedback(loading: apps.loading, error: apps.error, planRequired: apps.planRequired, retry: { Task { await load() } })
                if let values = apps.value, context.allowed() {
                    if values.isEmpty {
                        SATEmptyState(icon: "globe", title: "Nothing live yet", message: "Your published apps will appear here.")
                        Button("Open Studio", action: onStudio).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    ForEach(values) { app in
                        SATCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(app.title).font(.satHeadline)
                                    Spacer()
                                    Text(app.statusLabel).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                }
                                if let usage = app.usage7d {
                                    Text("\(usage.pageVisits.formatted()) visits · \(usage.apiHits.formatted()) API hits").font(.satBody)
                                    Text("Last 7 days · \(usage.errors.formatted()) \(usage.errors == 1 ? "error" : "errors")").font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                }
                                HStack {
                                    Button("View usage") { analytics = app }.frame(minHeight: 44)
                                    Spacer()
                                    if let url = app.shareURL {
                                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.accessibilityLabel("Share \(app.title)")
                                        Link(destination: url) { Image(systemName: "arrow.up.right.square").frame(width: 44, height: 44) }.accessibilityLabel("Open \(app.title)")
                                    }
                                }
                            }.foregroundStyle(theme.palette.text)
                        }
                    }
                }
            }.padding(16).satFloatingTabBarContentInset(extra: 12)
        }.refreshable { await load() }.task(id: context.allowed()) { if apps.value == nil { await load() } }
        .sheet(item: $analytics) { app in
            NavigationStack {
                SATBuildUsageView(context: context, selectedApp: app.slug).navigationTitle("Usage").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { analytics = nil } } }
            }.tint(theme.palette.text)
                .opacity(context.allowed() ? 1 : 0).allowsHitTesting(context.allowed()).accessibilityHidden(!context.allowed())
                .overlay { if !context.allowed() { SATStudioAccessPlaceholder() } }
                .satModalEnvironments(session: session, theme: theme)
        }
    }
    private func load() async {
        await apps.load(context, stage: "build.live.apps") { try await context.read(preview: SATBuildBrowsePreview.apps) { try await $0.liveApps() } }
    }
}
