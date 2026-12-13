import Foundation

/// Deep links and shortcut handoff into the main app UI.
enum SATAppRoute: String, Codable, Equatable {
    case dashboard
    case chat
    case tasks
    case agents
    case artifacts
    case alerts
    case automations
}

extension Notification.Name {
    static let satOpenSettings = Notification.Name("sat.openSettings")
    static let satPresentSubscription = Notification.Name("sat.presentSubscription")
    static let satOpenAlerts = Notification.Name("sat.openAlerts")
    static let satOpenSkillDetail = Notification.Name("sat.openSkillDetail")
    static let satNavigationPending = Notification.Name("sat.navigationPending")
    static let satOpenAgentChat = Notification.Name("sat.openAgentChat")
    static let satOpenAgentDetail = Notification.Name("sat.openAgentDetail")
    static let satOpenTaskDetail = Notification.Name("sat.openTaskDetail")
    static let satOpenTaskByTitle = Notification.Name("sat.openTaskByTitle")
    static let satOpenProjectsTab = Notification.Name("sat.openProjectsTab")
    static let satSwitchMainTab = Notification.Name("sat.switchMainTab")
    static let satChatRunCompleted = Notification.Name("sat.chatRunCompleted")
    static let satDashboardSilentRefresh = Notification.Name("sat.dashboardSilentRefresh")
}

enum SATAppNavigation {
    private static let pendingRouteKey = "sat.pendingRoute"
    private static let pendingAgentKey = "sat.pendingAgentId"
    static let tabKey = "sat.tab"
    private static let openAutomationsKey = "sat.settings.openAutomations"
    private static let pendingTaskIdKey = "sat.pendingTaskId"
    private static let pendingTaskTitleKey = "sat.pendingTaskTitle"
    private static let pendingChatSessionIdKey = "sat.pendingChatSessionId"
    private static let pendingAgentDetailIdKey = "sat.pendingAgentDetailId"
    private static let pendingAgentFileAgentKey = "sat.pendingAgentFileAgentId"
    private static let pendingAgentFilePathKey = "sat.pendingAgentFilePath"
    private static let pendingProjectIdKey = "sat.pendingProjectId"
    static let workspaceDisplayNameKey = "sat.workspaceDisplayName"
    static let skillIdKey = "sat.skillId"
    static let pendingSkillIdKey = "sat.pendingSkillId"
    static let openSkillsOnAppearKey = "sat.settings.openSkills"

    static func setPendingTaskOpen(taskId: String) {
        UserDefaults.standard.set(taskId, forKey: pendingTaskIdKey)
    }

    static func consumePendingTaskOpen() -> String? {
        let id = UserDefaults.standard.string(forKey: pendingTaskIdKey)
        UserDefaults.standard.removeObject(forKey: pendingTaskIdKey)
        return id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? id : nil
    }

    static func setPendingTaskTitleMatch(_ title: String) {
        UserDefaults.standard.set(title, forKey: pendingTaskTitleKey)
    }

    static func consumePendingTaskTitleMatch() -> String? {
        let title = UserDefaults.standard.string(forKey: pendingTaskTitleKey)
        UserDefaults.standard.removeObject(forKey: pendingTaskTitleKey)
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    static func navigateToTask(id: String) {
        setPending(route: .tasks)
        setPendingTaskOpen(taskId: id)
        publishTabSwitch(.tasks)
    }

    static func navigateToTask(matchingTitle title: String) {
        setPending(route: .tasks)
        setPendingTaskTitleMatch(title)
        publishTabSwitch(.tasks)
    }

    static func navigateToAgent(id: String) {
        openMentionedAgent(id: id)
    }

    /// Open an agent from an inline `@id` in chat. The Agents tab consumes the pending id on appear.
    /// Deferred so a markdown link tap does not mutate `NavigationPath` inside the tap, which crashes
    /// with `AnyNavigationPath.Error.comparisonTypeMismatch`.
    static func openMentionedAgent(id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed != "all" else { return }
        DispatchQueue.main.async {
            setPendingAgentDetail(agentId: trimmed)
            publishTabSwitch(.agents)
            NotificationCenter.default.post(
                name: .satOpenAgentDetail,
                object: nil,
                userInfo: ["agentId": trimmed]
            )
        }
    }

    /// Open a workspace file cited in chat, such as `/workspace/agents/{id}/artifacts/.../ebook.md`.
    static func openAgentWorkspaceFile(agentId: String, relativePath: String) {
        let agentId = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let relativePath = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agentId.isEmpty, !relativePath.isEmpty else { return }
        UserDefaults.standard.set(agentId, forKey: pendingAgentFileAgentKey)
        UserDefaults.standard.set(relativePath, forKey: pendingAgentFilePathKey)
        openMentionedAgent(id: agentId)
    }

    static func consumePendingAgentFile(for agentId: String) -> String? {
        let storedAgent = UserDefaults.standard.string(forKey: pendingAgentFileAgentKey) ?? ""
        guard storedAgent.caseInsensitiveCompare(agentId) == .orderedSame else { return nil }
        UserDefaults.standard.removeObject(forKey: pendingAgentFileAgentKey)
        let path = UserDefaults.standard.string(forKey: pendingAgentFilePathKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        UserDefaults.standard.removeObject(forKey: pendingAgentFilePathKey)
        return path.isEmpty ? nil : path
    }

    static func celebrateChatRun(summary: String? = nil) {
        var info: [String: Any] = [:]
        if let summary, !summary.isEmpty { info["summary"] = summary }
        NotificationCenter.default.post(name: .satChatRunCompleted, object: nil, userInfo: info)
    }

    private static func publishTabSwitch(_ route: SATAppRoute) {
        NotificationCenter.default.post(name: .satNavigationPending, object: nil)
        NotificationCenter.default.post(
            name: .satSwitchMainTab,
            object: nil,
            userInfo: [tabKey: route.rawValue]
        )
    }

    static func setPendingChatSession(sessionId: String) {
        UserDefaults.standard.set(sessionId, forKey: pendingChatSessionIdKey)
    }

    static func peekPendingChatSession() -> String? {
        let id = UserDefaults.standard.string(forKey: pendingChatSessionIdKey)
        return id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? id : nil
    }

    static func consumePendingChatSession() -> String? {
        let id = UserDefaults.standard.string(forKey: pendingChatSessionIdKey)
        UserDefaults.standard.removeObject(forKey: pendingChatSessionIdKey)
        return id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? id : nil
    }

    static func setPendingAgentDetail(agentId: String) {
        UserDefaults.standard.set(agentId, forKey: pendingAgentDetailIdKey)
    }

    static func consumePendingAgentDetail() -> String? {
        let id = UserDefaults.standard.string(forKey: pendingAgentDetailIdKey)
        UserDefaults.standard.removeObject(forKey: pendingAgentDetailIdKey)
        return id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? id : nil
    }

    static func setPendingProject(projectId: String) {
        UserDefaults.standard.set(projectId, forKey: pendingProjectIdKey)
    }

    static func consumePendingProject() -> String? {
        let id = UserDefaults.standard.string(forKey: pendingProjectIdKey)
        UserDefaults.standard.removeObject(forKey: pendingProjectIdKey)
        return id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? id : nil
    }

    private static let pendingAgentsAreaKey = "sat.pendingAgentsArea"

    static func setPendingAgentsArea(_ area: AgentsAreaMode) {
        UserDefaults.standard.set(area.rawValue, forKey: pendingAgentsAreaKey)
    }

    static func consumePendingAgentsArea() -> AgentsAreaMode? {
        guard let raw = UserDefaults.standard.string(forKey: pendingAgentsAreaKey),
              let area = AgentsAreaMode(rawValue: raw)
        else { return nil }
        UserDefaults.standard.removeObject(forKey: pendingAgentsAreaKey)
        return area
    }

    static func navigateToSkillDetail(skillId: String) {
        let trimmed = skillId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: pendingSkillIdKey)
        UserDefaults.standard.set(true, forKey: openSkillsOnAppearKey)
        NotificationCenter.default.post(name: .satOpenSettings, object: nil)
        NotificationCenter.default.post(
            name: .satOpenSkillDetail,
            object: nil,
            userInfo: [skillIdKey: trimmed]
        )
    }

    static func consumeOpenSkillsInSettings() -> Bool {
        let flag = UserDefaults.standard.bool(forKey: openSkillsOnAppearKey)
        if flag { UserDefaults.standard.removeObject(forKey: openSkillsOnAppearKey) }
        return flag
    }

    static func consumePendingSkillId() -> String? {
        let id = UserDefaults.standard.string(forKey: pendingSkillIdKey)
        UserDefaults.standard.removeObject(forKey: pendingSkillIdKey)
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    static func stageSkillImport(content: String, filename: String?) {
        SATSkillImport.stage(content: content, suggestedFilename: filename)
        UserDefaults.standard.set(true, forKey: openSkillsOnAppearKey)
    }

    static func requestOpenAutomationsInSettings() {
        UserDefaults.standard.set(true, forKey: openAutomationsKey)
    }

    static func presentSubscription(_ variant: SATSubscriptionVariant, plan: SATPaidPlanId? = nil) {
        var info: [String: Any] = ["variant": variant.rawValue]
        if let plan { info["plan"] = plan.rawValue }
        NotificationCenter.default.post(name: .satPresentSubscription, object: nil, userInfo: info)
    }

    static func consumeOpenAutomationsInSettings() -> Bool {
        let flag = UserDefaults.standard.bool(forKey: openAutomationsKey)
        if flag { UserDefaults.standard.removeObject(forKey: openAutomationsKey) }
        return flag
    }

    static func setPending(route: SATAppRoute, agentId: String? = nil) {
        UserDefaults.standard.set(route.rawValue, forKey: pendingRouteKey)
        if let agentId, !agentId.isEmpty {
            UserDefaults.standard.set(agentId, forKey: pendingAgentKey)
        } else {
            UserDefaults.standard.removeObject(forKey: pendingAgentKey)
        }
    }

    /// True when a push/deep link is waiting to be applied (non-destructive peek).
    static func hasPendingNavigation() -> Bool {
        if let raw = UserDefaults.standard.string(forKey: pendingRouteKey),
           SATAppRoute(rawValue: raw) != nil {
            return true
        }
        if let taskId = UserDefaults.standard.string(forKey: pendingTaskIdKey),
           !taskId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if let sessionId = UserDefaults.standard.string(forKey: pendingChatSessionIdKey),
           !sessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    static func consumePending() -> (route: SATAppRoute, agentId: String?)? {
        guard let raw = UserDefaults.standard.string(forKey: pendingRouteKey),
              let route = SATAppRoute(rawValue: raw)
        else { return nil }
        UserDefaults.standard.removeObject(forKey: pendingRouteKey)
        let agentId = UserDefaults.standard.string(forKey: pendingAgentKey)
        UserDefaults.standard.removeObject(forKey: pendingAgentKey)
        return (route, agentId)
    }

    static func handleURL(_ url: URL) -> Bool {
        guard url.scheme == AppConfig.urlScheme else { return false }
        switch url.host?.lowercased() {
        case "dashboard", "home":
            setPending(route: .dashboard)
            return true
        case "chat":
            setPending(route: .chat, agentId: queryValue(url, name: "agent"))
            if let sessionId = queryValue(url, name: "session") ?? queryValue(url, name: "sessionId"), !sessionId.isEmpty {
                setPendingChatSession(sessionId: sessionId)
            }
            return true
        case "tasks":
            setPending(route: .tasks)
            return true
        case "agents":
            setPending(route: .agents)
            return true
        case "artifacts":
            setPending(route: .artifacts)
            return true
        case "alerts":
            setPending(route: .alerts)
            return true
        case "automations", "shortcuts":
            setPending(route: .automations)
            return true
        case "skills":
            if let skillId = queryValue(url, name: "skill"), !skillId.isEmpty {
                UserDefaults.standard.set(skillId, forKey: pendingSkillIdKey)
            }
            UserDefaults.standard.set(true, forKey: openSkillsOnAppearKey)
            NotificationCenter.default.post(name: .satOpenSettings, object: nil)
            return true
        case "import-skill":
            return false
        default:
            return false
        }
    }

    private static func queryValue(_ url: URL, name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
