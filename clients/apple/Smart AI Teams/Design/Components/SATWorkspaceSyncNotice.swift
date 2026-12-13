import SwiftUI

/// Authentication synchronization is separate from agent-computer readiness.
/// This reserves layout space and offers recovery without obscuring navigation.
struct SATWorkspaceSyncNotice: View {
    @Environment(\.satTheme) private var theme
    var synchronizing: Bool
    var reconnect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(theme.palette.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Your saved work is available")
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                Text(synchronizing ? "Connecting your workspace…" : "Reconnect to send and sync changes.")
                    .font(.satCaption2)
                    .foregroundStyle(theme.palette.textMuted)
            }
            Spacer(minLength: 0)
            if synchronizing {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Connecting your workspace")
            } else {
                Button("Reconnect", action: reconnect)
                    .font(.satCaption.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityHint("Reconnects without clearing your draft or saved conversation.")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }
}
