import SwiftUI

enum SATButtonStyleKind {
    case primary
    case secondary
    case ghost
    /// Operational actions (Ping, Run) — emerald/cyan accent per SAT UI aesthetic.
    case accent
}

struct SATButton: View {
    @Environment(\.satTheme) private var theme
    let title: String
    var systemImage: String? = nil
    var kind: SATButtonStyleKind = .primary
    var isLoading: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        let p = theme.palette
        Button {
            SATHaptics.light()
            action()
        } label: {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .tint(kind == .primary ? .white : p.primary)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.body.weight(.semibold))
                }
                Text(title)
                    .font(.satBody.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
            .foregroundStyle(foreground(for: kind, palette: p))
            .background(background(for: kind, palette: p))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(border(for: kind, palette: p), lineWidth: kind == .ghost ? 1 : 0)
            )
        }
        .buttonStyle(SATPressStyle())
        .disabled(disabled || isLoading)
        .opacity(disabled ? 0.55 : 1)
    }

    private func foreground(for kind: SATButtonStyleKind, palette p: SATThemePalette) -> Color {
        switch kind {
        case .primary, .accent: .white
        case .secondary: p.primaryStrong
        case .ghost: p.text
        }
    }

    private func background(for kind: SATButtonStyleKind, palette p: SATThemePalette) -> AnyShapeStyle {
        switch kind {
        case .primary:
            AnyShapeStyle(
                LinearGradient(colors: [p.primary, p.primaryStrong], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        case .accent:
            AnyShapeStyle(
                LinearGradient(
                    colors: [Color(hex: "#059669"), Color(hex: "#0891b2")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case .secondary:
            AnyShapeStyle(p.primarySoft)
        case .ghost:
            AnyShapeStyle(p.surfaceMuted.opacity(0.5))
        }
    }

    private func border(for kind: SATButtonStyleKind, palette p: SATThemePalette) -> Color {
        switch kind {
        case .ghost: p.border
        case .accent: Color(hex: "#059669").opacity(0.25)
        default: .clear
        }
    }
}
