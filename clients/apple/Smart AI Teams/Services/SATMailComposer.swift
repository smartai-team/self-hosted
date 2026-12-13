import MessageUI
import SwiftUI

enum SATMailKind {
    case reportProblem
    case suggestion

    var subject: String {
        switch self {
        case .reportProblem: "Smart AI Teams — Problem Report"
        case .suggestion: "Smart AI Teams — Suggestion"
        }
    }

    var prompt: String {
        switch self {
        case .reportProblem:
            "Describe what went wrong and what you expected instead."
        case .suggestion:
            "Share your idea — what would make Smart AI Teams better for you?"
        }
    }
}

struct SATMailComposerPayload {
    let recipients: [String]
    let subject: String
    let body: String
}

enum SATMailSupport {
    @MainActor
    static func payload(
        kind: SATMailKind,
        session: AppSession
    ) -> SATMailComposerPayload {
        let workspace = session.activeWorkspace?.displayName ?? "—"
        let tenant = session.activeWorkspace?.tenantId ?? "—"
        let email = session.cpUser?.email ?? "—"

        let body = """
        \(kind.prompt)

        —

        App: \(SATAppInfo.displayName)
        \(SATAppInfo.versionBuildLine)
        Workspace: \(workspace)
        Tenant: \(tenant)
        Account: \(email)
        """

        return SATMailComposerPayload(
            recipients: [SATAppInfo.supportEmail],
            subject: kind.subject,
            body: body
        )
    }
}

struct SATMailComposer: UIViewControllerRepresentable {
    let payload: SATMailComposerPayload
    var onFinish: () -> Void

    static var canSendMail: Bool {
        MFMailComposeViewController.canSendMail()
    }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.mailComposeDelegate = context.coordinator
        vc.setToRecipients(payload.recipients)
        vc.setSubject(payload.subject)
        vc.setMessageBody(payload.body, isHTML: false)
        return vc
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            controller.dismiss(animated: true)
            onFinish()
        }
    }
}

struct SATNoMailConfiguredAlert: Identifiable {
    let id = UUID()
}
