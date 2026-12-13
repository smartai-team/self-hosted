import SwiftUI
import UIKit

/// Horizontally scrollable pill tabs with Dynamic Type and Reduce Motion support.
struct SATPillTabStrip<Option: Hashable>: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let options: [SATSegmentOption<Option>]
    @Binding var selection: Option

    private var labelFont: Font {
        dynamicTypeSize.isAccessibilitySize ? .satBody.weight(.semibold) : .satCaption.weight(.semibold)
    }

    private var stripHeight: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 52 : 44
    }

    var body: some View {
        let p = theme.palette
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        pillButton(option: option, palette: p)
                            .id(option.value)
                    }
                }
                .padding(.horizontal, 16)
                .background(SATHorizontalScrollConfigurator())
            }
            .frame(height: stripHeight)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollClipDisabled(false)
            .onChange(of: selection) { _, next in
                withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(selection, anchor: .center)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Section tabs")
    }

    @ViewBuilder
    private func pillButton(option: SATSegmentOption<Option>, palette p: SATThemePalette) -> some View {
        let active = selection == option.value
        Button {
            guard selection != option.value else { return }
            SATHaptics.selection()
            withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                selection = option.value
            }
        } label: {
            HStack(spacing: 6) {
                if let icon = option.systemImage {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .symbolEffect(.bounce, value: active && !reduceMotion)
                }
                Text(option.title)
                    .font(labelFont)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(active ? Color.white : p.text)
            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 16 : 14)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 11 : 9)
            .background {
                Capsule()
                    .fill(active ? AnyShapeStyle(p.primary) : AnyShapeStyle(p.surface.opacity(0.94)))
                    .overlay {
                        if !active {
                            Capsule().stroke(p.border.opacity(0.45), lineWidth: 1)
                        }
                    }
                    .shadow(color: active ? p.primary.opacity(0.28) : .clear, radius: 8, y: 3)
            }
        }
        .buttonStyle(SATPressStyle())
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Locks the nearest enclosing scroll view to horizontal-only panning (no diagonal rubber-banding).
struct SATHorizontalScrollConfigurator: UIViewRepresentable {
    func makeUIView(context: Context) -> SATHorizontalScrollConfiguratorView {
        SATHorizontalScrollConfiguratorView()
    }

    func updateUIView(_ uiView: SATHorizontalScrollConfiguratorView, context: Context) {
        uiView.configureEnclosingScrollView()
    }
}

final class SATHorizontalScrollConfiguratorView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        configureEnclosingScrollView()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureEnclosingScrollView()
    }

    func configureEnclosingScrollView() {
        guard let scrollView = enclosingScrollView else { return }
        scrollView.isDirectionalLockEnabled = true
        scrollView.alwaysBounceVertical = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
    }
}

extension UIView {
    var enclosingScrollView: UIScrollView? {
        sequence(first: superview, next: { $0?.superview })
            .compactMap { $0 as? UIScrollView }
            .first
    }
}
