import XCTest
import SwiftUI
@testable import Smart_AI_Teams

/// Native rendering fixtures for manual visual acceptance; no live API calls.
final class SATWorkspaceOpeningModalTests: XCTestCase {
    @MainActor
    func testOpeningModalPresentationFixtures() async throws {
        for (name, size, typeSize) in [
            ("workspace-opening-modal", CGSize(width: 393, height: 852), DynamicTypeSize.large),
            ("workspace-opening-modal-accessible", CGSize(width: 393, height: 852), DynamicTypeSize.accessibility3)
        ] {
            let session = AppSession()
            session.cpUser = SATUser(email: "preview@example.com", name: "Demo Owner", picture: nil)
            session.workspaces = [
                WorkspaceRecord(id: "preview-core", tenantId: nil, workspaceName: "Smart AI Team", status: "active", customDomainUrl: nil, cloudRunUrl: nil),
                WorkspaceRecord(id: "preview-qualification", tenantId: nil, workspaceName: "Example Workspace", status: "active", customDomainUrl: nil, cloudRunUrl: nil)
            ]
            session.workspaceOpeningStatus = "Starting your workspace…"
            let theme = SATTheme(colorScheme: .dark)
            let controller = UIHostingController(rootView: WorkspacePickerView()
                .environment(session).environment(\.satTheme, theme)
                .environment(\.dynamicTypeSize, typeSize).preferredColorScheme(.dark).satTypography())
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = controller
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(400))
            controller.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            let destination = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name + ".png")
            try image.pngData()?.write(to: destination)
            window.isHidden = true
        }
    }
}
