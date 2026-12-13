import SwiftUI

/// Smart AI Teams logo mark — uses bundled brand asset.
struct SATBrandMark: View {
    var size: CGFloat = 72
    var showGlow: Bool = true

    var body: some View {
        ZStack {
            if showGlow {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#4F46E5").opacity(0.22), Color.clear],
                            center: .center,
                            startRadius: 4,
                            endRadius: size * 0.72
                        )
                    )
                    .frame(width: size * 1.45, height: size * 1.45)
            }

            Image("SATLogo")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .shadow(color: Color(hex: "#4F46E5").opacity(0.28), radius: 14, y: 6)
        }
        .accessibilityLabel("Smart AI Teams")
    }
}
