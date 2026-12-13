import Foundation
import SwiftUI

@Observable
final class SATSubscriptionStore {
    // Swift 6.2 can crash releasing an implicitly isolated store during session teardown.
    nonisolated deinit {}

    var isPresented = false
    var variant: SATSubscriptionVariant = .coreVsProCompare
    var selectedPlan: SATPaidPlanId = .core
    var billingInterval: SATBillingInterval = .monthly
    var teamSeatCount = SATSubscriptionCatalog.teamMinInteractiveSeats
    var launchActive = false
    var currentPlan: SATPaidPlanId?
    var currentMonthlyUsage: Double?
    var checkoutBusy = false
    var checkoutError: String?
    var safariURL: URL?

    @MainActor
    func present(_ variant: SATSubscriptionVariant, preferredPlan: SATPaidPlanId? = nil) {
        self.variant = variant
        selectedPlan = preferredPlan ?? variant.defaultPlan
        billingInterval = variant.defaultInterval
        if variant.showsTeamSeatStepper {
            teamSeatCount = max(SATSubscriptionCatalog.teamMinInteractiveSeats, teamSeatCount)
        }
        checkoutError = nil
        checkoutBusy = false
        isPresented = true
        SATHaptics.light()
    }

    @MainActor
    func dismiss() {
        isPresented = false
        checkoutBusy = false
        checkoutError = nil
    }

    @MainActor
    func refreshLaunchPricing(using session: AppSession) async {
        guard !session.usePreviewData, let api = session.makeTenantAPI() else {
            launchActive = true
            return
        }
        do {
            async let plansRequest = api.fetchPlatformPlans()
            async let meRequest = api.fetchPlatformMe(usageDetail: false)
            let (plans, me) = try await (plansRequest, meRequest)
            launchActive = plans.launchPricing?.active == true
            let rawPlan = me.tenant?.plan?.lowercased()
            currentPlan = rawPlan.flatMap(SATPaidPlanId.init(rawValue:))
            currentMonthlyUsage = me.limits?.monthlyRequests
            if currentPlan == .core, selectedPlan == .core {
                selectedPlan = .pro
            }
        } catch {
            launchActive = false
        }
    }

    @MainActor
    func beginCheckout(session: AppSession) async {
        checkoutError = nil
        guard !session.usePreviewData else {
            checkoutError = "Checkout is unavailable in preview mode."
            return
        }

        if variant == .teamSeatsDiscount {
            openTeamCheckout()
            return
        }

        guard let api = session.makeTenantAPI() else {
            checkoutError = "Workspace not connected."
            return
        }

        checkoutBusy = true
        defer { checkoutBusy = false }

        do {
            let base = session.tenantBaseURL?.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
            let success = "\(base)/usage?billing=success"
            let cancel = "\(base)/usage?billing=cancelled"
            let resp = try await api.beginBillingCheckout(
                plan: selectedPlan.rawValue,
                billingInterval: billingInterval.rawValue,
                successUrl: success,
                cancelUrl: cancel
            )
            guard let urlString = resp.url, let url = URL(string: urlString) else {
                checkoutError = "Checkout could not be started."
                return
            }
            safariURL = url
            SATHaptics.success()
        } catch {
            checkoutError = UserFacingError.message(for: error)
        }
    }

    @MainActor
    private func openTeamCheckout() {
        var components = URLComponents(url: AppConfig.controlPlaneBaseURL.appending(path: "/workspaces"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "teamCheckout", value: "1"),
            URLQueryItem(name: "plan", value: selectedPlan.rawValue),
            URLQueryItem(name: "seats", value: String(teamSeatCount)),
        ]
        guard let url = components?.url else {
            checkoutError = "Could not open team checkout."
            return
        }
        safariURL = url
        SATHaptics.success()
    }
}

private struct SATSubscriptionStoreKey: EnvironmentKey {
    static let defaultValue = SATSubscriptionStore()
}

extension EnvironmentValues {
    var satSubscriptionStore: SATSubscriptionStore {
        get { self[SATSubscriptionStoreKey.self] }
        set { self[SATSubscriptionStoreKey.self] = newValue }
    }
}

extension APIError {
    var isPaidPlanRequired: Bool {
        code == "PAID_PLAN_REQUIRED" || statusCode == 402
    }
}
