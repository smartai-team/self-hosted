import Foundation
import Observation

enum ChatRunSegment: Identifiable, Codable, Equatable {
    case activity(id: String, items: [ChatTraceItem])
    case thinking(id: String)
    case text(id: String, content: String)
    /// Nested agent job card — matches tenant `ChatRunTurnSegment` `kind: "subagent"`.
    case subagent(
        id: String,
        jobId: String,
        agentId: String,
        status: String,
        latestLabel: String,
        items: [ChatTraceItem],
        responseText: String?,
        error: String?
    )
    /// Forward-compat: ignore unknown segment kinds so history decode never fails.
    case ignored(id: String)

    var id: String {
        switch self {
        case .activity(let id, _),
             .thinking(let id),
             .text(let id, _),
             .subagent(let id, _, _, _, _, _, _, _),
             .ignored(let id):
            id
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case items
        case text
        case jobId
        case agentId
        case status
        case latestLabel
        case responseText
        case error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = (Self.lossyString(container, .kind) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let id = Self.lossyString(container, .id) ?? UUID().uuidString
        switch kind {
        case "activity":
            let items = Self.lossyTraceItems(container, .items)
            self = .activity(id: id, items: items)
        case "thinking":
            self = .thinking(id: id)
        case "text":
            let content = Self.lossyString(container, .text) ?? ""
            self = .text(id: id, content: content)
        case "subagent":
            let jobId = Self.lossyString(container, .jobId) ?? id
            let agentId = Self.lossyString(container, .agentId) ?? "agent"
            let status = Self.lossyString(container, .status) ?? "running"
            let latestLabel = Self.lossyString(container, .latestLabel) ?? "Working"
            let items = Self.lossyTraceItems(container, .items)
            let responseText = Self.lossyString(container, .responseText)
            let error = Self.lossyString(container, .error)
            self = .subagent(
                id: id,
                jobId: jobId,
                agentId: agentId,
                status: status,
                latestLabel: latestLabel,
                items: items,
                responseText: responseText,
                error: error
            )
        default:
            // Unknown kinds must not break session history decode.
            self = .ignored(id: id)
        }
    }

    private static func lossyString(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
    }

    private static func lossyTraceItems(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> [ChatTraceItem] {
        ((try? container.decodeIfPresent([ChatTraceItem].self, forKey: key)) ?? nil) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        switch self {
        case .activity(_, let items):
            try container.encode("activity", forKey: .kind)
            try container.encode(items, forKey: .items)
        case .thinking:
            try container.encode("thinking", forKey: .kind)
        case .text(_, let content):
            try container.encode("text", forKey: .kind)
            try container.encode(content, forKey: .text)
        case .subagent(_, let jobId, let agentId, let status, let latestLabel, let items, let responseText, let error):
            try container.encode("subagent", forKey: .kind)
            try container.encode(jobId, forKey: .jobId)
            try container.encode(agentId, forKey: .agentId)
            try container.encode(status, forKey: .status)
            try container.encode(latestLabel, forKey: .latestLabel)
            try container.encode(items, forKey: .items)
            try container.encodeIfPresent(responseText, forKey: .responseText)
            try container.encodeIfPresent(error, forKey: .error)
        case .ignored:
            try container.encode("ignored", forKey: .kind)
        }
    }
}

/// Accumulates SSE run events with coalesced text updates for smooth UI.
@MainActor
@Observable
final class ChatRunStreamModel {
    // This state can be released by SwiftUI inside task-local storage. A written
    // deinit avoids the older-runtime synthesized actor teardown (swift#88036).
    deinit {}

    private(set) var segments: [ChatRunSegment] = []
    /// Bumped on throttled flushes so views can scroll without per-character updates.
    private(set) var archiveRefused = false
    private(set) var terminalFailure: String?
    private(set) var scrollTick = 0

    var latestTrace: ChatTraceItem? {
        for segment in segments.reversed() {
            if case .activity(_, let items) = segment, let last = items.last {
                return last
            }
        }
        return nil
    }

    var streamedText: String {
        var text = ""
        var needsSegmentBreak = false

        for segment in segments {
            switch segment {
            case .text(_, let content):
                guard !content.isEmpty else { continue }
                if needsSegmentBreak,
                   !text.isEmpty,
                   !text.hasSuffix("\n"),
                   !content.hasPrefix("\n") {
                    text += "\n\n"
                }
                text += content
                needsSegmentBreak = false
            case .activity, .thinking, .subagent, .ignored:
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    needsSegmentBreak = true
                }
            }
        }

        return text
    }

    var hasVisibleContent: Bool {
        !streamedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || segments.contains { segment in
                switch segment {
                case .activity(_, let items): !items.isEmpty
                case .thinking, .subagent: true
                case .text, .ignored: false
                }
            }
    }

    private var pendingText = ""
    private var flushTask: Task<Void, Never>?
    private var lastTextHadContent = false

    func reset() {
        archiveRefused = false
        terminalFailure = nil
        segments = []
        pendingText = ""
        flushTask?.cancel()
        flushTask = nil
        scrollTick = 0
        lastTextHadContent = false
    }

    /// Keep the prior turn on screen and append the next continuation into it.
    func seed(_ existing: [ChatRunSegment]) {
        reset()
        segments = existing
        lastTextHadContent = existing.contains { segment in
            if case .text(_, let content) = segment {
                return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return false
        }
    }

    func apply(_ event: ChatRunEvent) {
        switch event.kind {
        case "status":
            applyStatus(event)
        case "tool":
            applyTool(event)
        case "thinking_delta":
            if let delta = event.delta, !delta.isEmpty {
                appendThinkingSegment()
            }
        case "text_delta":
            if let delta = event.delta, !delta.isEmpty {
                pendingText += delta
                scheduleTextFlush()
            }
        case "error":
            flushPendingTextNow()
            archiveRefused = event.code == "CHAT_SESSION_ARCHIVED"
            terminalFailure = archiveRefused ? "This chat is archived." : event.error ?? "The agent couldn’t complete this reply."
            appendTextSegment(terminalFailure ?? "Run failed")
        case "done":
            if event.ok == false && terminalFailure == nil { terminalFailure = "The agent couldn’t complete this reply." }
            flushPendingTextNow()
        default:
            break
        }
    }

    private func applyStatus(_ event: ChatRunEvent) {
        let phase = event.phase ?? "status"
        if ChatActivityLabels.isNoiseStatusPhase(phase) { return }
        if ChatActivityLabels.isTrailingCoordinationPhase(phase),
           lastTextHadContent {
            return
        }
        let detail: String? = {
            if let message = event.message, !message.isEmpty { return message }
            return nil
        }()
        pushTrace(
            ChatTraceItem(
                id: UUID().uuidString,
                kind: "status",
                phase: phase,
                name: nil,
                detail: detail
            )
        )
        bumpScroll()
    }

    private func applyTool(_ event: ChatRunEvent) {
        let phase = event.phase ?? "tool"
        let toolName = event.name ?? event.tool ?? "tool"
        pushTrace(
            ChatTraceItem(
                id: UUID().uuidString,
                kind: "tool",
                phase: phase,
                name: toolName,
                detail: event.message
            )
        )
        bumpScroll()
    }

    private func pushTrace(_ item: ChatTraceItem) {
        // Preserve event order when text arrives faster than the throttled flush.
        flushPendingTextNow()
        if case .activity(let id, var items) = segments.last {
            items.append(item)
            let clipped = Array(items.suffix(80))
            segments[segments.count - 1] = .activity(id: id, items: clipped)
        } else {
            segments.append(.activity(id: "activity_\(item.id)", items: [item]))
        }
        let clipped = Array(segments.suffix(40))
        segments = clipped
    }

    private func appendThinkingSegment() {
        flushPendingTextNow()
        if case .thinking = segments.last { return }
        segments.append(.thinking(id: "thinking_\(UUID().uuidString)"))
        let clipped = Array(segments.suffix(40))
        segments = clipped
        bumpScroll()
    }

    private func scheduleTextFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(42))
            flushPendingTextNow()
            flushTask = nil
        }
    }

    private func flushPendingTextNow() {
        guard !pendingText.isEmpty else { return }
        let chunk = pendingText
        pendingText = ""
        appendTextSegment(chunk)
    }

    private func appendTextSegment(_ delta: String) {
        guard !delta.isEmpty else { return }
        if case .text(let id, var content) = segments.last {
            content += delta
            segments[segments.count - 1] = .text(id: id, content: content)
        } else {
            segments.append(.text(id: "text_\(UUID().uuidString)", content: delta))
        }
        let trimmed = streamedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { lastTextHadContent = true }
        let clipped = Array(segments.suffix(40))
        segments = clipped
        bumpScroll()
    }

    private func bumpScroll() {
        scrollTick &+= 1
    }
}
