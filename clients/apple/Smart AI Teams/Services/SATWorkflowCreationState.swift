import Foundation
import Observation

/// Owned by the create sheet, independently of transient access-check UI.
@MainActor @Observable
final class SATWorkflowCreationState {
    var draft: SATWorkflowDraft
    var agentId = "main"
    var working = false
    var outcomeUnknown = false
    var error: String?
    var saved: SATWorkflow?
    init(draft: SATWorkflowDraft = .blank) { self.draft = draft }
    deinit {}
    func canSubmit(access: Bool?, currentScope: Bool) -> Bool {
        access == true && currentScope && !working && !outcomeUnknown && saved == nil && draft.isValid
    }
}
