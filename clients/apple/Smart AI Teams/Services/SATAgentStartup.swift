import Foundation
import SwiftUI
import Observation

struct SATAgentReadiness: Decodable {
    struct CLI: Decodable { let wrapperOk: Bool?; let version: Int? }
    let ok: Bool?
    let service: String?
    let openclawGateway: String?
    let satCli: CLI?
    var phase: SATAgentStartup.Phase {
        guard ok == true, service == "smart-ai-teams" else { return .unavailable }
        if openclawGateway == "ready", satCli?.wrapperOk == true, (satCli?.version ?? 0) > 0 { return .ready }
        return openclawGateway == "warming" ? .warming : .unavailable
    }
}

@MainActor @Observable
final class SATAgentStartup {
    enum Phase: String { case checking, warming, ready, delayed, unavailable }
    // Match SATChatComposerState: explicit nonisolated cleanup avoids the
    // synthesized isolated-deinit TaskLocal crash (swiftlang/swift#88036).
    deinit {}

    var phase: Phase = .checking
    var retry = 0
    // Only a confirmed startup condition deserves a workspace-wide notice.
    var showsNotice: Bool { phase == .warming || phase == .delayed }
    var blocksExecution: Bool { phase == .checking || phase == .warming || phase == .delayed }
    var title: String {
        switch phase {
        case .checking: "Checking your agents"
        case .warming: "Your agents are waking up"
        case .delayed: "Your agents are taking longer to wake"
        case .unavailable: "Couldn’t check your agents"
        case .ready: "Your agents are ready"
        }
    }
    var detail: String {
        phase == .warming ? "You can keep working while they get ready." : "Your saved work is still available. Check again before sending."
    }

    static func failurePhase(_ error: Error) -> Phase {
        guard let api = error as? APIError, api.statusCode == 503 else { return .unavailable }
        if api.code == "AGENTS_STARTUP_DELAYED" { return .delayed }
        if api.code == "AGENTS_WAKING" || api.code == "RUNTIME_STARTING" { return .warming }
        return .unavailable
    }

    /// One attended foreground window. GETs only; no replay of an execution or mutation.
    func observe(api: TenantAPI) async {
        phase = .checking
        let began = ContinuousClock.now
        let end = began.advanced(by: .seconds(45))
        let request = UUID().uuidString
        let scope = SATAgentProfileDiagnostics.scope(api.baseURL)
        await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.check", outcome: "start", request: request, scope: scope)
        while !Task.isCancelled && ContinuousClock.now < end {
            let next: Phase
            do { next = try await api.fetchAgentReadiness(timeout: 45 - SATAgentProfileDiagnostics.elapsed(since: began), diagnosticID: request).phase }
            catch {
                if Task.isCancelled { return }
                next = Self.failurePhase(error)
            }
            guard !Task.isCancelled else { return }
            phase = next
            await SATAgentProfileDiagnostics.shared.record(stage: "agent_startup.check", outcome: next.rawValue, request: request, scope: scope,
                elapsed: SATAgentProfileDiagnostics.elapsed(since: began))
            guard next == .warming else { return }
            let remaining = max(0, 45 - SATAgentProfileDiagnostics.elapsed(since: began))
            do { try await Task.sleep(for: .seconds(min(2, remaining))) } catch { return }
        }
        if !Task.isCancelled, phase == .warming { phase = .delayed }
    }
}

private struct SATAgentStartupKey: EnvironmentKey { static let defaultValue: SATAgentStartup? = nil }
extension EnvironmentValues {
    var satAgentStartup: SATAgentStartup? {
        get { self[SATAgentStartupKey.self] }
        set { self[SATAgentStartupKey.self] = newValue }
    }
}

struct SATAgentStartupNotice: View {
    @Environment(\.satTheme) private var theme
    let state: SATAgentStartup
    var body: some View {
        if state.showsNotice {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18)).foregroundStyle(.indigo)
                    .frame(width: 34, height: 34).background(.indigo.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.palette.text)
                    Text(state.detail).font(.caption).foregroundStyle(theme.palette.textMuted)
                    if state.phase != .warming {
                        Button("Check again") { state.retry += 1 }.font(.caption.weight(.semibold)).tint(.indigo)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12).background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .contain)
        }
    }
}
