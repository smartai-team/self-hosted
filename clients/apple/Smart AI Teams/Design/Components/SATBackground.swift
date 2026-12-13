import SwiftUI

struct SATBackground: View {
    @Environment(\.satTheme) private var theme

    var body: some View {
        let p = theme.palette
        ZStack {
            LinearGradient(
                colors: [p.bg, p.bgEnd, p.bg],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Subtle grid — mission-control clarity
            Canvas { context, size in
                let step: CGFloat = 28
                var path = Path()
                stride(from: 0, through: size.width, by: step).forEach { x in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                stride(from: 0, through: size.height, by: step).forEach { y in
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(path, with: .color(p.border.opacity(0.12)), lineWidth: 0.5)
            }
            .ignoresSafeArea()

            Circle()
                .fill(p.primary.opacity(theme.colorScheme == .dark ? 0.16 : 0.11))
                .frame(width: 340, height: 340)
                .blur(radius: 70)
                .offset(x: 100, y: -200)
            Circle()
                .fill(p.primarySoft.opacity(theme.colorScheme == .dark ? 0.2 : 0.4))
                .frame(width: 280, height: 280)
                .blur(radius: 55)
                .offset(x: -120, y: 240)
            Ellipse()
                .fill(p.success.opacity(0.06))
                .frame(width: 200, height: 120)
                .blur(radius: 40)
                .offset(x: 60, y: 120)
        }
        .ignoresSafeArea()
    }
}
