import SwiftUI

struct SATFloatingTabBar<Tab: Hashable & CaseIterable>: View {
    @Environment(\.satTheme) private var theme
    @Binding var selection: Tab
    let title: (Tab) -> String
    let icon: (Tab) -> String
    var centerTab: Tab?
    var centerCelebrationTick: Int = 0

    @State private var centerCelebrating = false
    @State private var celebrationRingScale: CGFloat = 0.85

    var body: some View {
        let p = theme.palette
        HStack(spacing: 4) {
            ForEach(Array(Tab.allCases), id: \.self) { tab in
                let selected = selection == tab
                let isCenter = centerTab.map { $0 == tab } ?? false
                Button {
                    SATHaptics.selection()
                    withAnimation(SATMotion.springSnappy) { selection = tab }
                } label: {
                    if isCenter {
                        centerTabLabel(tab: tab, selected: selected, palette: p)
                    } else {
                        standardTabLabel(tab: tab, selected: selected, palette: p)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(6)
        .background {
            Capsule()
                .fill(p.surface.opacity(0.94))
                .shadow(color: p.shadowSoft, radius: 20, y: 10)
                .overlay(Capsule().stroke(p.border.opacity(0.45), lineWidth: 1))
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .onChange(of: centerCelebrationTick) { _, _ in
            guard centerTab != nil else { return }
            triggerCenterCelebration()
        }
    }

    @ViewBuilder
    private func standardTabLabel(tab: Tab, selected: Bool, palette p: SATThemePalette) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon(tab))
                .font(.system(size: 18, weight: selected ? .semibold : .regular))
                .symbolEffect(.bounce, value: selected)
            Text(title(tab))
                .font(.caption2.weight(selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? p.primary : p.textMuted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background {
            if selected {
                Capsule()
                    .fill(p.primarySoft.opacity(theme.colorScheme == .dark ? 0.45 : 0.85))
            }
        }
    }

    @ViewBuilder
    private func centerTabLabel(tab: Tab, selected: Bool, palette p: SATThemePalette) -> some View {
        let showCircle = selected || centerCelebrating
        VStack(spacing: 3) {
            ZStack {
                if centerCelebrating {
                    Circle()
                        .stroke(p.primary.opacity(0.45), lineWidth: 2)
                        .frame(width: 54, height: 54)
                        .scaleEffect(celebrationRingScale)
                        .opacity(centerCelebrating ? 0 : 1)
                }
                if showCircle {
                    Circle()
                        .fill(p.primary)
                        .frame(width: 46, height: 46)
                        .shadow(color: p.primary.opacity(0.35), radius: 10, y: 4)
                        .scaleEffect(centerCelebrating ? 1.08 : 1)
                }
                Image(systemName: icon(tab))
                    .font(.system(size: showCircle ? 20 : 18, weight: .semibold))
                    .foregroundStyle(showCircle ? Color.white : p.textMuted)
                    .symbolEffect(.bounce, value: selected || centerCelebrating)
            }
            .offset(y: showCircle ? -6 : 0)
            .animation(SATMotion.springSnappy, value: showCircle)
            .animation(SATMotion.springSnappy, value: centerCelebrating)
            Text(title(tab))
                .font(.caption2.weight(selected ? .bold : .medium))
                .foregroundStyle(selected ? p.primary : p.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, showCircle ? 2 : 0)
        .padding(.bottom, showCircle ? 6 : 10)
        .accessibilityHint(centerCelebrating ? "New agent activity" : "Primary chat tab")
    }

    private func triggerCenterCelebration() {
        SATHaptics.success()
        centerCelebrating = true
        celebrationRingScale = 0.85
        withAnimation(.easeOut(duration: 0.55)) {
            celebrationRingScale = 1.35
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(SATMotion.springSnappy) {
                centerCelebrating = false
            }
        }
    }
}
