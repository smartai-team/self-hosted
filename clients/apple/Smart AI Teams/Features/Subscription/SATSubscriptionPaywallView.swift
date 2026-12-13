import SwiftUI
import SafariServices

struct SATSubscriptionPaywallView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var store: SATSubscriptionStore
    @Environment(\.dismiss) private var dismiss

    init(store: SATSubscriptionStore) {
        _store = Bindable(wrappedValue: store)
    }

    var body: some View {
        let p = theme.palette
        ZStack(alignment: .top) {
            paywallBackground(palette: p)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header(palette: p)
                    badgeRow(palette: p)
                    if store.variant.showsPlanPicker {
                        planPicker(palette: p)
                    } else {
                        focusedPlanCard(palette: p)
                    }
                    if store.variant.showsTeamSeatStepper {
                        teamSeatStepper(palette: p)
                    }
                    billingIntervalToggle(palette: p)
                    priceHero(palette: p)
                    featuresSection(palette: p)
                    ctaBlock(palette: p)
                    trustFooter(palette: p)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 36)
            }
        }
        .overlay(alignment: .topTrailing) {
            closeButton
                .padding(.top, 14)
                .padding(.trailing, 16)
        }
        .task { await store.refreshLaunchPricing(using: session) }
        .sheet(item: $store.safariURL) { url in
            SATSafariCheckoutSheet(url: url)
        }
    }

    private var closeButton: some View {
        Button {
            SATHaptics.light()
            store.dismiss()
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.palette.textMuted)
                .frame(width: 34, height: 34)
                .background(Circle().fill(theme.palette.surface.opacity(0.92)))
        }
        .buttonStyle(SATPressStyle())
        .accessibilityLabel("Close")
    }

    @ViewBuilder
    private func paywallBackground(palette p: SATThemePalette) -> some View {
        SATBackground()
        GeometryReader { geo in
            Circle()
                .fill(
                    RadialGradient(
                        colors: [accentColor(p).opacity(0.35), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: geo.size.width * 0.55
                    )
                )
                .frame(width: geo.size.width * 1.1, height: geo.size.width * 1.1)
                .offset(x: geo.size.width * 0.2, y: -geo.size.height * 0.12)
                .blur(radius: 2)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func header(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: store.variant.accent.heroSymbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        LinearGradient(
                            colors: [accentColor(p), p.primaryStrong],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: accentColor(p).opacity(0.35), radius: 14, y: 8)
                    .satStaggeredAppear(index: 0)

                VStack(alignment: .leading, spacing: 4) {
                    Text(store.variant.eyebrow.uppercased())
                        .font(.satCaption2.weight(.bold))
                        .tracking(1.6)
                        .foregroundStyle(p.textMuted)
                    Text(store.variant.headline)
                        .font(.satTitle2)
                        .foregroundStyle(p.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .satStaggeredAppear(index: 1)
            }

            Text(store.variant.subtitle)
                .font(.satSubheadline)
                .foregroundStyle(p.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .satStaggeredAppear(index: 2)
        }
        .padding(.top, 28)
    }

    @ViewBuilder
    private func badgeRow(palette p: SATThemePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(store.variant.highlightBadges.enumerated()), id: \.offset) { index, badge in
                    SATLabelPill(text: badge, tone: .accent)
                        .satStaggeredAppear(index: index + 2)
                }
            }
        }
    }

    @ViewBuilder
    private func planPicker(palette p: SATThemePalette) -> some View {
        HStack(spacing: 12) {
            ForEach(plansForCurrentWorkspace) { plan in
                planCard(plan: plan, selected: store.selectedPlan == plan, palette: p) {
                    SATHaptics.selection()
                    withAnimation(SATMotion.spring(reduceMotion: reduceMotion)) {
                        store.selectedPlan = plan
                    }
                }
            }
        }
    }

    private var plansForCurrentWorkspace: [SATPaidPlanId] {
        switch store.currentPlan {
        case .core:
            return [.pro]
        case .pro:
            return [.pro]
        case nil:
            return SATPaidPlanId.allCases
        }
    }

    @ViewBuilder
    private func focusedPlanCard(palette p: SATThemePalette) -> some View {
        planCard(plan: store.selectedPlan, selected: true, palette: p, emphasize: true) {}
    }

    @ViewBuilder
    private func planCard(
        plan: SATPaidPlanId,
        selected: Bool,
        palette p: SATThemePalette,
        emphasize: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let teamEligible = store.variant.showsTeamSeatStepper && store.teamSeatCount >= SATSubscriptionCatalog.teamMinInteractiveSeats
        let price = SATSubscriptionCatalog.displayPrice(
            plan: plan,
            interval: store.billingInterval,
            launchActive: store.launchActive,
            teamEligible: teamEligible
        )

        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(plan.label)
                        .font(.satHeadline)
                        .foregroundStyle(p.text)
                    if plan == .core, store.variant == .coreVsProCompare {
                        SATLabelPill(text: "Popular", tone: .accent)
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(p.primary)
                    }
                }
                Text(
                    SATSubscriptionCatalog.usageComparisonLine(
                        plan: plan,
                        currentPlan: store.currentPlan,
                        currentMonthlyUsage: store.currentMonthlyUsage
                    )
                )
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .multilineTextAlignment(.leading)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let list = price.formattedListAmount {
                        Text(list)
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(p.textMuted)
                            .strikethrough()
                    }
                    Text(price.formattedAmount)
                        .font(.satTitle3)
                        .foregroundStyle(p.text)
                    Text(price.periodSuffix)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground(selected: selected || emphasize, palette: p, plan: plan))
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(selected || emphasize ? accentForPlan(plan, p).opacity(0.55) : p.border.opacity(0.45), lineWidth: selected || emphasize ? 2 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous))
        }
        .buttonStyle(SATPressStyle())
        .disabled(emphasize)
    }

    @ViewBuilder
    private func teamSeatStepper(palette p: SATThemePalette) -> some View {
        SATCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Interactive seats")
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text("Team discount applies at \(SATSubscriptionCatalog.teamMinInteractiveSeats)+ seats. Lite seats stay at list price.")
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                HStack(spacing: 16) {
                    stepperButton(systemImage: "minus", palette: p) {
                        store.teamSeatCount = max(SATSubscriptionCatalog.teamMinInteractiveSeats, store.teamSeatCount - 1)
                    }
                    Text("\(store.teamSeatCount)")
                        .font(.satTitle3)
                        .foregroundStyle(p.text)
                        .frame(minWidth: 36)
                    stepperButton(systemImage: "plus", palette: p) {
                        store.teamSeatCount = min(24, store.teamSeatCount + 1)
                    }
                    Spacer()
                    if store.teamSeatCount >= SATSubscriptionCatalog.teamMinInteractiveSeats {
                        SATLabelPill(text: "\(SATSubscriptionCatalog.teamDiscountPercent)% off", tone: .success)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func stepperButton(systemImage: String, palette p: SATThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: {
            SATHaptics.selection()
            action()
        }) {
            Image(systemName: systemImage)
                .font(.body.weight(.bold))
                .foregroundStyle(p.primaryStrong)
                .frame(width: 40, height: 40)
                .background(Circle().fill(p.primarySoft.opacity(0.65)))
        }
        .buttonStyle(SATPressStyle())
    }

    @ViewBuilder
    private func billingIntervalToggle(palette p: SATThemePalette) -> some View {
        SATSegmentedControl(
            options: SATBillingInterval.allCases.map { SATSegmentOption($0.rawValue, title: $0.shortLabel) },
            selection: Binding(
                get: { store.billingInterval.rawValue },
                set: { raw in
                    if let next = SATBillingInterval(rawValue: raw) {
                        store.billingInterval = next
                    }
                }
            )
        )
        if store.billingInterval == .yearly {
            Text("Yearly workspace plans bill ~10× monthly—about two months free vs paying month to month.")
                .font(.satCaption)
                .foregroundStyle(p.textMuted)
        }
    }

    @ViewBuilder
    private func priceHero(palette p: SATThemePalette) -> some View {
        let teamEligible = store.variant.showsTeamSeatStepper && store.teamSeatCount >= SATSubscriptionCatalog.teamMinInteractiveSeats
        let price = SATSubscriptionCatalog.displayPrice(
            plan: store.selectedPlan,
            interval: store.billingInterval,
            launchActive: store.launchActive,
            teamEligible: teamEligible
        )
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let list = price.formattedListAmount {
                    Text(list)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                        .strikethrough()
                }
                Text(price.formattedAmount + price.periodSuffix)
                    .font(.satDisplayHero)
                    .foregroundStyle(p.text)
            }
            Text(
                SATSubscriptionCatalog.usageComparisonLine(
                    plan: store.selectedPlan,
                    currentPlan: store.currentPlan,
                    currentMonthlyUsage: store.currentMonthlyUsage
                )
            )
                .font(.satSubheadline)
                .foregroundStyle(p.textMuted)
            if let subline = price.subline {
                Text(subline)
                    .font(.satCaption.weight(.semibold))
                    .foregroundStyle(p.primaryStrong)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func featuresSection(palette p: SATThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What's included")
                .font(.satCaption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(p.textMuted)
            ForEach(Array(SATSubscriptionCatalog.checkoutFeatures(plan: store.selectedPlan).enumerated()), id: \.offset) { index, feature in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkle")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.primary)
                        .padding(.top, 3)
                    Text(feature)
                        .font(.satSubheadline)
                        .foregroundStyle(p.text)
                }
                .satStaggeredAppear(index: index)
            }
        }
    }

    @ViewBuilder
    private func ctaBlock(palette p: SATThemePalette) -> some View {
        VStack(spacing: 10) {
            SATButton(
                title: store.variant.primaryCTA(store.selectedPlan),
                systemImage: "arrow.up.right",
                isLoading: store.checkoutBusy
            ) {
                Task { await store.beginCheckout(session: session) }
            }

            Button {
                SATHaptics.light()
                store.dismiss()
                dismiss()
            } label: {
                Text(store.variant.secondaryCTA)
                    .font(.satSubheadline.weight(.semibold))
                    .foregroundStyle(p.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(SATPressStyle())

            if let error = store.checkoutError {
                Text(error)
                    .font(.satCaption)
                    .foregroundStyle(p.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func trustFooter(palette p: SATThemePalette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(p.textMuted)
            Text("Payments processed by Stripe. Manage billing anytime under Usage on the web.")
                .font(.satCaption2)
                .foregroundStyle(p.textMuted)
        }
        .padding(.top, 4)
    }

    private func accentColor(_ p: SATThemePalette) -> Color {
        switch store.variant.accent {
        case .core: p.primary
        case .pro: Color(hex: "#7c3aed")
        case .team: Color(hex: "#0891b2")
        }
    }

    private func accentForPlan(_ plan: SATPaidPlanId, _ p: SATThemePalette) -> Color {
        plan == .pro ? Color(hex: "#7c3aed") : p.primary
    }

    private func cardBackground(selected: Bool, palette p: SATThemePalette, plan: SATPaidPlanId) -> some ShapeStyle {
        if selected {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [p.surface, accentForPlan(plan, p).opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        return AnyShapeStyle(p.surface.opacity(0.96))
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

struct SATSafariCheckoutSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

struct SATSubscriptionPaywallModifier: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Bindable var store: SATSubscriptionStore

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: $store.isPresented) {
                SATSubscriptionPaywallView(store: store)
                    .satModalEnvironments(session: session, theme: theme)
            }
    }
}

extension View {
    func satSubscriptionPaywall(store: SATSubscriptionStore) -> some View {
        modifier(SATSubscriptionPaywallModifier(store: store))
    }
}

#if DEBUG
struct SATSubscriptionPaywall_Previews: PreviewProvider {
    static var previews: some View {
        let session = AppSession()
        let theme = SATTheme()
        let store = SATSubscriptionStore()
        store.launchActive = true
        return Group {
            SATSubscriptionPaywallView(store: store)
                .satModalEnvironments(session: session, theme: theme)
                .onAppear { store.present(.coreFreeTrial) }

            SATSubscriptionPaywallView(store: store)
                .satModalEnvironments(session: session, theme: theme)
                .onAppear { store.present(.proFreeTrialIncentive) }
        }
    }
}
#endif
