import SwiftUI

struct SettingsHeroCard: View {
    @Environment(\.satTheme) private var theme
    let workspaceName: String
    let subtitle: String
    let email: String?

    var body: some View {
        let p = theme.palette
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [p.primary, p.primaryStrong, p.bgEnd.opacity(0.9)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .shadow(color: p.primary.opacity(0.35), radius: 24, y: 12)

            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 140, height: 140)
                .offset(x: 200, y: -40)
                .blur(radius: 1)

            HStack(alignment: .center, spacing: 16) {
                Image("SATLogo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                    .padding(10)
                    .background(Circle().fill(Color.white.opacity(0.14)))
                VStack(alignment: .leading, spacing: 6) {
                    Text(workspaceName)
                        .font(.satTitle3)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.satCaption)
                        .foregroundStyle(Color.white.opacity(0.82))
                    if let email, !email.isEmpty {
                        Text(email)
                            .font(.satCaption2)
                            .foregroundStyle(Color.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 132)
    }
}

struct SettingsSectionHeader: View {
    @Environment(\.satTheme) private var theme
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.satCaption2.weight(.bold))
            .tracking(1.4)
            .foregroundStyle(theme.palette.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.top, 8)
    }
}

struct SettingsCard<Content: View>: View {
    @Environment(\.satTheme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .fill(theme.palette.surface.opacity(0.94))
                .shadow(color: theme.palette.shadowSoft, radius: 12, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                .stroke(theme.palette.border.opacity(0.38), lineWidth: 1)
        )
    }
}

struct SettingsNavRow: View {
    @Environment(\.satTheme) private var theme
    let icon: String
    let title: String
    let subtitle: String
    var tint: Color?

    var body: some View {
        let p = theme.palette
        let accent = tint ?? p.primary
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(subtitle)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(p.textMuted.opacity(0.8))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

struct SettingsDivider: View {
    @Environment(\.satTheme) private var theme

    var body: some View {
        Divider()
            .overlay(theme.palette.border.opacity(0.35))
            .padding(.leading, 74)
    }
}

struct SettingsInfoRow: View {
    @Environment(\.satTheme) private var theme
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.satCaption)
                .foregroundStyle(theme.palette.textMuted)
            Spacer()
            Text(value)
                .font(.satSubheadline)
                .foregroundStyle(theme.palette.text)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct SettingsAppFooter: View {
    @Environment(\.satTheme) private var theme

    var body: some View {
        let p = theme.palette
        VStack(spacing: 6) {
            Text(SATAppInfo.displayName)
                .font(.satSubheadline.weight(.semibold))
                .foregroundStyle(p.text)
            Text(SATAppInfo.versionBuildLine)
                .font(.satCaption2)
                .foregroundStyle(p.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 12)
    }
}
