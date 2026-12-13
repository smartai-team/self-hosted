import SwiftUI

struct SATEmptyState: View {
    @Environment(\.satTheme) private var theme
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        let p = theme.palette
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(p.primarySoft.opacity(0.65))
                    .frame(width: 88, height: 88)
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: [p.primary, p.primaryStrong], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            }
            VStack(spacing: 8) {
                Text(title)
                    .font(.satTitle3)
                    .foregroundStyle(p.text)
                Text(message)
                    .font(.satSubheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(p.textMuted)
                    .padding(.horizontal, 12)
            }
            if let actionTitle, let action {
                SATButton(title: actionTitle, kind: .secondary, action: action)
                    .frame(maxWidth: 260)
            }
        }
        .padding(32)
    }
}
