import SwiftUI

struct SATBanner: View {
    @Environment(\.satTheme) private var theme
    let message: String
    let isError: Bool
    let onDismiss: () -> Void

    var body: some View {
        let p = theme.palette
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "wifi.slash")
                .foregroundStyle(isError ? p.danger : p.primaryStrong)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(p.text)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(p.textMuted)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(p.surface.opacity(0.96))
                .shadow(color: p.shadowSoft, radius: 10, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke((isError ? p.danger : p.primary).opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}
