import SwiftUI

struct SATTypingIndicator: View {
    enum Style { case bubble, inline }

    @Environment(\.satTheme) private var theme
    var style: Style = .bubble

    var body: some View {
        let p = theme.palette
        TimelineView(.periodic(from: .now, by: 0.42)) { context in
            let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.42) % 3
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(p.primary.opacity(phase == i ? 0.95 : 0.32))
                        .frame(width: 7, height: 7)
                        .offset(y: phase == i ? -4 : 0)
                        .animation(.easeInOut(duration: 0.22), value: phase)
                }
            }
            .padding(.horizontal, style == .bubble ? 14 : 4)
            .padding(.vertical, style == .bubble ? 12 : 8)
            .background {
                if style == .bubble {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(p.surface)
                        .shadow(color: p.shadowSoft, radius: 6, y: 3)
                }
            }
        }
    }
}
