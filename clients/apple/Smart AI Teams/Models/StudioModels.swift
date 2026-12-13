import Foundation

struct SATImagineCapabilities: Decodable, Equatable {
    var frames: [String]
    var requiresStart: Bool
    var resolutionOptions: [String]?
    var defaultResolution: String?
    var cameraFixed: Bool?
    var enhancePrompt: Bool?
}
struct SATImagineModel: Decodable, Identifiable, Equatable {
    let id: String
    let label: String
    let kind: String
    let description: String
    let available: Bool
    let unavailableReason: String?
    let byok: Bool?
    let requestUnits: Int?
    let defaultAspect: String
    let aspects: [String]
    let defaultDurationSec: Int?
    let durationSecOptions: [Int]?
    let capabilities: SATImagineCapabilities
}
struct SATImagineJob: Decodable, Identifiable, Equatable {
    let id: String
    let status: String
    let modelId: String
    let prompt: String
    let aspectRatio: String
    let durationSec: Int?
    let resolution: String?
    let createdAt: String
    let mimeType: String?
    let error: String?
    var pending: Bool { status == "queued" || status == "running" }
    var isImage: Bool { mimeType?.hasPrefix("image/") == true }
}
struct SATImagineRequest: Encodable, Equatable {
    var modelId: String
    var prompt: String
    var aspectRatio: String
    var durationSec: Int?
    var resolution: String?
    var referenceAssetId: String?
    var sourceAssetId: String?
    var startAssetId: String?
    var endAssetId: String?

    var cameraFixed: Bool?
    var enhancePrompt: Bool?
    var cameraId: String?
    var cameraMixId: String?
    var cameraPrompt: String?
    var cameraMixPrompt: String?
    var lookId: String?
    var lookPrompt: String?
    var seed: Int?

    mutating func setFrame(role: String, id: String?) {
        switch role {
        case "reference": referenceAssetId = id
        case "source": sourceAssetId = id
        case "start": startAssetId = id
        case "end": endAssetId = id
        default: break
        }
    }
}
struct SATImagineModelsResponse: Decodable { let ok: Bool; let models: [SATImagineModel] }
struct SATImagineJobsResponse: Decodable { let ok: Bool; let jobs: [SATImagineJob] }
struct SATImagineJobResponse: Decodable { let ok: Bool; let job: SATImagineJob }
struct SATImagineUploadResponse: Decodable {
    struct Upload: Decodable { let id: String }
    let ok: Bool
    let upload: Upload
}
struct SATBuildProject: Decodable, Identifiable, Equatable {
    let id: String
    let sitesPath: String
    let title: String
    let agentIds: [String]
    var root: String? { SATBuildPaths.root(sitesPath) }
}
struct SATBuildRegistryResponse: Decodable { let ok: Bool; let builds: [SATBuildProject] }
struct SATBuildAssistResponse: Decodable { let ok: Bool; let reply: String }
