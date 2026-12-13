import SwiftUI
import UIKit

// MARK: - Interactive edge swipe when the system back button is hidden

/// Re-enables `interactivePopGestureRecognizer` after `.navigationBarBackButtonHidden(true)`.
private struct SATInteractiveSwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> InteractivePopViewController {
        InteractivePopViewController()
    }

    func updateUIViewController(_ uiViewController: InteractivePopViewController, context: Context) {}
}

private final class InteractivePopViewController: UIViewController, UIGestureRecognizerDelegate {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachInteractivePop()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        attachInteractivePop()
    }

    private func attachInteractivePop() {
        guard let nav = navigationController,
              let pop = nav.interactivePopGestureRecognizer else { return }
        pop.isEnabled = true
        if pop.delegate !== self {
            pop.delegate = self
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === navigationController?.interactivePopGestureRecognizer else {
            return true
        }
        return (navigationController?.viewControllers.count ?? 0) > 1
    }
}

private struct SATEdgePopGestureModifier: ViewModifier {
    let onPop: () -> Void

    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            Color.clear
                .frame(width: 28)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 16, coordinateSpace: .local)
                        .onEnded { value in
                            guard value.startLocation.x <= 28 else { return }
                            guard value.translation.width > 72 else { return }
                            guard abs(value.translation.height) < 56 else { return }
                            onPop()
                        }
                )
        }
    }
}

extension View {
    /// Edge swipe from the left to pop this screen when using a custom back toolbar item.
    func satInteractiveSwipeBack() -> some View {
        background {
            SATInteractiveSwipeBackEnabler()
                .frame(width: 0, height: 0)
        }
    }

    /// Edge swipe that runs `onPop` instead of UIKit `interactivePop` (use with `navigationDestination(item:)` bindings).
    func satInteractiveSwipeBack(onPop: @escaping () -> Void) -> some View {
        modifier(SATEdgePopGestureModifier(onPop: onPop))
    }
}
