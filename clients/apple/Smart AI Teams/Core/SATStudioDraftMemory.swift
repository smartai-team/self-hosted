import SwiftUI

struct SATBuildEditorDraft: Equatable {
    var content: String
    var baseline: String
    var instruction: String
    var reply: String?
    var assistantUncertain: Bool
}
struct SATImagineDraft: Equatable {
    var prompt: String
    var modelID: String
    var aspect: String
    var duration: Int
    var resolution: String
    var frames: [String: String]
    var uncertain: Bool
}

/// In-process draft recovery, partitioned by account and workspace. Never written to logs or disk.
@MainActor
enum SATStudioDraftMemory {
    private static var files: [SATWorkspaceScope: [String: SATBuildEditorDraft]] = [:]
    private static var images: [SATWorkspaceScope: [String: SATImagineDraft]] = [:]
    static func file(_ key: String, scope: SATWorkspaceScope) -> SATBuildEditorDraft? { files[scope]?[key] }
    static func storeFile(_ draft: SATBuildEditorDraft, key: String, scope: SATWorkspaceScope) { files[scope, default: [:]][key] = draft }
    static func clearFile(_ key: String, scope: SATWorkspaceScope) { files[scope]?.removeValue(forKey: key) }
    static func image(_ key: String, scope: SATWorkspaceScope) -> SATImagineDraft? { images[scope]?[key] }
    static func storeImage(_ draft: SATImagineDraft, key: String, scope: SATWorkspaceScope) { images[scope, default: [:]][key] = draft }
    static func clearImage(_ key: String, scope: SATWorkspaceScope) { images[scope]?.removeValue(forKey: key) }
}

private struct SATStudioAccessErrorKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var satStudioAccessError: String? {
        get { self[SATStudioAccessErrorKey.self] }
        set { self[SATStudioAccessErrorKey.self] = newValue }
    }
}
extension Notification.Name { static let satStudioRefreshAccess = Notification.Name("satStudioRefreshAccess") }

struct SATStudioAccessPlaceholder: View {
    @Environment(\.satStudioAccessError) private var error
    var body: some View {
        VStack(spacing: 14) {
            if let error { Text(error).font(.satBody) }
            else { ProgressView("Checking studio access…") }
            Text("Your draft is kept while access is unavailable.").font(.satCaption)
            Button("Retry access") { NotificationCenter.default.post(name: .satStudioRefreshAccess, object: nil) }
        }.padding()
    }
}
