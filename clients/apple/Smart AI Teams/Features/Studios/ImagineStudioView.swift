import SwiftUI
import PhotosUI
import AVKit
import ImageIO

struct ImagineStudioView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    @State private var models: [SATImagineModel] = []
    @State private var jobs: [SATImagineJob] = []
    @State private var loading = true
    @State private var error: String?
    @State private var composerTarget: ImagineComposerTarget?
    @State private var savingAsset: SATImagineJob?
    @State private var viewing: SATImagineJob?
    @State private var request = UUID()
    private var current: Bool { !Task.isCancelled && canUse() && scope == SATWorkspaceScope(session: session) }

    @State private var surface = "composer"
    private var graphState: SATImagineGraphState { SATImagineWorkspaceMemory.graph(scope) }
    private var library: SATImagineLibraryState { SATImagineWorkspaceMemory.library(scope) }
    private var context: SATImagineContext { SATImagineContext(scope: scope, api: session.makeTenantAPI()?.studio, allowed: { canUse() && scope == SATWorkspaceScope(session: session) }, denied: onDenied) }
    var body: some View {
        VStack(spacing: 0) {
            Picker("Imagine section", selection: $surface) {
                Text("Composer").tag("composer")
                Text("Generations").tag("generations")
                Text("Graph").tag("graph")
                Text("Assets").tag("assets")
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
            Group {
                switch surface {
                case "graph": ImagineGraphView(state: graphState, library: library, models: models, jobs: jobs, context: context, onJob: addJob, onView: { viewing = $0 })
                case "assets": ImagineAssetsView(library: library, graph: graphState, jobs: jobs, context: context, onUse: { asset in composerTarget = ImagineComposerTarget(job: nil, useInitialImage: false, asset: asset) }, onGraph: { surface = "graph" })
                default: gallery
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await load()
            await library.load(context)
            await graphState.load(context, model: models.first(where: \.available)?.id ?? models.first?.id ?? "")
        }
        .onChange(of: jobs, initial: true) { _, values in graphState.applyJobs(values) }
        .task(id: jobs.contains(where: \.pending)) {
            while !Task.isCancelled, jobs.contains(where: \.pending) {
                try? await Task.sleep(for: .seconds(5))
                guard current, scenePhase == .active else { continue }
                await refreshPending()
            }
        }
        .sheet(item: $composerTarget) { target in composer(target) }
        .sheet(item: $savingAsset) { job in
            ImagineAssetEditor(library: library, jobs: jobs, context: context, board: false)
                .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(item: $viewing) { job in
            NavigationStack {
                if canUse() { ImagineResultView(job: job, scope: scope, canUse: canUse, onDenied: onDenied) }
                else { SATStudioAccessPlaceholder() }
            }.satModalEnvironments(session: session, theme: theme)
        }
    }

    private func addJob(_ result: SATImagineJob) {
        guard current else { return }
        if session.usePreviewData { SATStudioPreview.addJob(result, scope: scope) }
        jobs.removeAll { $0.id == result.id }; jobs.insert(result, at: 0)
    }
    private var gallery: some View {
        Group {
            if loading && jobs.isEmpty { SATShimmerStack(rows: 4) }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if let error {
                            Text(error).font(.satCaption).foregroundStyle(theme.palette.danger)
                            Button("Retry") { Task { await load() } }
                        }
                        HStack {
                            Spacer()
                            Button { composerTarget = ImagineComposerTarget(job: nil, useInitialImage: false) } label: { Label("Create", systemImage: "plus") }
                                .disabled(models.isEmpty || !canUse())
                        }
                        if jobs.isEmpty {
                            SATEmptyState(icon: "sparkles", title: "Make something new", message: "Create an image or video, or use a still as the starting point for an edit.")
                        }
                        if surface == "composer", !jobs.isEmpty {
                            Text("Recent Generations").font(.headline).frame(maxWidth: .infinity)
                        }
                        ForEach(surface == "composer" ? Array(jobs.prefix(4)) : jobs) { job in
                            SATCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text(job.status.replacingOccurrences(of: "_", with: " ").capitalized).font(.satCaption.weight(.semibold))
                                        Spacer()
                                        Text(models.first { $0.id == job.modelId }?.label ?? job.modelId).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                    }
                                    if job.status == "completed" {
                                        ImaginePreviewView(path: SATImagineMediaPath.path(id: job.id), kind: job.isImage ? .image : .video, context: context)
                                            .frame(maxWidth: .infinity).frame(height: 160).clipped()
                                    }
                                    Text(job.prompt).font(.satBody).lineLimit(4)
                                    if let failure = job.error { Text(failure).font(.satCaption).foregroundStyle(theme.palette.danger) }
                                    HStack {
                                        if job.status == "completed" {
                                            Button("View result") { viewing = job }
                                            if job.isImage {
                                                Menu("Use image") {
                                                    Button("Edit image") { composerTarget = ImagineComposerTarget(job: job, useInitialImage: true) }
                                                    Button("Save to Assets") { library.beginFromJob(job); savingAsset = job }.disabled(!library.editable)
                                                }
                                            }
                                        } else if job.status == "unconfirmed" {
                                            Text("Outcome unconfirmed. Refresh before starting another generation.").font(.satCaption)
                                        }
                                        Spacer()
                                        Button("Reuse prompt") { composerTarget = ImagineComposerTarget(job: job, useInitialImage: false) }
                                    }.font(.satCaption.weight(.semibold))
                                }
                            }
                        }
                    }.foregroundStyle(theme.palette.text).padding(16).satFloatingTabBarContentInset(extra: 12)
                }.refreshable { await load() }
            }
        }
    }

    private func composer(_ target: ImagineComposerTarget) -> some View {
        ImagineComposerView(models: models, jobs: jobs, initial: target.job, useInitialImage: target.useInitialImage, assets: library.assets, initialAsset: target.asset, scope: scope, canUse: canUse, onDenied: onDenied) { result in
            if session.usePreviewData { SATStudioPreview.addJob(result, scope: scope) }
            jobs.removeAll { $0.id == result.id }; jobs.insert(result, at: 0)
        }
        .opacity(canUse() ? 1 : 0).allowsHitTesting(canUse()).accessibilityHidden(!canUse())
        .overlay { if !canUse() { SATStudioAccessPlaceholder() } }
        .satModalEnvironments(session: session, theme: theme)
    }

    @MainActor private func load() async {
        guard current else { return }
        let token = UUID(); request = token; loading = true; error = nil
        defer { if request == token { loading = false } }
        if session.usePreviewData { models = SATStudioPreview.models; jobs = SATStudioPreview.allJobs(scope: scope); return }
        guard let api = session.makeTenantAPI()?.studio else { error = "Workspace not connected"; return }
        async let modelResult = SATWorkflowAccessRead.result(operation: { try await api.imagineModels() }, onDenied: { if current { onDenied() } })
        async let jobResult = SATWorkflowAccessRead.result(operation: { try await api.imagineJobs() }, onDenied: { if current { onDenied() } })
        let (m, j) = await (modelResult, jobResult)
        guard current, request == token else { return }
        do { models = try m.get(); jobs = try j.get() }
        catch { self.error = UserFacingError.message(for: error) }
    }
    @MainActor private func refreshPending() async {
        guard current, !session.usePreviewData, let api = session.makeTenantAPI()?.studio else { return }
        for job in jobs.filter(\.pending) {
            guard current else { return }
            do {
                let updated = try await api.imagineJob(job.id)
                guard current else { return }
                if let index = jobs.firstIndex(where: { $0.id == updated.id }) { jobs[index] = updated }
            } catch {
                guard current else { return }
                if (error as? APIError)?.statusCode == 403 { onDenied(); return }
                self.error = "Couldn’t refresh generation status. Pull to refresh."
            }
        }
    }
}

private struct ImagineComposerTarget: Identifiable {
    let id = UUID()
    let job: SATImagineJob?
    let useInitialImage: Bool
    var asset: SATImagineAsset? = nil
}

private struct ImagineComposerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let models: [SATImagineModel]
    let jobs: [SATImagineJob]
    let initial: SATImagineJob?
    let useInitialImage: Bool
    let assets: [SATImagineAsset]
    let initialAsset: SATImagineAsset?
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    var onCreated: (SATImagineJob) -> Void
    @State private var prompt = ""
    @State private var modelID = ""
    @State private var aspect = "1:1"
    @State private var duration = 5
    @State private var resolution = ""
    @State private var frames: [String: String] = [:]
    @State private var photo: PhotosPickerItem?
    @State private var photoRole = "reference"
    @State private var working = false
    @State private var uploading = false
    @State private var uncertain = false
    @State private var draftClosed = false
    @State private var error: String?
    private var draftKey: String { (initial?.id ?? initialAsset?.id ?? "new") + (useInitialImage ? ":edit" : ":create") }
    private var draft: SATImagineDraft { SATImagineDraft(prompt: prompt, modelID: modelID, aspect: aspect, duration: duration, resolution: resolution, frames: frames, uncertain: uncertain || working) }
    private var model: SATImagineModel? { models.first { $0.id == modelID } }
    private var frameJobs: [SATImagineJob] { jobs.filter { $0.status == "completed" && $0.isImage } }
    private var current: Bool { canUse() && scope == SATWorkspaceScope(session: session) }
    private var valid: Bool { current && !working && !uploading && !uncertain && model?.available == true && (3...4000).contains(prompt.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count) && (model?.capabilities.requiresStart != true || frames["start"] != nil) && (!useInitialImage || SATImagineInputPolicy.validEdit(roles: model?.capabilities.frames ?? [], frames: frames, requiresStart: model?.capabilities.requiresStart == true)) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Describe your idea") {
                    TextEditor(text: $prompt).frame(minHeight: 120).font(.satBody).accessibilityLabel("Imagine prompt")
                    if !assets.isEmpty {
                        Menu("Insert asset mention") {
                            ForEach(assets) { asset in Button(asset.name + " · @" + asset.handle) { prompt += (prompt.isEmpty ? "" : " ") + "@" + asset.handle } }
                        }
                    }
                    Text("\(prompt.count)/4000").font(.satCaption).foregroundStyle(theme.palette.textMuted)
                }
                Section("Model and format") {
                    Picker("Model", selection: $modelID) {
                        ForEach(models) { m in Text(m.label + (m.available ? "" : " · Unavailable")).tag(m.id) }
                    }
                    if let model {
                        Text(model.description).font(.satCaption)
                        if !model.available { Text(model.unavailableReason ?? "This model is unavailable.").foregroundStyle(theme.palette.danger) }
                        Picker("Aspect ratio", selection: $aspect) { ForEach(model.aspects, id: \.self) { Text($0).tag($0) } }
                        if let options = model.durationSecOptions.map(SATImagineInputPolicy.durations), !options.isEmpty {
                            Picker("Duration", selection: $duration) { ForEach(options, id: \.self) { Text("\($0) seconds").tag($0) } }
                        }
                        if let options = model.capabilities.resolutionOptions, !options.isEmpty {
                            Picker("Resolution", selection: $resolution) { ForEach(options, id: \.self) { Text($0).tag($0) } }
                        }
                        Text(model.byok == true ? "Uses your connected provider. Provider charges may apply." : "Uses your workspace’s generation allowance. Usage depends on the model and settings.").font(.satCaption)
                    }
                }
                if let roles = model?.capabilities.frames, !roles.isEmpty {
                    Section("Image inputs") {
                        ForEach(roles, id: \.self) { role in
                            Picker(role.capitalized + (role == "start" && model?.capabilities.requiresStart == true ? " (required)" : ""), selection: Binding(get: { frames[role] ?? "" }, set: { frames[role] = $0.isEmpty ? nil : $0 })) {
                                Text("None").tag("")
                                if let id = frames[role], !frameJobs.contains(where: { $0.id == id }) { Text("Uploaded image").tag(id) }
                                ForEach(frameJobs) { Text(String($0.prompt.prefix(50))).tag($0.id) }
                                ForEach(assets) { asset in
                                    if let id = asset.stillIds.first, !frameJobs.contains(where: { $0.id == id }) { Text(asset.name + " · @" + asset.handle).tag(id) }
                                }
                            }
                        }
                        Picker("Upload as", selection: $photoRole) { ForEach(roles, id: \.self) { Text($0.capitalized).tag($0) } }
                        PhotosPicker(selection: $photo, matching: .images) { Label(uploading ? "Uploading…" : "Choose from Photos", systemImage: "photo") }.disabled(uploading || working)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(theme.palette.danger) } }
                if uncertain {
                    Section {
                        Text("The result was not confirmed. Check your gallery before starting another generation; it may still complete.")
                        Button("Close and check gallery") { dismiss() }
                    }
                }
                if useInitialImage && !frames.values.contains(where: { !$0.isEmpty }) { Section { Text("Choose an image input to edit.").font(.satCaption) } }
                Section { Button(working ? "Generating…" : "Generate") { Task { await generate() } }.disabled(!valid) }
            }
            .disabled(working || uploading)
            .tint(theme.palette.text)
            .navigationTitle(useInitialImage ? "Edit in Imagine" : "Create in Imagine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { draftClosed = true; SATStudioDraftMemory.clearImage(draftKey, scope: scope); dismiss() }.disabled(working || uploading) } }
            .interactiveDismissDisabled(working || uploading)
            .onAppear {
                guard modelID.isEmpty else { return }
                if let saved = SATStudioDraftMemory.image(draftKey, scope: scope) {
                    prompt = saved.prompt; modelID = saved.modelID; aspect = saved.aspect; duration = saved.duration; resolution = saved.resolution; frames = saved.frames; uncertain = saved.uncertain
                    return
                }
                prompt = initial?.prompt ?? initialAsset.map { "@" + $0.handle + " " } ?? ""
                modelID = models.first(where: { $0.id == initial?.modelId && $0.available })?.id ?? models.first(where: \.available)?.id ?? models.first?.id ?? ""
                resetOptions()
                if let asset = initialAsset, let id = asset.stillIds.first, let roles = model?.capabilities.frames, let role = roles.contains("start") ? "start" : roles.first { frames[role] = id }
                if useInitialImage, let initial, initial.isImage, initial.status == "completed", let role = model?.capabilities.frames.first { frames[role] = initial.id }
            }
            .onChange(of: modelID) { old, _ in if !old.isEmpty { resetOptions() } }
            .onChange(of: draft) { _, value in if !draftClosed { SATStudioDraftMemory.storeImage(value, key: draftKey, scope: scope) } }
            .onChange(of: photo) { _, item in Task { await upload(item) } }
        }
    }
    private func resetOptions() {
        aspect = model?.defaultAspect ?? "1:1"
        let durations = SATImagineInputPolicy.durations(model?.durationSecOptions ?? [])
        let proposed = model?.defaultDurationSec ?? 5
        duration = durations.contains(proposed) ? proposed : durations.first ?? 5
        resolution = model?.capabilities.defaultResolution ?? model?.capabilities.resolutionOptions?.first ?? ""
        let roles = model?.capabilities.frames ?? []
        frames = SATImagineInputPolicy.frames(frames, roles: roles, editSource: useInitialImage ? initial?.id : nil)
        photoRole = roles.first ?? "reference"
    }
    @MainActor private func upload(_ item: PhotosPickerItem?) async {
        guard current, !working, let item else { return }
        uploading = true; error = nil; let role = photoRole; let uploadModelID = modelID
        defer { uploading = false }
        do {
            guard let imported = try await item.loadTransferable(type: SATImaginePhotoFile.self) else { throw APIError.decode }
            defer { try? FileManager.default.removeItem(at: imported.url) }
            guard !Task.isCancelled, current else { return }
            guard let source = CGImageSourceCreateWithURL(imported.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1800, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { throw APIError.decode }
            let prepared = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.85)
            guard current, let prepared else { return }
            if session.usePreviewData { frames[role] = "preview-upload"; return }
            guard let api = session.makeTenantAPI()?.studio else { return }
            let id = try await api.uploadFrame(prepared)
            guard current else { return }
            guard SATImagineInputPolicy.acceptsUpload(modelID: uploadModelID, currentModel: model, role: role) else { self.error = "The model changed before the image was ready. Choose the image again."; return }
            frames[role] = id
        } catch { handle(error) }
    }
    @MainActor private func generate() async {
        guard valid, let model else { return }
        working = true; error = nil
        defer { working = false }
        var body = SATImagineRequest(modelId: model.id, prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), aspectRatio: aspect, durationSec: model.kind == "video" ? duration : nil, resolution: resolution.isEmpty ? nil : resolution)
        for role in model.capabilities.frames { body.setFrame(role: role, id: frames[role]) }
        if session.usePreviewData {
            draftClosed = true; SATStudioDraftMemory.clearImage(draftKey, scope: scope)
            onCreated(SATImagineJob(id: UUID().uuidString, status: "completed", modelId: model.id, prompt: body.prompt, aspectRatio: aspect, durationSec: body.durationSec, resolution: body.resolution, createdAt: SATDateFormat.encodeISO(Date()), mimeType: model.kind == "video" ? "video/mp4" : "image/jpeg", error: nil)); dismiss(); return
        }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do {
            let job = try await api.generate(body)
            guard current else { uncertain = true; SATStudioDraftMemory.storeImage(draft, key: draftKey, scope: scope); return }
            draftClosed = true; SATStudioDraftMemory.clearImage(draftKey, scope: scope)
            onCreated(job); dismiss()
        } catch {
            handle(error)
            // A transport/decode/5xx failure may have happened after admission. No automatic resubmit.
            let status = (error as? APIError)?.statusCode
            uncertain = status == nil || (status ?? 0) >= 500
        }
    }
    private func handle(_ failure: Error) {
        guard current else { return }
        if (failure as? APIError)?.statusCode == 403 { onDenied() }
        error = UserFacingError.message(for: failure)
    }
}

private struct ImagineResultView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let job: SATImagineJob
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var error: String?
    var body: some View {
        VStack(spacing: 16) {
            if session.usePreviewData { Image(systemName: job.isImage ? "photo.artframe" : "video").font(.system(size: 80)); Text("Demo result").font(.satTitle3) }
            else if let image { Image(uiImage: image).resizable().scaledToFit() }
            else if let player { VideoPlayer(player: player) }
            else if let error { Text(error); Button("Retry") { Task { await load() } } }
            else { ProgressView() }
            Text(job.prompt).font(.satCaption).padding()
        }
        .navigationTitle("Imagine result").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await load() }
        .onDisappear { player?.pause(); player = nil; if let file { try? FileManager.default.removeItem(at: file) } }
    }
    @MainActor private func load() async {
        guard canUse(), scope == SATWorkspaceScope(session: session), !session.usePreviewData, let api = session.makeTenantAPI()?.studio else { return }
        do {
            let url = try await api.imagineAsset(job.id)
            guard !Task.isCancelled, canUse(), scope == SATWorkspaceScope(session: session) else { try? FileManager.default.removeItem(at: url); return }
            if job.isImage {
                defer { try? FileManager.default.removeItem(at: url) }
                guard let value = SATImagineImage.decode(url, maxPixel: 2048) else { throw APIError.decode }; image = value
            } else { file = url; player = AVPlayer(url: url) }
        } catch {
            guard canUse(), scope == SATWorkspaceScope(session: session) else { return }
            if (error as? APIError)?.statusCode == 403 { onDenied() }
            self.error = UserFacingError.message(for: error)
        }
    }
}

private enum SATImagineImage {
    static func decode(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
