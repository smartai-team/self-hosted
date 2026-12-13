import SwiftUI
import Charts

struct SATBuildTablesView: View {
    let context: SATBuildReadContext
    @State private var tables = SATBuildReadState<[SATBuildSQLTable]>()
    @State private var selected = ""
    var body: some View {
        VStack(spacing: 8) {
            SATBuildReadFeedback(loading: tables.loading, error: tables.error, planRequired: tables.planRequired, retry: { Task { await load() } })
            if let values = tables.value {
                if values.isEmpty { SATEmptyState(icon: "tablecells", title: "No tables yet", message: "Your workspace database tables will appear here.").padding(16) }
                else {
                    Picker("Table", selection: $selected) { ForEach(values) { Text($0.title).tag($0.name) } }.pickerStyle(.menu).padding(.horizontal, 16).frame(minHeight: 44)
                    if !selected.isEmpty { SATBuildTableRowsView(table: selected, context: context).id(selected) }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).task(id: context.allowed()) { if tables.value == nil { await load() } }
    }
    private func load() async {
        await tables.load(context, stage: "build.data.tables") { try await context.read(preview: SATBuildBrowsePreview.tables) { try await $0.buildTables() } }
        if context.current, let values = tables.value, !values.contains(where: { $0.name == selected }) { selected = values.first?.name ?? "" }
    }
}

private struct SATBuildTableQuery: Hashable { var search = ""; var offset = 0 }
private struct SATBuildTableReadRequest: Hashable { let query: SATBuildTableQuery; let allowed: Bool }
private struct SATBuildTableRowsView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let table: String
    let context: SATBuildReadContext
    @State private var read = SATBuildReadState<SATBuildTablePage>()
    @State private var search = ""
    @State private var query = SATBuildTableQuery()
    @State private var detail: SATBuildTablePage.Row?
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Search rows", text: $search).font(.satBody).submitLabel(.search).onSubmit(applySearch).accessibilityLabel("Search table rows")
                Button("Search", action: applySearch).frame(minHeight: 44)
            }.padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SATBuildReadFeedback(loading: read.loading, error: read.error, planRequired: read.planRequired, retry: { Task { await load() } })
                    if let page = read.value {
                        if page.rows.isEmpty { Text(query.search.isEmpty ? "No rows in this table." : "No matching rows.").font(.satBody).padding() }
                        else {
                            ScrollView(.horizontal) {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    HStack(spacing: 16) { ForEach(Array(page.columns.prefix(12))) { column in Text(column.label).font(.satHeadline).frame(width: 150, alignment: .leading).accessibilityAddTraits(.isHeader) } }.padding(.vertical, 12)
                                    ForEach(page.rows) { row in
                                        Button { detail = row } label: {
                                            HStack(alignment: .top, spacing: 16) {
                                                ForEach(Array(page.columns.prefix(12))) { column in Text(String(SATBuildCellDisplay.text(row.values[column.name]).prefix(200))).font(.satBody).lineLimit(2).frame(width: 150, alignment: .leading) }
                                            }.frame(minHeight: 44, alignment: .leading).padding(.vertical, 8).contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                            .accessibilityLabel(page.columns.prefix(12).map { $0.label + ": " + String(SATBuildCellDisplay.text(row.values[$0.name]).prefix(200)) }.joined(separator: ", "))
                                            .accessibilityHint("View all fields in this row")
                                        Divider()
                                    }
                                }.padding(.horizontal, 16)
                            }
                        }
                        if page.columns.count > 12 { Text("Showing 12 columns. Tap a row to see all fields.").font(.satCaption).padding(.horizontal, 16) }
                        HStack {
                            Button("Previous") { query.offset = max(0, query.offset - 50) }.disabled(query.offset == 0 || read.loading)
                            Spacer()
                            Text(page.rangeLabel).font(.satCaption)
                            Spacer()
                            Button("Next") { query.offset += 50 }.disabled(!page.hasNext || read.loading)
                        }.frame(minHeight: 44).padding(.horizontal, 16)
                    }
                }.foregroundStyle(theme.palette.text).satFloatingTabBarContentInset(extra: 12)
            }.refreshable { await load() }
        }.task(id: SATBuildTableReadRequest(query: query, allowed: context.allowed())) { await load() }
        .sheet(item: $detail) { row in
            NavigationStack {
                if let page = read.value {
                    Form { ForEach(page.columns) { column in LabeledContent(column.label) { Text(SATBuildCellDisplay.text(row.values[column.name])).textSelection(.enabled) } } }
                        .navigationTitle("Row details").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { detail = nil } } }
                } else { SATStudioAccessPlaceholder() }
            }.tint(theme.palette.text)
                .opacity(context.allowed() ? 1 : 0).allowsHitTesting(context.allowed()).accessibilityHidden(!context.allowed())
                .overlay { if !context.allowed() { SATStudioAccessPlaceholder() } }
                .satModalEnvironments(session: session, theme: theme)
        }
    }
    private func applySearch() { query = SATBuildTableQuery(search: String(search.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)), offset: 0) }
    private func load() async {
        let captured = query
        await read.load(context, stage: "build.data.rows") { try await context.read(preview: SATBuildBrowsePreview.page(search: captured.search)) { try await $0.buildTable(table, search: captured.search, offset: captured.offset) } }
    }
}

struct SATBuildUsageView: View {
    @Environment(\.satTheme) private var theme
    let context: SATBuildReadContext
    @State private var read = SATBuildReadState<SATBuildUsageSummary>()
    @State private var apps = SATBuildReadState<[SATBuildLiveApp]>()
    @State private var range = "7d"
    @State private var slug = ""
    init(context: SATBuildReadContext, selectedApp: String) {
        self.context = context
        _slug = State(initialValue: selectedApp)
    }
    private var request: String { range + ":" + slug + ":" + String(context.allowed()) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("App", selection: $slug) {
                    Text("All apps").tag("")
                    ForEach(apps.value ?? []) { Text($0.title).tag($0.slug) }
                    if !slug.isEmpty, !(apps.value ?? []).contains(where: { $0.slug == slug }) { Text(slug).tag(slug) }
                }.pickerStyle(.menu).frame(minHeight: 44)
                Picker("Usage period", selection: $range) { Text("7 days").tag("7d"); Text("30 days").tag("30d"); Text("90 days").tag("90d") }.pickerStyle(.segmented)
                SATBuildReadFeedback(loading: read.loading, error: read.error, planRequired: read.planRequired, retry: { Task { await load() } })
                if let summary = read.value, context.allowed() {
                    SATCard {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 20) {
                            metric("Visits", summary.totals.pageVisits); metric("API hits", summary.totals.apiHits)
                            metric("Visitors", summary.totals.uniqueVisitors); metric("API errors", summary.totals.errors)
                        }
                    }
                    if !points(summary).isEmpty {
                        Chart(points(summary)) { point in LineMark(x: .value("Day", point.day), y: .value("Count", point.count)).foregroundStyle(by: .value("Metric", point.metric)) }
                            .chartForegroundStyleScale(["Visits": theme.palette.primaryStrong, "API hits": theme.palette.success, "API errors": theme.palette.danger])
                            .chartXAxis(.hidden).frame(height: 180).accessibilityLabel("App usage over the selected period")
                        if let first = points(summary).first?.day, let last = points(summary).last?.day {
                            HStack { Text(first); Spacer(); Text(last) }.font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        }
                    }
                    if summary.apps.isEmpty { Text("No app activity in this period.").font(.satBody) }
                    ForEach(summary.apps) { app in
                        SATCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(apps.value?.first { $0.slug == app.slug }?.title ?? app.slug).font(.satHeadline)
                                Text("\(app.pageVisits.formatted()) visits · \(app.apiHits.formatted()) API hits · \((app.apiErrors ?? 0).formatted()) \((app.apiErrors ?? 0) == 1 ? "error" : "errors")").font(.satCaption)
                            }
                        }
                    }
                }
                if let error = apps.error { Text("App names couldn’t load. \(error)").font(.satCaption); Button("Retry app names") { Task { await loadApps() } }.frame(minHeight: 44) }
            }.foregroundStyle(theme.palette.text).padding(16).satFloatingTabBarContentInset(extra: 12)
        }.task(id: context.allowed()) { if apps.value == nil { await loadApps() } }.task(id: request) { await load() }
            .refreshable { await loadApps(); await load() }
    }
    private func metric(_ label: String, _ count: Int) -> some View { VStack(alignment: .leading, spacing: 4) { Text(count.formatted()).font(.satTitle2); Text(label).font(.satCaption).foregroundStyle(theme.palette.textMuted) } }
    private struct Point: Identifiable { let day: String; let metric: String; let count: Int; var id: String { day + metric } }
    private func points(_ summary: SATBuildUsageSummary) -> [Point] {
        var totals: [String: (Int, Int, Int)] = [:]
        for app in summary.apps { for day in app.series { let old = totals[day.day] ?? (0, 0, 0); totals[day.day] = (old.0 + day.pageVisits, old.1 + day.apiHits, old.2 + (day.apiErrors ?? 0)) } }
        return totals.keys.sorted().flatMap { day in
            let value = totals[day]!
            return [Point(day: day, metric: "Visits", count: value.0), Point(day: day, metric: "API hits", count: value.1), Point(day: day, metric: "API errors", count: value.2)]
        }
    }
    private func loadApps() async { await apps.load(context, stage: "build.usage.apps") { try await context.read(preview: SATBuildBrowsePreview.apps) { try await $0.liveApps() } } }
    private func load() async {
        let selectedRange = range; let selectedSlug = slug
        await read.load(context, stage: "build.data.usage") { try await context.read(preview: SATBuildBrowsePreview.usage) { try await $0.buildUsage(range: selectedRange, slug: selectedSlug) } }
    }
}
