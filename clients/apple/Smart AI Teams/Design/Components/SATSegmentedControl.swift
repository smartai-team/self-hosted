import SwiftUI

/// Sliding-pill segmented control — use instead of paging between primary task views.
struct SATSegmentedControl<Option: Hashable>: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var pillNamespace

    let options: [SATSegmentOption<Option>]
    @Binding var selection: Option

    private var labelFont: Font {
        dynamicTypeSize.isAccessibilitySize ? .satBody.weight(.semibold) : .satCaption.weight(.semibold)
    }

    var body: some View {
        let p = theme.palette
        HStack(spacing: 4) {
            ForEach(options) { option in
                let active = selection == option.value
                Button {
                    guard selection != option.value else { return }
                    SATHaptics.selection()
                    withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.systemImage {
                            Image(systemName: icon)
                                .font(.caption.weight(.semibold))
                                .symbolEffect(.bounce, value: active && !reduceMotion)
                        }
                        Text(option.title)
                            .font(labelFont)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(active ? Color.white : p.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 6)
                    .background {
                        if active {
                            Capsule()
                                .fill(p.primary)
                                .shadow(color: p.primary.opacity(0.35), radius: 8, y: 3)
                                .matchedGeometryEffect(id: "sat-segment-pill", in: pillNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4)
        .background {
            Capsule()
                .fill(p.surfaceMuted.opacity(theme.colorScheme == .dark ? 0.55 : 0.72))
                .overlay(Capsule().stroke(p.border.opacity(0.35), lineWidth: 1))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }
}

struct SATSegmentOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let systemImage: String?

    var id: String {
        if let systemImage {
            return "\(value)-\(systemImage)"
        }
        return "\(value)"
    }

    init(_ value: Value, title: String, systemImage: String? = nil) {
        self.value = value
        self.title = title
        self.systemImage = systemImage
    }
}
