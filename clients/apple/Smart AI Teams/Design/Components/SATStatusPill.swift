import SwiftUI

struct SATLabelPill: View {
    @Environment(\.satTheme) private var theme
    let text: String
    var tone: Tone = .neutral

    enum Tone {
        case accent, success, danger, neutral
    }

    var body: some View {
        let p = theme.palette
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(foreground(p))
            .background(background(p))
            .clipShape(Capsule())
    }

    private func foreground(_ p: SATThemePalette) -> Color {
        switch tone {
        case .accent: p.primaryStrong
        case .success: p.success
        case .danger: p.danger
        case .neutral: p.textMuted
        }
    }

    private func background(_ p: SATThemePalette) -> Color {
        switch tone {
        case .accent: p.primarySoft.opacity(0.85)
        case .success: p.success.opacity(0.15)
        case .danger: p.danger.opacity(0.12)
        case .neutral: p.surfaceMuted.opacity(0.7)
        }
    }
}

struct SATStatusPill: View {
    @Environment(\.satTheme) private var theme
    let column: SATDisplayColumn

    var body: some View {
        let p = theme.palette
        Text(column.label)
            .font(.caption2.weight(.bold))
            .textCase(.uppercase)
            .tracking(0.4)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(foreground(p))
            .background(background(p))
            .clipShape(Capsule())
    }

    private func foreground(_ p: SATThemePalette) -> Color {
        switch column {
        case .done: p.success
        case .blocked: p.danger
        case .in_progress: p.primaryStrong
        case .review, .needs_approval: p.primaryStrong
        case .to_do: p.textMuted
        }
    }

    private func background(_ p: SATThemePalette) -> Color {
        switch column {
        case .done: p.success.opacity(0.15)
        case .blocked: p.danger.opacity(0.12)
        case .in_progress: p.primarySoft
        case .review, .needs_approval: p.primarySoft.opacity(0.85)
        case .to_do: p.surfaceMuted.opacity(0.7)
        }
    }
}
