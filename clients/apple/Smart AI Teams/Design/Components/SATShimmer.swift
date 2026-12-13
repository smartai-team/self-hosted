import SwiftUI

struct SATShimmer: View {
    @Environment(\.satTheme) private var theme
    @State private var phase: CGFloat = 0

    var body: some View {
        let p = theme.palette
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(p.surfaceMuted)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [
                            p.surfaceMuted.opacity(0.3),
                            p.surface.opacity(0.9),
                            p.surfaceMuted.opacity(0.3),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.6)
                    .offset(x: -geo.size.width * 0.3 + phase * geo.size.width * 1.2)
                }
                .mask(RoundedRectangle(cornerRadius: 12, style: .continuous))
            )
            .onAppear {
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

/// Text sweep while the agent is thinking.
/// Adapted from the lightweight unit-point approach used by markiv/SwiftUI-Shimmer,
/// but kept local so the sweep is masked to the actual label instead of a wider row.
private struct SATThinkingShimmerModifier: ViewModifier {
    @Environment(\.satTheme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection

    var active: Bool = true
    var bandSize: CGFloat = 0.35

    @State private var isInitialState = true

    private var min: CGFloat { 0 - bandSize }
    private var max: CGFloat { 1 + bandSize }

    private var startPoint: UnitPoint {
        if layoutDirection == .rightToLeft {
            isInitialState ? UnitPoint(x: max, y: min) : UnitPoint(x: 0, y: 1)
        } else {
            isInitialState ? UnitPoint(x: min, y: min) : UnitPoint(x: 1, y: 1)
        }
    }

    private var endPoint: UnitPoint {
        if layoutDirection == .rightToLeft {
            isInitialState ? UnitPoint(x: 1, y: 0) : UnitPoint(x: min, y: max)
        } else {
            isInitialState ? UnitPoint(x: 0, y: 0) : UnitPoint(x: max, y: max)
        }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content
                .overlay {
                    LinearGradient(
                        gradient: Gradient(colors: [
                            .clear,
                            theme.palette.primary.opacity(0.9),
                            .white.opacity(0.95),
                            theme.palette.primary.opacity(0.9),
                            .clear,
                        ]),
                        startPoint: startPoint,
                        endPoint: endPoint
                    )
                    .mask(content)
                    .allowsHitTesting(false)
                }
                .animation(.linear(duration: 1.45).delay(0.1).repeatForever(autoreverses: false), value: isInitialState)
                .onAppear {
                    DispatchQueue.main.async { isInitialState = false }
                }
                .onChange(of: active) { _, isOn in
                    isInitialState = !isOn
                    if isOn {
                        DispatchQueue.main.async { isInitialState = false }
                    }
                }
        } else {
            content
        }
    }
}

struct SATShimmerStack: View {
    var rows: Int = 4

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<rows, id: \.self) { i in
                SATShimmer()
                    .frame(height: i == 0 ? 72 : 56)
            }
        }
        .padding(.horizontal, 16)
    }
}

extension View {
    func satShimmer() -> some View {
        overlay { SATShimmer() }
    }

    func satThinkingShimmer(active: Bool = true) -> some View {
        modifier(SATThinkingShimmerModifier(active: active))
    }
}
