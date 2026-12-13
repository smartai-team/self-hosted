import AppIntents

// MARK: - Open app

struct OpenSmartAITeamsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Smart AI Teams"
    static var description = IntentDescription("Opens the app to a specific Mission Control tab.")
    static var openAppWhenRun = true

    @Parameter(title: "Tab", default: .chat)
    var tab: MissionControlTab

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$tab) in Smart AI Teams")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        SATAppNavigation.setPending(route: tab.route)
        return .result(dialog: "Opening Smart AI Teams.")
    }
}

enum MissionControlTab: String, AppEnum {
    case chat, tasks, agents, artifacts, alerts, automations

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Tab")

    static var caseDisplayRepresentations: [MissionControlTab: DisplayRepresentation] {
        [
            .chat: "Chat",
            .tasks: "Tasks",
            .agents: "Agents",
            .artifacts: "Artifacts",
            .alerts: "Alerts",
            .automations: "Automations",
        ]
    }

    var route: SATAppRoute {
        switch self {
        case .chat: .chat
        case .tasks: .tasks
        case .agents: .agents
        case .artifacts: .artifacts
        case .alerts: .alerts
        case .automations: .automations
        }
    }
}

// MARK: - Agents

struct PingAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Ping Agent"
    static var description = IntentDescription("Sends a pulse ping to an agent in your workspace.")
    static var openAppWhenRun = false

    @Parameter(title: "Agent")
    var agent: AgentEntity

    @Parameter(title: "Message", default: "")
    var message: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ping \(\.$agent) in Smart AI Teams")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let note = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = try await SATShortcutsRuntime.pingAgent(
            id: agent.id,
            message: note.isEmpty ? nil : note
        )
        return .result(value: result, dialog: IntentDialog(stringLiteral: result))
    }
}

struct AskAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Agent"
    static var description = IntentDescription("Sends a message to an agent and returns the reply text for the next Shortcut step.")
    static var openAppWhenRun = false

    @Parameter(title: "Agent")
    var agent: AgentEntity

    @Parameter(title: "Message", requestValueDialog: IntentDialog("What should the agent do?"))
    var message: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask \(\.$agent): \(\.$message)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let reply = try await SATShortcutsRuntime.sendAgentMessage(agentId: agent.id, text: message)
        return .result(value: reply, dialog: IntentDialog(stringLiteral: String(reply.prefix(800))))
    }
}

// MARK: - Tasks

struct ListOpenTasksIntent: AppIntent {
    static var title: LocalizedStringResource = "List Open Tasks"
    static var description = IntentDescription("Returns a text summary of open tasks for use in other Shortcut steps.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let summary = try await SATShortcutsRuntime.summarizeOpenTasks()
        return .result(value: summary, dialog: IntentDialog(stringLiteral: String(summary.prefix(500))))
    }
}

// MARK: - Skills

struct ImportSkillPlaybookIntent: AppIntent {
    static var title: LocalizedStringResource = "Import Skill Playbook"
    static var description = IntentDescription("Install a SKILL.md playbook into your Smart AI Teams workspace.")
    static var openAppWhenRun = true

    @Parameter(title: "Playbook text", requestValueDialog: IntentDialog("Paste the SKILL.md playbook content."))
    var playbookText: String

    @Parameter(title: "Filename", default: "imported-skill.md")
    var filename: String

    static var parameterSummary: some ParameterSummary {
        Summary("Import \(\.$playbookText) skill playbook")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        SATAppNavigation.stageSkillImport(content: playbookText, filename: filename)
        NotificationCenter.default.post(name: .satOpenSettings, object: nil)
        return .result(dialog: "Opening Skills to install your playbook.")
    }
}

struct OpenSkillsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Skills"
    static var description = IntentDescription("Opens the Skills marketplace in your workspace settings.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "sat.settings.openSkills")
        NotificationCenter.default.post(name: .satOpenSettings, object: nil)
        return .result(dialog: "Opening Skills.")
    }
}

// MARK: - App Shortcuts catalog (appears in Shortcuts app)

struct SmartAITeamsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskAgentIntent(),
            phrases: [
                "Ask \(\.$agent) with \(.applicationName)",
                "Ask my agent in \(.applicationName)",
            ],
            shortTitle: "Ask Agent",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: PingAgentIntent(),
            phrases: [
                "Ping \(\.$agent) in \(.applicationName)",
                "Ping agent with \(.applicationName)",
            ],
            shortTitle: "Ping Agent",
            systemImageName: "bolt.fill"
        )
        AppShortcut(
            intent: ListOpenTasksIntent(),
            phrases: [
                "List open tasks in \(.applicationName)",
                "What tasks are open in \(.applicationName)",
            ],
            shortTitle: "Open Tasks",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: OpenSmartAITeamsIntent(),
            phrases: [
                "Open \(.applicationName)",
                "Show \(\.$tab) in \(.applicationName)",
            ],
            shortTitle: "Open App",
            systemImageName: "app.badge"
        )
        AppShortcut(
            intent: ImportSkillPlaybookIntent(),
            phrases: [
                "Import skill into \(.applicationName)",
                "Add agent skill with \(.applicationName)",
            ],
            shortTitle: "Import Skill",
            systemImageName: "square.and.arrow.down"
        )
        AppShortcut(
            intent: OpenSkillsIntent(),
            phrases: [
                "Open skills in \(.applicationName)",
                "Show skills marketplace in \(.applicationName)",
            ],
            shortTitle: "Skills",
            systemImageName: "sparkles"
        )
    }
}
