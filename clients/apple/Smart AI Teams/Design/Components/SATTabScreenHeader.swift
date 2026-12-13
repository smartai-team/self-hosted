import SwiftUI

/// Inline tab title aligned with Tasks / Agents (no large navigation bar).
struct SATTabScreenHeader: View {
    @Environment(\.satTheme) private var theme
    let title: String

    var body: some View {
        Text(title)
            .font(.satTitle2)
            .foregroundStyle(theme.palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
    }
}
