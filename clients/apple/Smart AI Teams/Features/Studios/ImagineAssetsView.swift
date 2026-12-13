import SwiftUI
import PhotosUI
import ImageIO

struct ImagineAssetsView: View {
    @Environment(\.satTheme) private var theme
    @Bindable var library: SATImagineLibraryState
    let graph: SATImagineGraphState
    let jobs: [SATImagineJob]
    let context: SATImagineContext
    var onUse: (SATImagineAsset) -> Void
    var onGraph: () -> Void
    @State private var filter = "all"
    @State private var search = ""
    @State private var editing = false
    @State private var editingBoard = false
    @State private var deletingAsset: SATImagineAsset?
    @State private var deletingBoard: SATImagineMoodboard?
    private var filtered: [SATImagineAsset] { library.assets.filter { (filter == "all" || $0.kind == filter) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.handle.localizedCaseInsensitiveContains(search)) } }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                libraryHeader
                filters
                if let error = library.error { Text(error).font(.satCaption).foregroundStyle(theme.palette.danger); Button(library.pending == nil ? "Retry" : "Check status") { Task { await library.load(context, force: true) } }.disabled(library.busy) }
                if library.pending != nil { Button("Open saved draft") { if case .board? = library.pending { editingBoard = true } else { editing = true } } }
                if library.busy && !library.loaded { ProgressView("Loading assets…") }
                else if filter == "looks" { looksList }
                else {
                    if filtered.isEmpty, library.loaded { SATEmptyState(icon: "square.stack.3d.up", title: search.isEmpty ? "Your reusable assets" : "No matching assets", message: "Save character sheets, product references, and scenes to reuse in Composer or Graph.") }
                    ForEach(filtered) { asset in assetCard(asset) }
                }
            }.padding(16).foregroundStyle(theme.palette.text).satFloatingTabBarContentInset(extra: 12)
        }.refreshable { await library.load(context, force: true) }
        .task { await library.load(context) }
        .sheet(isPresented: $editing) { ImagineAssetEditor(library: library, jobs: jobs, context: context, board: false) }
        .sheet(isPresented: $editingBoard) { ImagineAssetEditor(library: library, jobs: jobs, context: context, board: true) }
        .confirmationDialog("Delete asset?", isPresented: Binding(get: { deletingAsset != nil }, set: { if !$0 { deletingAsset = nil } }), titleVisibility: .visible) { Button("Delete asset", role: .destructive) { if let asset = deletingAsset { Task { await library.delete(asset.id, board: false, ctx: context) } }; deletingAsset = nil } } message: { Text("This removes the library entry. Existing generations are kept.") }
        .confirmationDialog("Delete moodboard?", isPresented: Binding(get: { deletingBoard != nil }, set: { if !$0 { deletingBoard = nil } }), titleVisibility: .visible) { Button("Delete moodboard", role: .destructive) { if let board = deletingBoard { Task { await library.delete(board.id, board: true, ctx: context) } }; deletingBoard = nil } }
    }
    private var libraryHeader: some View {
        HStack {
            TextField("Search assets", text: $search).textFieldStyle(.roundedBorder).accessibilityLabel("Search Imagine assets")
            Menu {
                Button("Asset") { library.begin(nil); editing = true }
                Button("Moodboard") { library.beginBoard(nil); editingBoard = true }
            } label: { Label("New", systemImage: "plus") }.disabled(!library.editable)
        }
    }
    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterButton("all", "All"); filterButton("cast", "Cast"); filterButton("prop", "Props"); filterButton("scene", "Scenes"); filterButton("looks", "Looks")
            }
        }
    }
    private func filterButton(_ id: String, _ label: String) -> some View {
        Button { filter = id } label: { Text(label).font(.satCaption.weight(.semibold)).padding(.horizontal, 15).padding(.vertical, 10).background(filter == id ? theme.palette.primary.opacity(0.2) : theme.palette.surface, in: Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(filter == id ? .isSelected : [])
    }
    private var looksList: some View {
        Group {
            ForEach(library.boards.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { board in boardCard(board) }
            ForEach(library.looks.filter { search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) }) { look in lookCard(look) }
        }
    }
    private func boardCard(_ board: SATImagineMoodboard) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(board.name).font(.satHeadline)
                Text("Moodboard · \(board.assetIds.count) stills").font(.satCaption)
                if let path = board.urls.first { ImagineStillThumbnail(path: path, context: context).frame(height: 130) }
                HStack { Button("Edit") { library.beginBoard(board); editingBoard = true }; Spacer(); Button("Delete", role: .destructive) { deletingBoard = board } }.disabled(!library.editable)
            }
        }
    }
    private func lookCard(_ look: SATImagineLook) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 10) {
                Label(look.label, systemImage: "paintpalette").font(.satHeadline)
                Text(look.hint).font(.satCaption)
                Button("Add look to Graph") {
                    if let id = graph.add(type: "moodboard", model: ""), var node = graph.graph.nodes.first(where: { $0.id == id }) {
                        node.data["lookId"] = .string(look.id); node.data["label"] = .string(look.label); graph.update(node); onGraph()
                    }
                }.disabled(!graph.editable)
            }
        }
    }
    private func assetCard(_ asset: SATImagineAsset) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 12) {
                if let path = asset.urls.first { ImagineStillThumbnail(path: path, context: context).frame(height: 150) }
                HStack { Text(asset.name).font(.satHeadline); Spacer(); Text(asset.kind.capitalized).font(.satCaption).foregroundStyle(theme.palette.textMuted) }
                Text("@" + asset.handle).font(.satCaption).textSelection(.enabled)
                if let notes = asset.notes, !notes.isEmpty { Text(notes).font(.satCaption).lineLimit(3) }
                ViewThatFits(in: .horizontal) { HStack { actions(asset) }; VStack(alignment: .leading, spacing: 12) { actions(asset) } }.font(.satCaption.weight(.semibold))
            }
        }
    }
    @ViewBuilder private func actions(_ asset: SATImagineAsset) -> some View {
        Button { onUse(asset) } label: { Text("Use in Composer").frame(minHeight: 44) }
        Button { _ = graph.add(type: "cast", model: "", asset: asset); onGraph() } label: { Text("Add to Graph").frame(minHeight: 44) }.disabled(!graph.editable)
        Menu { Button("Edit asset") { library.begin(asset); editing = true }; Button("Delete", role: .destructive) { deletingAsset = asset } } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }.disabled(!library.editable).accessibilityLabel("Options for " + asset.name)
    }
}

struct ImagineAssetEditor: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var library: SATImagineLibraryState
    let jobs: [SATImagineJob]
    let context: SATImagineContext
    let board: Bool
    @State private var photo: PhotosPickerItem?
    @State private var uploading = false
    @State private var error: String?
    @State private var showStills = false
    @State private var confirmTraining = false
    @State private var discardDraft = false
    private var count: Int { board ? library.boardDraft.assetIds.count : library.assetDraft.stillIds.count }
    private var maximum: Int { board ? 80 : 12 }
    private var editable: Bool { library.editable && !uploading && context.allowed() }
    var body: some View {
        NavigationStack {
            Form {
                Section(board ? "Moodboard" : "Asset") {
                    Text("Your draft is kept when you tap Done. Save it or discard it explicitly.").font(.satCaption)
                    TextField("Name (48 characters)", text: board ? $library.boardDraft.name : $library.assetDraft.name)
                    if !board {
                        Picker("Kind", selection: $library.assetDraft.kind) { Text("Cast").tag("cast"); Text("Prop").tag("prop"); Text("Scene").tag("scene") }
                        TextField("Handle (optional)", text: $library.assetDraft.handle).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Identity notes (400 characters)", text: $library.assetDraft.notes, axis: .vertical).lineLimit(3...6)
                        Text("Mention @handle in a prompt to keep this asset consistent.").font(.satCaption)
                    } else { Text("Choose 20–80 distinct stills to train a look. Provider charges may apply when training.").font(.satCaption) }
                }.disabled(!editable)
                Section("Stills · \(count)/\(maximum)") {
                    ForEach(Array(stillIDs.enumerated()), id: \.element) { index, id in
                        HStack {
                            ImagineStillThumbnail(path: path(id), context: context).frame(width: 80, height: 65)
                            Text("Still \(index + 1)").font(.satCaption)
                            Spacer()
                            Button(role: .destructive) { remove(id) } label: { Image(systemName: "minus.circle") }.accessibilityLabel("Remove still \(index + 1)").disabled(!editable)
                        }
                    }
                    Button("Choose workspace stills") { showStills = true }.disabled(!editable || count >= maximum)
                    PhotosPicker(selection: $photo, matching: .images) { Label(uploading ? "Uploading…" : "Choose from Photos", systemImage: "photo") }.disabled(!editable || count >= maximum)
                }
                if board, library.editingBoardID != nil { Section { Toggle("Retrain with these stills", isOn: Binding(get: { library.boardDraft.retrain == true }, set: { library.boardDraft.retrain = $0 })).disabled(!editable) } }
                if let error = error ?? library.error { Section { Text(error).foregroundStyle(theme.palette.danger) } }
                if library.pending != nil { Section { Text("The last change may have completed. Check status before saving again."); Button("Check status") { Task { await library.load(context, force: true) } }.disabled(library.busy || uploading) } }
                Section {
                    Button(library.busy ? "Saving…" : board ? library.editingBoardID == nil || library.boardDraft.retrain == true ? "Train look" : "Save moodboard" : "Save asset") {
                        if board && (library.editingBoardID == nil || library.boardDraft.retrain == true) { confirmTraining = true }
                        else { Task { await save() } }
                    }.disabled(!editable || (board ? !((library.editingBoardID == nil || library.boardDraft.retrain == true ? 20 : 0)...80).contains(count) || !(1...48).contains(SATImagineText.name(library.boardDraft.name).utf16.count) : !library.assetDraft.valid))
                }
                Section { Button("Discard draft", role: .destructive) { discardDraft = true }.disabled(!editable) }
            }.navigationTitle(board ? "Moodboard" : library.editingID == nil ? "New asset" : "Edit asset").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(library.busy || uploading) } }
                .interactiveDismissDisabled(library.busy || uploading)
                .sheet(isPresented: $showStills) { ImagineStillPicker(jobs: jobs, library: library, selected: stillIDs, maximum: maximum, context: context) { ids in if board { library.boardDraft.assetIds = ids } else { library.assetDraft.stillIds = ids } } }
                .onChange(of: photo) { _, value in Task { await upload(value) } }
                .confirmationDialog("Discard these unsaved edits?", isPresented: $discardDraft, titleVisibility: .visible) { Button("Discard draft", role: .destructive) { if board { library.discardBoardDraft() } else { library.discardAssetDraft() }; dismiss() } }
                .confirmationDialog("Train this look?", isPresented: $confirmTraining, titleVisibility: .visible) { Button("Train look") { Task { await save() } } } message: { Text("Training uses your connected provider. Provider charges may apply. An unconfirmed request will not be retried automatically.") }
        }.tint(theme.palette.text).opacity(context.allowed() ? 1 : 0).allowsHitTesting(context.allowed()).overlay { if !context.allowed() { SATStudioAccessPlaceholder() } }
    }
    private var stillIDs: [String] { board ? library.boardDraft.assetIds : library.assetDraft.stillIds }
    private func path(_ id: String) -> String { library.assets.first { $0.stillIds.contains(id) }.flatMap { asset in asset.stillIds.firstIndex(of: id).flatMap { asset.urls.indices.contains($0) ? asset.urls[$0] : nil } } ?? library.boards.first { $0.assetIds.contains(id) }.flatMap { row in row.assetIds.firstIndex(of: id).flatMap { row.urls.indices.contains($0) ? row.urls[$0] : nil } } ?? SATImagineMediaPath.path(id: id, uploaded: id.hasPrefix("upl_")) }
    private func remove(_ id: String) { if board { library.boardDraft.assetIds.removeAll { $0 == id } } else { library.assetDraft.stillIds.removeAll { $0 == id } } }
    private func save() async { guard editable else { return }; let saved = board ? await library.saveBoard(context) : await library.saveAsset(context); if saved { dismiss() } }
    private func upload(_ item: PhotosPickerItem?) async {
        guard let item, editable, count < maximum else { return }; uploading = true; error = nil; defer { uploading = false; photo = nil }
        do {
            guard let file = try await item.loadTransferable(type: SATImaginePhotoFile.self) else { throw APIError.decode }; defer { try? FileManager.default.removeItem(at: file.url) }
            try context.check()
            guard let source = CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1800, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary), let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { throw APIError.decode }
            let id: String
            if context.scope.preview { id = "demo-upload-" + UUID().uuidString }
            else { guard let api = context.api else { throw APIError.invalidURL }; try context.check(); id = try await api.uploadFrame(data) }
            try context.check(); guard count < maximum else { return }
            if board { library.boardDraft.assetIds.append(id) } else { library.assetDraft.stillIds.append(id) }
        } catch { context.report(error); self.error = UserFacingError.message(for: error) }
    }
}

private struct ImagineStillPicker: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let jobs: [SATImagineJob]; let library: SATImagineLibraryState; let selected: [String]; let maximum: Int; let context: SATImagineContext
    var save: ([String]) -> Void
    @State private var selection: [String] = []
    private var choices: [(String, String, String)] {
        var result = jobs.filter { $0.status == "completed" && $0.isImage }.map { ($0.id, String($0.prompt.prefix(70)), SATImagineMediaPath.path(id: $0.id)) }
        var seen = Set(result.map { $0.0 })
        for row in library.assets { for (i, id) in row.stillIds.enumerated() where seen.insert(id).inserted { result.append((id, row.name, row.urls.indices.contains(i) ? row.urls[i] : SATImagineMediaPath.path(id: id))) } }
        for row in library.boards { for (i, id) in row.assetIds.enumerated() where seen.insert(id).inserted { result.append((id, row.name, row.urls.indices.contains(i) ? row.urls[i] : SATImagineMediaPath.path(id: id))) } }
        return result
    }
    var body: some View {
        NavigationStack {
            List {
                if choices.isEmpty { Text("Completed stills and saved asset references appear here.") }
                ForEach(choices, id: \.0) { row in
                    HStack {
                        ImagineStillThumbnail(path: row.2, context: context).frame(width: 65, height: 60)
                        Button { if selection.contains(row.0) { selection.removeAll { $0 == row.0 } } else if selection.count < maximum { selection.append(row.0) } } label: {
                            HStack { Text(row.1).font(.satCaption); Spacer(); Image(systemName: selection.contains(row.0) ? "checkmark.circle.fill" : "circle") }.frame(minHeight: 60).contentShape(Rectangle())
                        }.buttonStyle(.borderless).disabled(!selection.contains(row.0) && selection.count >= maximum).accessibilityLabel(row.1 + (selection.contains(row.0) ? ", selected" : ""))
                    }
                }
            }.navigationTitle("Choose stills · \(selection.count)/\(maximum)").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Done") { if context.allowed() { save(selection) }; dismiss() } } }
                .onAppear { selection = selected }
        }.tint(theme.palette.text).opacity(context.allowed() ? 1 : 0).allowsHitTesting(context.allowed()).overlay { if !context.allowed() { SATStudioAccessPlaceholder() } }
    }
}

struct ImagineStillThumbnail: View {
    let path: String
    let context: SATImagineContext
    var body: some View { ImaginePreviewView(path: path, kind: .image, context: context) }
}
