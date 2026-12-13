#if targetEnvironment(macCatalyst)
import SwiftUI

@Observable final class MacWorkspaceHistory {
    // No actor-bound teardown. Keep deallocation synchronous on older Catalyst runtimes.
    deinit {}

    enum Place: Equatable {
        case root(MainTabView.Tab)
        case chat(ChatThreadTarget)
        case task(TaskItem, [AgentSummary], [ProjectItem])
        case artifact(ArtifactItem)
        case published(URL, String)

        var tab: MainTabView.Tab {
            switch self {
            case .root(let tab): tab
            case .chat: .chat
            case .task: .tasks
            case .artifact, .published: .artifacts
            }
        }
    }

    private(set) var current: Place = .root(.dashboard)
    private(set) var previous: [Place] = []
    private(set) var next: [Place] = []
    @ObservationIgnored private var drafts: [String: SATChatComposerState] = [:]

    func open(_ place: Place) {
        guard current != place else { return }
        previous.append(current)
        next.removeAll()
        current = place
    }

    func back() {
        guard let place = previous.popLast() else { return }
        next.append(current)
        current = place
    }

    func forward() {
        guard let place = next.popLast() else { return }
        previous.append(current)
        current = place
    }

    func draft(for target: ChatThreadTarget) -> SATChatComposerState {
        let key: String
        switch target {
        case .session(let session): key = "chat/" + session.id
        case .meeting(let meeting): key = "meeting/" + meeting.id
        }
        if let draft = drafts[key] { return draft }
        let draft = SATChatComposerState()
        drafts[key] = draft
        return draft
    }

    func updateTask(_ task: TaskItem) {
        func replace(_ place: Place) -> Place {
            guard case .task(let old, let agents, let projects) = place, old.id == task.id else { return place }
            return .task(task, agents, projects)
        }
        current = replace(current)
        previous = previous.map(replace)
        next = next.map(replace)
    }

    func removeTask(_ id: String) {
        func matches(_ place: Place) -> Bool {
            if case .task(let task, _, _) = place { return task.id == id }
            return false
        }
        previous.removeAll(where: matches)
        next.removeAll(where: matches)
        if matches(current) { current = previous.popLast() ?? .root(.tasks) }
    }
}
#endif
