import SwiftUI

enum SATMotion {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
    static let springSnappy = Animation.spring(response: 0.28, dampingFraction: 0.78)
    static let easeOut = Animation.easeOut(duration: 0.22)
    static let popupFade = Animation.easeOut(duration: 0.2)
    static let popupSpring = Animation.spring(response: 0.32, dampingFraction: 0.86)

    static func spring(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.01) : spring
    }

    static func springSnappy(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.01) : springSnappy
    }
}

struct SATStaggeredAppear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 14)
            .animation(
                reduceMotion ? .easeOut(duration: 0.01) : SATMotion.spring.delay(Double(index) * 0.06),
                value: visible
            )
            .onAppear { visible = true }
    }
}

extension View {
    func satStaggeredAppear(index: Int = 0) -> some View {
        modifier(SATStaggeredAppear(index: index))
    }
}

struct SATPulseModifier: ViewModifier {
    @State private var pulsing = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(pulsing ? 1.04 : 1)
            .opacity(pulsing ? 0.92 : 1)
            .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: pulsing)
            .onAppear { pulsing = true }
    }
}

extension View {
    func satPulse() -> some View {
        modifier(SATPulseModifier())
    }
}
