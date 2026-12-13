import SwiftUI

/// All Imagine surfaces share cache identity, access checks and presentation.
struct ImaginePreviewView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let path: String
    let kind: SATImaginePreviewKey.Kind
    let context: SATImagineContext
    @State private var loaded: (key: SATImaginePreviewKey, image: UIImage)?
    @State private var failure = false
    @State private var retry = 0
    private var key: SATImaginePreviewKey { SATImaginePreviewKey(scope: context.scope, path: path, kind: kind) }
    private var available: Bool { context.allowed() && (context.scope.preview || context.api != nil) }
    private var image: UIImage? {
        guard context.allowed(), SATImagineMediaPath.valid(path) else { return nil }
        return loaded?.key == key ? loaded?.image : SATImaginePreviewCache.shared.cached(key)
    }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(.secondary.opacity(0.1))
            if let image {
                Image(uiImage: image).resizable().scaledToFit().transition(.opacity)
                if kind == .video {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Label("Video", systemImage: "video.fill").font(.satCaption.weight(.semibold))
                                .foregroundStyle(.white).padding(8).background(.black.opacity(0.6), in: Capsule())
                        }
                    }.padding(8).accessibilityHidden(true)
                }
            } else if failure {
                Button { retry += 1 } label: { Label("Retry preview", systemImage: "arrow.clockwise").labelStyle(.iconOnly).font(.satBody).frame(minWidth: 44, minHeight: 44) }.buttonStyle(.borderless)
            } else {
                Image(systemName: kind == .video ? "play.rectangle" : "photo").font(.largeTitle).foregroundStyle(.secondary)
            }
        }.clipped()
            .accessibilityElement(children: failure ? .contain : .ignore)
            .accessibilityLabel(kind == .video ? "Video preview" : "Image preview")
            .task(id: "\(key.digest)-\(retry)-\(available)") { await load() }
    }
    @MainActor private func load() async {
        failure = false
        let began = ContinuousClock.now
        let requestID = UUID().uuidString
        let requestedKey = key
        let flags = ["available": String(available), "current": String(context.current), "path_valid": String(SATImagineMediaPath.valid(path)), "kind": kind.rawValue, "key": String(requestedKey.digest.prefix(12)), "memory_hit": String(SATImaginePreviewCache.shared.cached(requestedKey) != nil)]
        await trace("start", request: requestID, began: began, fields: flags)
        guard available, context.current, SATImagineMediaPath.valid(path) else {
            await trace("skipped", request: requestID, began: began, fields: ["available": String(available), "current": String(context.current), "path_valid": String(SATImagineMediaPath.valid(path))]); return
        }
        do {
            let value = try await SATImaginePreviewCache.shared.image(for: requestedKey, allowed: { context.allowed() }) {
                try context.check()
                if context.scope.preview { return try SATImaginePreviewFixtures.copy(kind: kind) }
                guard let api = context.api else { throw CancellationError() }
                if kind == .video {
                    return try await api.imagineAsset(String(path.split(separator: "/").last ?? ""), diagnosticID: requestID)
                }
                return try await api.imagineStill(path, diagnosticID: requestID)
            }
            try context.check()
            guard requestedKey == key else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { loaded = (requestedKey, value) }
            await trace("display_ready", request: requestID, began: began, fields: ["width": String(Int(value.size.width)), "height": String(Int(value.size.height))])
        } catch is CancellationError {
            await trace("cancelled", request: requestID, began: began)
        }
        catch {
            await trace("failure", request: requestID, began: began, fields: ["code": SATAgentProfileDiagnostics.errorCode(error)])
            if context.current { failure = true; context.report(error) }
        }
    }
    private func trace(_ outcome: String, request: String, began: ContinuousClock.Instant, fields: [String: String] = [:]) async {
        let scope = context.scope.baseURL.map(SATAgentProfileDiagnostics.scope) ?? "preview"
        await SATAgentProfileDiagnostics.shared.record(stage: "imagine_preview.view", outcome: outcome, request: request, scope: scope, elapsed: SATAgentProfileDiagnostics.elapsed(since: began), fields: fields)
    }
}

/// Local fixtures keep the preview journey testable without generation calls.
enum SATImaginePreviewFixtures {
    static func copy(kind: SATImaginePreviewKey.Kind) throws -> URL {
        let ext = kind == .video ? "mp4" : "jpg"
        guard let source = Bundle.main.url(forResource: "imagine-preview", withExtension: ext) else { throw APIError.decode }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}
