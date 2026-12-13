import SwiftUI

struct SATComposerCommandMenu: View {
    @Environment(\.satTheme) private var theme

    let mode: SATComposerCommandKind
    let options: [SATComposerCommandOption]
    let highlightedIndex: Int
    var onSelect: (SATComposerCommandOption) -> Void
    var onInspectSkill: ((SATComposerCommandOption) -> Void)? = nil

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 0) {
            if options.isEmpty {
                Text(emptyLabel)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                            Button {
                                SATHaptics.selection()
                                onSelect(option)
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    if option.kind == .agent {
                                        SATAgentAvatar(agentId: option.token, size: .small)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(option.trigger)\(option.token)")
                                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(index == highlightedIndex ? p.primaryStrong : p.text)
                                            .lineLimit(1)
                                        if let meta = option.meta, !meta.isEmpty {
                                            Text(meta)
                                                .font(.satCaption2)
                                                .foregroundStyle(p.textMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if mode == .skill, let onInspectSkill, !option.token.hasPrefix("create-") {
                                        Button {
                                            SATHaptics.light()
                                            onInspectSkill(option)
                                        } label: {
                                            Image(systemName: "info.circle")
                                                .font(.body)
                                                .foregroundStyle(p.textMuted)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("View skill details")
                                    }
                                    if index == highlightedIndex {
                                        Text("tap")
                                            .font(.satCaption2)
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(index == highlightedIndex ? p.primarySoft.opacity(0.55) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 176)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.surface)
                .shadow(color: p.shadowSoft, radius: 10, y: 4)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(p.border.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private var emptyLabel: String {
        switch mode {
        case .skill: "No matching skills."
        case .project: "No matching projects."
        case .agent: "No matching agents."
        }
    }
}
