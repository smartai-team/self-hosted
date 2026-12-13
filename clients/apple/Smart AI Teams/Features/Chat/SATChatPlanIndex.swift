import Foundation

/// Owned by one thread. Keeps metadata only for that thread's current messages and
/// reparses an entry only when its source changes (including same-ID stream updates).
@MainActor
struct SATChatPlanIndex {
    struct Source: Equatable {
        let id: String
        let author: String?
        let texts: [String]
    }

    private struct Entry {
        let source: Source
        let plans: [Plans]
    }

    private struct Plans {
        let taskList: SATChatTaskList?
        let actionPlan: SATActionPlanData?
        let fingerprint: Data?
    }

    private var entries: [String: Entry] = [:]
    private(set) var latestAgentPlan: SATChatTaskList?
    private(set) var recordedActionPlans: [SATChatRecordedPlan] = []
    var cachedMessageCount: Int { entries.count }

    mutating func update(_ sources: [Source], parse: (String) -> ParsedAgentMessage = {
        SATAgentRichContent.parse($0, includePartialArtifacts: false)
    }) {
        var next: [String: Entry] = [:]
        var latest: SATChatTaskList?
        var plans: [SATChatRecordedPlan] = []
        var seen = Set<Data>()
        for source in sources {
            let entry: Entry
            if let cached = entries[source.id], cached.source == source {
                entry = cached
            } else {
                #if DEBUG
                SATChatRenderDiagnostics.planParses &+= source.texts.count
                #endif
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let plans = source.texts.map { text in
                    let parsed = parse(text)
                    return Plans(taskList: parsed.taskList, actionPlan: parsed.actionPlan,
                                 fingerprint: parsed.actionPlan.flatMap { try? encoder.encode($0) })
                }
                entry = Entry(source: source, plans: plans)
            }
            next[source.id] = entry
            for parsed in entry.plans {
                if let list = parsed.taskList { latest = list }
                guard let plan = parsed.actionPlan,
                      let data = parsed.fingerprint,
                      seen.insert(data).inserted else { continue }
                var hasher = Hasher()
                hasher.combine(data)
                plans.append(SATChatRecordedPlan(id: "\(source.id)-\(hasher.finalize())", author: source.author, plan: plan))
            }
        }
        entries = next
        latestAgentPlan = latest
        recordedActionPlans = plans
    }
}
