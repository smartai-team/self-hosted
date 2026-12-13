import SwiftUI

struct DashboardWidgetShell<Content: View>: View {
    @Environment(\.satTheme) private var theme
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(p.textMuted.opacity(0.85))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(p.textMuted)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(p.surface.opacity(0.98))
                .shadow(color: p.shadowSoft, radius: 14, y: 7)
        }
        .overlay {
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(p.border.opacity(0.55), lineWidth: 1)
        }
    }
}

struct DashboardPlaceholderWidget: View {
    @Environment(\.satTheme) private var theme
    let item: HomeLayoutItem
    var iterationLabel: String = "Iteration 2"

    var body: some View {
        DashboardWidgetShell(title: item.widgetType.displayTitle) {
            let p = theme.palette
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: iconName)
                        .font(.title2)
                        .foregroundStyle(p.primaryStrong)
                    Text("Coming soon on iOS")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                }
                Text("This widget is on your web dashboard. Native support ships in \(iterationLabel).")
                    .font(.caption)
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var iconName: String {
        switch item.widgetType {
        case .officeView: "map"
        case .analyticsChart: "chart.xyaxis.line"
        case .commandCenterBrief, .customPrompt: "sparkles"
        case .businessOverview, .salesEngine, .growthEngine, .outreachEngine: "briefcase"
        default: "square.grid.2x2"
        }
    }
}

struct DashboardLinkWidget: View {
    @Environment(\.satTheme) private var theme
    let item: HomeLayoutItem
    let action: () -> Void

    private var label: String {
        let custom = item.payload?.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? item.widgetType.displayTitle : custom
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .font(.satBody.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.palette.primaryStrong)
            }
            .padding(16)
            .background {
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.55))
            }
            .overlay {
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(theme.palette.border.opacity(0.45), lineWidth: 1)
            }
        }
        .buttonStyle(SATPressStyle())
    }
}
