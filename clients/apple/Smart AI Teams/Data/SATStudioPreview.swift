import Foundation

enum SATStudioPreview {
    static let models = [
        SATImagineModel(id: "demo-image", label: "Image studio", kind: "image", description: "Create a new still or edit a reference image.", available: true, unavailableReason: nil, byok: false, requestUnits: 1, defaultAspect: "1:1", aspects: ["1:1", "16:9", "9:16"], defaultDurationSec: nil, durationSecOptions: nil, capabilities: SATImagineCapabilities(frames: ["reference"], requiresStart: false)),
        SATImagineModel(id: "demo-video", label: "Video studio", kind: "video", description: "Make a clip from your prompt and a starting still.", available: true, unavailableReason: nil, byok: false, requestUnits: 2, defaultAspect: "16:9", aspects: ["16:9", "9:16"], defaultDurationSec: 5, durationSecOptions: [5, 10], capabilities: SATImagineCapabilities(frames: ["start", "end"], requiresStart: true))
    ]
    static let jobs = [SATImagineJob(id: "demo-still", status: "completed", modelId: "demo-image", prompt: "A calm workspace with warm afternoon light", aspectRatio: "1:1", durationSec: nil, resolution: nil, createdAt: SATDateFormat.encodeISO(Date()), mimeType: "image/jpeg", error: nil), SATImagineJob(id: "demo-video", status: "completed", modelId: "demo-video", prompt: "A quiet landscape in motion · local demo clip", aspectRatio: "16:9", durationSec: 1, resolution: nil, createdAt: SATDateFormat.encodeISO(Date()), mimeType: "video/mp4", error: nil)]
    static let projects = [SATBuildProject(id: "demo-site", sitesPath: "launch-page", title: "Launch page", agentIds: ["main"])]
    static let fileContents = ["index.html": SATBuildPaths.starter(title: "Launch page"), "style.css": "body { color: #202820; }\n"]
    private static var editedFiles: [SATWorkspaceScope: [String: String]] = [:]
    private static var createdProjects: [SATWorkspaceScope: [SATBuildProject]] = [:]
    private static var createdJobs: [SATWorkspaceScope: [SATImagineJob]] = [:]
    static func allProjects(scope: SATWorkspaceScope) -> [SATBuildProject] { (createdProjects[scope] ?? []) + projects }
    static func allJobs(scope: SATWorkspaceScope) -> [SATImagineJob] { (createdJobs[scope] ?? []) + jobs }
    static func addJob(_ job: SATImagineJob, scope: SATWorkspaceScope) {
        guard scope.preview else { return }; createdJobs[scope, default: []].insert(job, at: 0)
    }
    static func create(_ project: SATBuildProject, scope: SATWorkspaceScope) {
        guard scope.preview, let root = project.root else { return }
        createdProjects[scope, default: []].insert(project, at: 0)
        write(path: root + "/index.html", content: SATBuildPaths.starter(title: project.title), scope: scope)
    }
    static func read(path: String, root: String, scope: SATWorkspaceScope) -> String {
        editedFiles[scope]?[path] ?? (root == projects.first?.root ? fileContents[path.split(separator: "/").last.map(String.init) ?? ""] : nil) ?? ""
    }
    static func write(path: String, content: String, scope: SATWorkspaceScope) {
        guard scope.preview else { return }; editedFiles[scope, default: [:]][path] = content
    }
    static func files(root: String, directory: String, scope: SATWorkspaceScope) -> [FSEntry] {
        var names = Set(root == projects.first?.root ? Array(fileContents.keys) : [])
        for path in (editedFiles[scope] ?? [:]).keys where path.hasPrefix(directory + "/") {
            let suffix = String(path.dropFirst(directory.count + 1)); if !suffix.contains("/") { names.insert(suffix) }
        }
        return names.sorted().map { FSEntry(name: $0, path: directory + "/" + $0, kind: "file", bytes: nil, updatedAt: nil) }
    }
}
