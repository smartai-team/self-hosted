#if DEBUG
/// Bounded counters for local UI regression tests. No message text or identifiers are recorded.
@MainActor
enum SATChatRenderDiagnostics {
    static var threadBodies = 0
    static var planParses = 0

    static func recordBody() { threadBodies &+= 1 }
}
#endif
