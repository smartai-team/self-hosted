import Foundation

struct DashboardNavigationActions {
    var onChatMain: () -> Void
    var onOpenLanding: (URL) -> Void
    var onBrowseArtifacts: () -> Void
    var onOpenTasks: () -> Void
    var onOpenAgents: () -> Void
    var onOpenTask: (String) -> Void
    var onChatAgent: (String) -> Void
    var onOpenAgent: (String) -> Void
    var onPingAgent: (String) -> Void
    var onOpenArtifact: (DashboardBriefArtifact) -> Void
    var onOpenAlerts: () -> Void
    var onOpenRoute: (String) -> Void
}
