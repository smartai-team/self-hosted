import SwiftUI

/// Large trailing FAB used on hub screens (Agents, Tasks, Projects).
struct SATFloatingActionButton: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.satFloatingTabBarInset) private var tabBarInset

    let systemImage: String
    let accessibilityLabel: String
    var action: () -> Void

    var body: some View {
        let p = theme.palette
        Button {
            SATHaptics.light()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 52))
                .symbolRenderingMode(.palette)
                .foregroundStyle(p.primaryOn, p.primary)
                .shadow(color: p.shadowSoft, radius: 8, y: 4)
        }
        .padding(.trailing, 20)
        .padding(.bottom, tabBarInset + 16)
        .accessibilityLabel(accessibilityLabel)
    }
}
