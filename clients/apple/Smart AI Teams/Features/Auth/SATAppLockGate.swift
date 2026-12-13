import SwiftUI
import UIKit

/// A scene-owned window protects presented sheets as well as the root content.
/// Keeping the gate separate preserves the underlying navigation and unsaved drafts.
struct SATAppLockGate: UIViewRepresentable {
    let locked: Bool
    let concealed: Bool
    let session: AppSession
    let theme: SATTheme

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {
        view.update(locked: locked, concealed: concealed, session: session, theme: theme)
    }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.removeGate() }

    final class Anchor: UIView {
        private var gate: UIWindow?
        private var host: UIHostingController<Content>?
        private var state: (Bool, Bool, AppSession, SATTheme)?
        private weak var protectedWindow: UIWindow?
        private weak var previousKey: UIWindow?
        private weak var previousResponder: UIView?
        private var priorAccessibilityHidden = false
        private var priorInteractionEnabled = true
        deinit {}
        override func didMoveToWindow() { super.didMoveToWindow(); apply() }
        func update(locked: Bool, concealed: Bool, session: AppSession, theme: SATTheme) {
            state = (locked, concealed, session, theme); apply()
        }
        private func apply() {
            guard let (locked, concealed, session, theme) = state, let scene = window?.windowScene else { removeGate(); return }
            if gate?.windowScene !== scene { removeGate() }
            if gate == nil {
                let gate = UIWindow(windowScene: scene)
                gate.windowLevel = .normal + 1
                let host = UIHostingController(rootView: Content(locked: locked, concealed: concealed, session: session, theme: theme))
                gate.rootViewController = host
                host.view.accessibilityViewIsModal = true
                self.gate = gate; self.host = host
            }
            host?.rootView = Content(locked: locked, concealed: concealed, session: session, theme: theme)
            let hidden = !(locked || concealed)
            if !hidden && gate?.isHidden == true, let source = window, let gate {
                protectedWindow = source
                previousKey = scene.windows.first(where: \.isKeyWindow)
                previousResponder = firstResponder(in: source)
                priorAccessibilityHidden = source.accessibilityElementsHidden
                priorInteractionEnabled = source.isUserInteractionEnabled
                source.endEditing(true)
                source.accessibilityElementsHidden = true
                source.isUserInteractionEnabled = false
                gate.makeKeyAndVisible()
            } else if hidden && gate?.isHidden == false {
                hideGate()
            }
            if locked && !concealed && !hidden {
                UIAccessibility.post(notification: .screenChanged, argument: host?.view)
            }
        }
        private func firstResponder(in view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            return view.subviews.lazy.compactMap { self.firstResponder(in: $0) }.first
        }
        private func hideGate() {
            let ownedFocus = gate?.isKeyWindow == true
            gate?.isHidden = true
            protectedWindow?.accessibilityElementsHidden = priorAccessibilityHidden
            protectedWindow?.isUserInteractionEnabled = priorInteractionEnabled
            if ownedFocus, let previousKey, !previousKey.isHidden { previousKey.makeKey() }
            if let responder = previousResponder, responder.window === protectedWindow {
                responder.becomeFirstResponder()
            }
            if let protectedWindow { UIAccessibility.post(notification: .screenChanged, argument: previousResponder ?? protectedWindow.rootViewController?.view) }
            protectedWindow = nil; previousKey = nil; previousResponder = nil
        }
        func removeGate() {
            if protectedWindow != nil { hideGate() }
            gate?.isHidden = true; gate?.rootViewController = nil; host = nil; gate = nil
        }

    }

    struct Content: View {
        let locked: Bool
        let concealed: Bool
        let session: AppSession
        let theme: SATTheme
        var body: some View {
            ZStack {
                BiometricLockView().opacity(locked ? 1 : 0).allowsHitTesting(locked && !concealed)
                    .accessibilityHidden(!locked || concealed)
                if concealed {
                    ZStack { SATBackground().ignoresSafeArea(); SATBrandMark(size: 76) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Smart AI Teams, content hidden")
                }
            }
            .environment(session).environment(\.satTheme, theme).satTypography()
            .preferredColorScheme(theme.colorScheme)
        }
    }
}
