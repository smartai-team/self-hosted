import SwiftUI

/// Layout constants for `MainTabView` workspace chrome + floating tab bar.
enum SATMainTabChrome {
    /// Fallback clearance when the tab bar is visible (used for FAB spacing hints).
    static let floatingTabBarClearance: CGFloat = 88
}

// MARK: - Hide tab bar (e.g. chat composer + keyboard)

extension SATMainTabChrome {
    enum HideTabBarPreference: PreferenceKey {
        static var defaultValue = false
        static func reduce(value: inout Bool, nextValue: () -> Bool) {
            value = value || nextValue()
        }
    }
}

private struct SATHideFloatingTabBarEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var satHideFloatingTabBar: Bool {
        get { self[SATHideFloatingTabBarEnvironmentKey.self] }
        set { self[SATHideFloatingTabBarEnvironmentKey.self] = newValue }
    }
}

extension View {
    /// When `true`, `MainTabView` removes the floating tab bar (chat keyboard, etc.).
    func satHidesFloatingTabBar(_ hidden: Bool) -> some View {
        preference(key: SATMainTabChrome.HideTabBarPreference.self, value: hidden)
    }
}

// MARK: - Legacy bottom inset env (0 when tab bar hidden)

private struct SATFloatingTabBarInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = SATMainTabChrome.floatingTabBarClearance
}

extension EnvironmentValues {
    var satFloatingTabBarInset: CGFloat {
        get { self[SATFloatingTabBarInsetKey.self] }
        set { self[SATFloatingTabBarInsetKey.self] = newValue }
    }
}

private struct SATFloatingTabBarContentInsetModifier: ViewModifier {
    @Environment(\.satFloatingTabBarInset) private var tabBarInset
    var extra: CGFloat

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: tabBarInset + extra)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Extra scroll/list bottom padding so the last items clear the floating tab bar.
    func satFloatingTabBarContentInset(extra: CGFloat = 12) -> some View {
        modifier(SATFloatingTabBarContentInsetModifier(extra: extra))
    }
}

// MARK: - Keyboard visibility

struct SATKeyboardVisibleModifier: ViewModifier {
    @Binding var isVisible: Bool

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(SATMotion.springSnappy) { isVisible = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(SATMotion.springSnappy) { isVisible = false }
            }
    }
}

extension View {
    func satTracksKeyboardVisible(_ isVisible: Binding<Bool>) -> some View {
        modifier(SATKeyboardVisibleModifier(isVisible: isVisible))
    }
}
