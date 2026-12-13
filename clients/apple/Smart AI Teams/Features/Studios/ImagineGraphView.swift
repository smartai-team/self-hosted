import SwiftUI

struct ImagineGraphView: View {
    @Environment(\.satTheme) private var theme
    @Bindable var state: SATImagineGraphState
    let library: SATImagineLibraryState
    let models: [SATImagineModel]
    let jobs: [SATImagineJob]
    let context: SATImagineContext
    var onJob: (SATImagineJob) -> Void
    var onView: (SATImagineJob) -> Void
    @State private var selected: String?
    @State private var showingSessions = false
    @State private var naming = false
    @State private var name = ""
    @State private var discarding = false
    private var model: String { models.first(where: \.available)?.id ?? models.first?.id ?? "" }
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Button { showingSessions = true } label: { Label("Saved", systemImage: "folder") }
                Spacer()
                Button { state.undo() } label: { Image(systemName: "arrow.uturn.backward") }.frame(minWidth: 44, minHeight: 44).accessibilityLabel("Undo graph edit").disabled(!state.canUndo)
                Menu {
                    ForEach(["prompt", "model", "shot", "camera", "moodboard", "mix"], id: \.self) { type in
                        Button(SATImagineGraph.Node.titles[type] ?? type) { selected = state.add(type: type, model: model) }
                    }
                    Menu("Asset") { ForEach(library.assets) { asset in Button(asset.name) { selected = state.add(type: "cast", model: model, asset: asset) } } }
                    if !state.customNodes.isEmpty { Menu("Custom node") { ForEach(state.customNodes) { node in Button(node.label) { selected = state.add(type: "custom", model: model, custom: node) } } } }
                } label: { Label("Add", systemImage: "plus") }.disabled(!state.editable)
                Button("Save") { Task { await state.save(context, models: models) } }.disabled(!state.editable || !state.dirty)
            }.font(.satCaption.weight(.semibold))
            HStack {
                Text(state.name).font(.satHeadline).lineLimit(1)
                Spacer()
                Text(state.busy ? "Working…" : state.dirty ? "Unsaved edits" : "Saved").font(.satCaption).foregroundStyle(theme.palette.textMuted)
            }
            if let error = state.error {
                Text(error).font(.satCaption).foregroundStyle(theme.palette.danger).frame(maxWidth: .infinity, alignment: .leading)
                if state.pending != nil || !state.ready { Button("Check status") { Task { await state.load(context, model: model, force: true) } }.disabled(state.busy) }
            }
            if !state.ready { ProgressView("Loading graph…").frame(maxHeight: .infinity) }
            else {
                ImagineGraphCanvas(graph: state.graph, enabled: state.editable, select: { selected = $0 }, move: { id, point in
                    guard var node = state.graph.nodes.first(where: { $0.id == id }) else { return }; node.position = point; state.update(node)
                }).frame(height: 260)
                Text("Tap a node to edit or connect it. Drag to arrange; scroll to explore.").font(.satCaption).foregroundStyle(theme.palette.textMuted).frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(state.graph.nodes) { node in
                            Button { selected = node.id } label: {
                                HStack {
                                    Image(systemName: icon(node.type)).frame(width: 22)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(node.label).font(.satHeadline)
                                        Text(summary(node)).font(.satCaption).lineLimit(2).foregroundStyle(theme.palette.textMuted)
                                    }
                                    Spacer(); Image(systemName: "chevron.right")
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 14))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.bottom, 110)
                }
            }
        }.padding(.horizontal, 16).padding(.top, 12).foregroundStyle(theme.palette.text)
        .task { await state.load(context, model: model); await library.load(context); state.applyJobs(jobs) }
        .onChange(of: jobs) { _, values in state.applyJobs(values) }
        .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            if let id = selected { ImagineGraphNodeEditor(state: state, library: library, models: models, jobs: jobs, nodeID: id, context: context, onJob: onJob, onView: onView) }
        }
        .sheet(isPresented: $showingSessions) { savedGraphs }
        .alert("Save graph as", isPresented: $naming) {
            TextField("Graph name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save copy") { Task { await state.save(context, models: models, name: name.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        } message: { Text("Use a name up to 48 characters.") }
        .confirmationDialog("Discard local graph edits?", isPresented: $discarding, titleVisibility: .visible) { Button("Discard edits", role: .destructive) { state.discard() } }
    }
    private var savedGraphs: some View {
        NavigationStack {
            List {
                Section {
                    Button("Save as new graph") { showingSessions = false; name = ""; naming = true }.disabled(!state.editable)
                    Button("New graph") { state.newGraph(model: model); showingSessions = false }.disabled(!state.editable || state.dirty)
                    if state.dirty { Text("Save your edits, or discard them, before opening another graph.").font(.satCaption); Button("Discard local edits", role: .destructive) { showingSessions = false; discarding = true } }
                    Button("Refresh saved graphs") { Task { await state.load(context, model: model, force: true) } }.disabled(state.busy || state.dirty)
                }
                Section("Saved graphs") {
                    if state.sessions.isEmpty { Text("Save a named graph to return to it on web or mobile.").font(.satCaption) }
                    ForEach(state.sessions) { row in
                        ImagineSavedGraphRow(row: row, active: row.id == state.activeID, enabled: state.editable && !state.dirty, open: { Task { await state.sessionAction(.open(row.id), context); if state.error == nil { showingSessions = false } } }, rename: { value in Task { await state.sessionAction(.rename(row.id, value), context) } }, delete: { Task { await state.sessionAction(.delete(row.id), context) } })
                    }
                }
                if let error = state.error { Text(error).foregroundStyle(theme.palette.danger) }
            }.navigationTitle("Saved graphs").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSessions = false } } }
        }.tint(theme.palette.text).opacity(context.allowed() ? 1 : 0).allowsHitTesting(context.allowed()).overlay { if !context.allowed() { SATStudioAccessPlaceholder() } }
    }
    private func summary(_ node: SATImagineGraph.Node) -> String {
        if node.type == "shot" { return [models.first { $0.id == state.graph.modelID(node) }?.label ?? "Choose model", node.text("status")].filter { !$0.isEmpty }.joined(separator: " · ") }
        return [node.text("prompt"), node.text("modelId"), node.text("cameraId"), node.text("lookId"), node.text("handle")].first { !$0.isEmpty } ?? "Tap to configure"
    }
    private func icon(_ type: String) -> String { ["cast": "person.crop.square", "prompt": "text.alignleft", "model": "cpu", "shot": "sparkles.rectangle.stack", "camera": "camera", "moodboard": "paintpalette", "mix": "arrow.triangle.merge", "custom": "square.stack.3d.up"] [type] ?? "square" }
}

private struct ImagineSavedGraphRow: View {
    let row: SATImagineGraphSummary; let active: Bool; let enabled: Bool
    var open: () -> Void; var rename: (String) -> Void; var delete: () -> Void
    @State private var renaming = false; @State private var deleting = false; @State private var name = ""
    var body: some View {
        HStack {
            Button(action: open) { VStack(alignment: .leading) { Text(row.name); Text("\(row.nodeCount) nodes" + (active ? " · Open" : "")).font(.satCaption) } }.disabled(!enabled)
            Spacer()
            Menu { Button("Rename") { name = row.name; renaming = true }; Button("Delete", role: .destructive) { deleting = true } } label: { Image(systemName: "ellipsis") }.disabled(!enabled).accessibilityLabel("Options for " + row.name)
        }
        .alert("Rename graph", isPresented: $renaming) { TextField("Name", text: $name); Button("Cancel", role: .cancel) {}; Button("Rename") { let clean = name.trimmingCharacters(in: .whitespacesAndNewlines); if (1...48).contains(clean.utf16.count) { rename(clean) } } }
        .confirmationDialog("Delete “\(row.name)”?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete graph", role: .destructive, action: delete) }
    }
}

private struct ImagineGraphCanvas: View {
    @Environment(\.satTheme) private var theme
    let graph: SATImagineGraph; let enabled: Bool
    var select: (String) -> Void; var move: (String, SATImagineGraph.Point) -> Void
    private let scale = 0.45
    private let verticalScale = 0.7
    private func bounded(_ n: Double) -> Double { min(10000, max(-10000, n)) }
    private var left: Double { min(0, graph.nodes.map { bounded($0.position.x) }.min() ?? 0) }
    private var top: Double { min(0, graph.nodes.map { bounded($0.position.y) }.min() ?? 0) }
    private func point(_ node: SATImagineGraph.Node) -> CGPoint { CGPoint(x: (bounded(node.position.x) - left) * scale + 80, y: (bounded(node.position.y) - top) * verticalScale + 50) }
    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    let nodes = Dictionary(graph.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    for edge in graph.edges {
                        guard let from = nodes[edge.source], let to = nodes[edge.target] else { continue }
                        let a = point(from); let b = point(to)
                        var path = Path(); path.move(to: CGPoint(x: a.x + 60, y: a.y)); path.addCurve(to: CGPoint(x: b.x - 60, y: b.y), control1: CGPoint(x: a.x + 125, y: a.y), control2: CGPoint(x: b.x - 125, y: b.y))
                        context.stroke(path, with: .color(theme.palette.primary.opacity(0.7)), lineWidth: 2)
                    }
                }.accessibilityHidden(true)
                ForEach(graph.nodes) { node in
                    ImagineCanvasNode(node: node, enabled: enabled, select: { select(node.id) }, move: { delta in move(node.id, .init(x: bounded(node.position.x + delta.width / scale), y: bounded(node.position.y + delta.height / verticalScale))) }).position(point(node))
                }
            }.frame(width: max(620, ((graph.nodes.map { bounded($0.position.x) }.max() ?? 0) - left) * scale + 220), height: max(360, ((graph.nodes.map { bounded($0.position.y) }.max() ?? 0) - top) * verticalScale + 150))
        }.background(theme.palette.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 18)).clipShape(RoundedRectangle(cornerRadius: 18))
    }
}
private struct ImagineCanvasNode: View {
    @Environment(\.satTheme) private var theme
    let node: SATImagineGraph.Node; let enabled: Bool; var select: () -> Void; var move: (CGSize) -> Void
    @GestureState private var offset = CGSize.zero
    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 5) { Text(node.label).font(.satHeadline).lineLimit(1); Text(node.type == "shot" ? node.text("status").isEmpty ? "Ready to wire" : node.text("status").capitalized : node.text("prompt").isEmpty ? node.type.capitalized : node.text("prompt")).font(.satCaption).lineLimit(2) }.padding(12).frame(width: 130, height: 86, alignment: .leading).background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.palette.primary.opacity(0.6))).foregroundStyle(theme.palette.text)
        }.buttonStyle(.plain).offset(offset).accessibilityLabel(node.label + ", " + node.type + " node. Edit connections and settings.")
            .simultaneousGesture(DragGesture(minimumDistance: 12).updating($offset) { value, state, _ in if enabled { state = value.translation } }.onEnded { if enabled { move($0.translation) } })
    }
}

private struct ImagineGraphNodeEditor: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var state: SATImagineGraphState
    let library: SATImagineLibraryState; let models: [SATImagineModel]; let jobs: [SATImagineJob]; let nodeID: String; let context: SATImagineContext
    var onJob: (SATImagineJob) -> Void; var onView: (SATImagineJob) -> Void
    @State private var deleting = false
    @State private var editingSource: String?
    private var node: SATImagineGraph.Node? { state.graph.nodes.first { $0.id == (editingSource ?? nodeID) } }
    private var model: SATImagineModel? { node.flatMap { n in models.first { $0.id == state.graph.modelID(n) } } }
    var body: some View {
        NavigationStack {
            Form {
                if let node {
                    Section("Node") { TextField("Label", text: text("label")) }
                    if ["prompt", "shot", "custom"].contains(node.type) {
                        Section("Prompt") {
                            if node.type == "shot", let source = state.graph.source(node.id, "prompt") {
                                Text("Connected prompt takes precedence. Edit its source node or disconnect it to use this shot’s fallback prompt.").font(.satCaption)
                                Button("Edit connected " + source.label) { editingSource = source.id }
                                if let plan = try? SATImagineGraphWiring.plan(graph: state.graph, shotID: node.id, models: models, looks: library.looks, cameras: library.cameras) { Text(plan.request.prompt).font(.satBody).textSelection(.enabled).accessibilityLabel("Effective prompt: " + plan.request.prompt) }
                                TextField("Fallback prompt", text: text("prompt"), axis: .vertical).lineLimit(3...8)
                            } else { TextField("Describe the shot", text: text("prompt"), axis: .vertical).lineLimit(4...10) }
                        }
                    }
                    if ["model", "shot"].contains(node.type) {
                        Section("Model") {
                            Picker("Model", selection: text("modelId")) {
                                Text("Choose model").tag("")
                                if !node.text("modelId").isEmpty, !models.contains(where: { $0.id == node.text("modelId") }) { Text(node.text("modelId") + " (unavailable)").tag(node.text("modelId")) }
                                ForEach(models) { Text($0.label + ($0.available ? "" : " (unavailable)")).tag($0.id) }
                            }
                            if node.type == "shot", state.graph.source(node.id, "model") != nil { Text("The connected Model node takes precedence.").font(.satCaption) }
                            if let model { Text(model.description).font(.satCaption); Text(model.byok == true ? "Uses your connected provider key. Provider charges may apply." : model.requestUnits.map { "Catalog estimate: \($0) request units. Final usage depends on model settings and inputs." } ?? "Uses your workspace generation allowance.").font(.satCaption); if !model.available { Text(model.unavailableReason ?? "Model unavailable").foregroundStyle(theme.palette.danger) } }
                        }
                    }
                    if node.type == "shot", let model {
                        Section("Output") {
                            Picker("Aspect", selection: text("aspectRatio", fallback: model.defaultAspect)) { ForEach(model.aspects, id: \.self) { Text($0).tag($0) } }
                            if model.kind == "video" { Picker("Seconds", selection: integer("durationSec", fallback: model.defaultDurationSec ?? 5)) { ForEach(SATImagineInputPolicy.durations(model.durationSecOptions ?? [5]), id: \.self) { Text("\($0)s").tag($0) } } }
                            if let options = model.capabilities.resolutionOptions { Picker("Resolution", selection: text("resolution", fallback: model.capabilities.defaultResolution ?? options.first ?? "")) { ForEach(options, id: \.self) { Text($0).tag($0) } } }
                            if model.capabilities.cameraFixed == true { Toggle("Lock camera", isOn: flag("cameraFixed")) }
                            TextField("Seed (optional, 1–1000000)", text: numericText("seed")).keyboardType(.numberPad)
                        }
                    }
                    if node.type == "cast" {
                        Section("Asset") {
                            Picker("Library asset", selection: Binding(get: { node.text("assetId") }, set: { id in
                                guard let asset = library.assets.first(where: { $0.stillIds.first == id }), var updated = self.node else { return }; updated.data.merge(["assetId": .string(id), "name": .string(asset.name), "handle": .string(asset.handle), "kind": .string(asset.kind), "url": .string(asset.urls.first ?? SATImagineMediaPath.path(id: id))], uniquingKeysWith: { _, value in value }); state.update(updated)
                            })) { Text("Choose asset").tag(""); if !node.text("assetId").isEmpty, !library.assets.contains(where: { $0.stillIds.first == node.text("assetId") }) { Text(node.text("name").isEmpty ? "Saved reference" : node.text("name")).tag(node.text("assetId")) }; ForEach(library.assets) { asset in if let still = asset.stillIds.first { Text(asset.name).tag(still) } } }
                            if !node.text("url").isEmpty { ImagineStillThumbnail(path: node.text("url"), context: context).frame(height: 150) }
                        }
                    }
                    if ["camera", "custom"].contains(node.type) { Section("Camera") { Picker("Movement", selection: text("cameraId")) { Text("None").tag(""); if !node.text("cameraId").isEmpty, !library.cameras.contains(where: { $0.id == node.text("cameraId") }) { Text(node.text("cameraId")).tag(node.text("cameraId")) }; ForEach(library.cameras) { Text($0.label + ($0.requiresNativeMotion == true && $0.nativeAvailable != true ? " (unavailable)" : "")).tag($0.id).disabled($0.requiresNativeMotion == true && $0.nativeAvailable != true) } }; if node.text("cameraId") == "custom" { TextField("Camera direction (100 characters)", text: text("cameraPrompt"), axis: .vertical) } } }
                    if ["moodboard", "custom"].contains(node.type) { Section("Look") { Picker("Look", selection: text("lookId")) { Text("None").tag(""); if !node.text("lookId").isEmpty, !library.looks.contains(where: { $0.id == node.text("lookId") }) { Text(node.text("lookId")).tag(node.text("lookId")) }; ForEach(library.looks) { Text($0.label).tag($0.id) } } } }
                    if node.type == "mix" { Section("Mix") { Picker("Kind", selection: text("mixKind", fallback: "look")) { Text("Look").tag("look"); Text("Prompt").tag("prompt"); Text("Camera").tag("camera") } } }
                    if node.type == "custom" { Section("Custom node") { Picker("Operator", selection: text("operator", fallback: "bundle")) { ForEach(["bundle", "mix-look", "mix-prompt", "mix-camera"], id: \.self) { Text($0).tag($0) } } } }
                    Section("Connections") {
                        if state.graph.inputs(node, models: models).isEmpty { Text("This node supplies values to other nodes.").font(.satCaption) }
                        ForEach(state.graph.inputs(node, models: models), id: \.self) { input in connection(node, input: input) }
                        // Keep incompatible pre-existing wires visible so a model change never silently loses inputs.
                        ForEach(state.graph.edges.filter { $0.target == node.id && !state.graph.inputs(node, models: models).contains($0.targetHandle ?? "") }) { edge in Button("Disconnect unsupported " + (edge.targetHandle ?? "input")) { state.edit { $0.edges.removeAll { $0.id == edge.id } } } }
                    }
                    if node.type == "shot" {
                        Section {
                            if let job = jobs.first(where: { $0.id == node.text("jobId") }), job.status == "completed" { Button("View result") { dismiss(); onView(job) } }
                            if state.uncertainShots.contains(node.id) { Text("The previous generation is unconfirmed. Check the Composer gallery before making another shot.").foregroundStyle(theme.palette.danger) }
                            Button(state.busy ? "Generating…" : "Generate shot") { Task { await state.run(node.id, models: models, looks: library.looks, cameras: library.cameras, ctx: context, onJob: onJob) } }.disabled(!state.editable || state.uncertainShots.contains(node.id) || ["queued", "running", "unconfirmed"].contains(node.text("status")) || (try? SATImagineGraphWiring.plan(graph: state.graph, shotID: node.id, models: models, looks: library.looks, cameras: library.cameras)) == nil)
                            if let issue = planIssue(node) { Text(issue).font(.satCaption) }
                            if !node.text("status").isEmpty { Text(node.text("status").capitalized).font(.satCaption) }
                        }
                    }
                    if let error = state.error { Section { Text(error).foregroundStyle(theme.palette.danger) } }
                    Section { Button("Delete node", role: .destructive) { deleting = true } }
                }
            }.disabled(!state.editable || !context.allowed())
                .navigationTitle(node?.label ?? "Node").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(state.busy) } }
                .interactiveDismissDisabled(state.busy)
                .confirmationDialog("Delete node and its connections?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete node", role: .destructive) { state.remove(editingSource ?? nodeID); dismiss() } }
        }.tint(theme.palette.text).opacity(context.allowed() ? 1 : 0).allowsHitTesting(context.allowed()).overlay { if !context.allowed() { SATStudioAccessPlaceholder() } }
    }
    private func text(_ key: String, fallback: String = "") -> Binding<String> { Binding(get: { guard let node else { return fallback }; return node.text(key).isEmpty ? fallback : node.text(key) }, set: { value in guard var node else { return }; node.data[key] = .string(value); state.update(node) }) }
    private func integer(_ key: String, fallback: Int) -> Binding<Int> { Binding(get: { node?.integer(key) ?? fallback }, set: { value in guard var node else { return }; node.data[key] = .number(Double(value)); state.update(node) }) }
    private func numericText(_ key: String) -> Binding<String> { Binding(get: { node?.integer(key).map(String.init) ?? "" }, set: { value in guard var node else { return }; if value.isEmpty { node.data.removeValue(forKey: key) } else if let number = Int(value), (1...1_000_000).contains(number) { node.data[key] = .number(Double(number)) }; state.update(node) }) }
    private func flag(_ key: String) -> Binding<Bool> { Binding(get: { node?.flag(key) ?? false }, set: { value in guard var node else { return }; node.data[key] = .bool(value); state.update(node) }) }
    private func planIssue(_ node: SATImagineGraph.Node) -> String? { do { _ = try SATImagineGraphWiring.plan(graph: state.graph, shotID: node.id, models: models, looks: library.looks, cameras: library.cameras); return nil } catch { return UserFacingError.message(for: error) } }
    private func connection(_ node: SATImagineGraph.Node, input: String) -> some View {
        var choices: [ImagineWireChoice] = []
        for source in state.graph.nodes {
            for output in state.graph.outputs(source, models: models) where state.graph.accepts(source: source, output: output, target: node, input: input, models: models) {
                choices.append(ImagineWireChoice(id: source.id + ":" + output, source: source, output: output))
            }
        }
        let edge = state.graph.edges.first { $0.target == node.id && $0.targetHandle == input }
        let value = edge.map { $0.source + ":" + ($0.sourceHandle ?? "") } ?? ""
        return Picker(input.capitalized, selection: Binding(get: { value }, set: { chosen in let wire = choices.first { $0.id == chosen }; state.edit { $0.connect(source: wire?.source, output: wire?.output, target: node, input: input) } })) {
            Text("None").tag("")
            if !value.isEmpty, !choices.contains(where: { $0.id == value }) { Text("Existing wire (incompatible)").tag(value) }
            ForEach(choices) { wire in Text(wire.source.label + " · " + wire.output).tag(wire.id) }
        }
    }
}
private struct ImagineWireChoice: Identifiable { let id: String; let source: SATImagineGraph.Node; let output: String }
