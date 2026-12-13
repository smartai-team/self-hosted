import Foundation

/// Sidebar grouping aligned with web `ChatPage` (`channels` | `direct_agents` | `meetings`).
struct ChatInbox: Equatable {
    struct ChannelRow: Equatable, Identifiable {
        let id: String
        let name: String
        let session: ChatSession
    }

    struct AgentRow: Equatable, Identifiable {
        let agentId: String
        let dmSession: ChatSession?
        let subchats: [ChatSession]

        var id: String { agentId }
    }

    let channels: [ChannelRow]
    let agents: [AgentRow]
    let meetings: [MeetingItem]
    let pinned: [ChatSession]
    let unread: [ChatSession]

    static func build(
        sessions: [ChatSession],
        agents: [AgentSummary],
        meetings: [MeetingItem]
    ) -> ChatInbox {
        let sortedSessions = sessions.sorted { isMoreRecent($0, than: $1) }

        var pinnedSessions: [ChatSession] = []
        var unreadSessions: [ChatSession] = []
        var remainingSessions: [ChatSession] = []

        for session in sortedSessions {
            if session.isPinned == true {
                pinnedSessions.append(session)
            } else if session.isUnread == true {
                unreadSessions.append(session)
            } else {
                remainingSessions.append(session)
            }
        }

        var channelMap: [String: ChatSession] = [:]
        var subchatsByAgent: [String: [ChatSession]] = [:]
        var dmByAgent: [String: ChatSession] = [:]

        for session in remainingSessions {
            let channelId = session.channelId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !channelId.isEmpty, !(session.channelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let existing = channelMap[channelId] {
                    if isMoreRecent(session, than: existing) { channelMap[channelId] = session }
                } else {
                    channelMap[channelId] = session
                }
                continue
            }

            let agentId = session.agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !agentId.isEmpty else { continue }

            if session.mode == "custom" {
                subchatsByAgent[agentId, default: []].append(session)
            } else if session.mode == "agent_main" || session.mode == nil {
                if let existing = dmByAgent[agentId] {
                    if isMoreRecent(session, than: existing) { dmByAgent[agentId] = session }
                } else {
                    dmByAgent[agentId] = session
                }
            }
        }

        for key in subchatsByAgent.keys {
            subchatsByAgent[key]?.sort { isMoreRecent($0, than: $1) }
        }

        let channels = channelMap.values
            .sorted { isMoreRecent($0, than: $1) }
            .map { session in
                let name = (session.channelName ?? session.title ?? session.channelId ?? "channel")
                    .replacingOccurrences(of: "^#+", with: "", options: .regularExpression)
                return ChannelRow(
                    id: session.channelId ?? session.id,
                    name: name,
                    session: session
                )
            }

        let agentIds = Array(
            Set(
                agents.map(\.id)
                    + sortedSessions.compactMap(\.agentId)
                    + dmByAgent.keys
                    + subchatsByAgent.keys
            )
        ).sorted()

        let agentRows = agentIds.map { agentId in
            AgentRow(
                agentId: agentId,
                dmSession: dmByAgent[agentId],
                subchats: subchatsByAgent[agentId] ?? []
            )
        }

        let sortedMeetings = meetings.sorted {
            String($0.scheduledAt ?? "").localizedCompare(String($1.scheduledAt ?? "")) == .orderedDescending
        }

        return ChatInbox(
            channels: channels,
            agents: agentRows,
            meetings: sortedMeetings,
            pinned: pinnedSessions,
            unread: unreadSessions
        )
    }

    private static func isMoreRecent(_ a: ChatSession, than b: ChatSession) -> Bool {
        recencyTimestamp(a) > recencyTimestamp(b)
    }

    private static func recencyTimestamp(_ session: ChatSession) -> String {
        session.lastMessageAt ?? session.updatedAt ?? session.createdAt ?? ""
    }
}

enum ChatThreadTarget: Hashable {
    case session(ChatSession)
    case meeting(MeetingItem)
}
