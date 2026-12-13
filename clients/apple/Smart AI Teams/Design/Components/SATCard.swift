import SwiftUI

struct SATCard<Content: View>: View {
    @Environment(\.satTheme) private var theme
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        let p = theme.palette
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(p.surface.opacity(0.96))
                    .shadow(color: p.shadowSoft, radius: 14, y: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(p.border.opacity(0.65), lineWidth: 1)
            )
    }
}
