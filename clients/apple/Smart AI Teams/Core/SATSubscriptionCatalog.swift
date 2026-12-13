import Foundation

/// Mirrors `shared/controlPlaneWorkspacePlans.ts` + `shared/launchPricing.ts` for iOS paywalls.
enum SATPaidPlanId: String, CaseIterable, Identifiable, Codable {
    case core
    case pro

    var id: String { rawValue }

    var label: String {
        switch self {
        case .core: "Core"
        case .pro: "Pro"
        }
    }

}

enum SATBillingInterval: String, CaseIterable, Identifiable {
    case monthly
    case yearly

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }
}

enum SATSubscriptionCatalog {
    static let launchDiscountPercent = 25
    static let teamDiscountPercent = 10
    static let teamMinInteractiveSeats = 3
    static let starterMonthlyUsage = 30
    static let workspaceMonthlyUsage: [SATPaidPlanId: Int] = [
        .core: 300,
        .pro: 900,
    ]

    static let workspaceMonthlyUSD: [SATPaidPlanId: Decimal] = [
        .core: 49,
        .pro: 167,
    ]

    static func usageComparisonLine(
        plan: SATPaidPlanId,
        currentPlan: SATPaidPlanId?,
        currentMonthlyUsage: Double?
    ) -> String {
        if plan == currentPlan {
            return "Your current included usage"
        }

        let currentBase = Double(currentPlan.flatMap { workspaceMonthlyUsage[$0] } ?? starterMonthlyUsage)
        let supplied = currentMonthlyUsage.flatMap { $0.isFinite ? $0 : nil }
        let current = max(1, supplied ?? currentBase)
        let targetBase = workspaceMonthlyUsage[plan].map(Double.init) ?? current
        let target: Double
        if let currentPlan, let existingBase = workspaceMonthlyUsage[currentPlan] {
            target = max(current, current + targetBase - Double(existingBase))
        } else {
            target = targetBase
        }

        guard target > current else {
            return "Below your current included usage"
        }
        let ratio = target / current
        let nearestWhole = Int(ratio.rounded())
        let multiplier: String
        if nearestWhole >= 2, abs(ratio - Double(nearestWhole)) < 0.04 {
            multiplier = String(nearestWhole)
        } else {
            multiplier = ratio.formatted(.number.precision(.fractionLength(0...1)))
        }
        return "\(multiplier)× your current included usage"
    }

    static func workspaceYearlyDisplayUSD(plan: SATPaidPlanId) -> Decimal {
        let monthly = workspaceMonthlyUSD[plan] ?? 0
        return (monthly * 10).rounded(scale: 2)
    }

    static func launchDiscountMultiplier() -> Decimal {
        Decimal(100 - launchDiscountPercent) / 100
    }

    static func usdAfterLaunchDiscount(_ amount: Decimal) -> Decimal {
        (amount * launchDiscountMultiplier()).rounded(scale: 2)
    }

    static func teamDiscountMultiplier(eligible: Bool) -> Decimal {
        eligible ? Decimal(90) / 100 : 1
    }

    static func annualSavingsPercent(plan: SATPaidPlanId) -> Int {
        let monthly = workspaceMonthlyUSD[plan] ?? 0
        guard monthly > 0 else { return 0 }
        let yearly = workspaceYearlyDisplayUSD(plan: plan)
        let fullYear = monthly * 12
        guard fullYear > 0 else { return 0 }
        let pct = (1 - (yearly / fullYear)) * 100
        return max(0, Int(NSDecimalNumber(decimal: pct).doubleValue.rounded()))
    }

    static func displayPrice(
        plan: SATPaidPlanId,
        interval: SATBillingInterval,
        launchActive: Bool,
        teamEligible: Bool = false
    ) -> SATPlanPriceDisplay {
        let list = interval == .monthly
            ? (workspaceMonthlyUSD[plan] ?? 0)
            : workspaceYearlyDisplayUSD(plan: plan)
        let teamAdjusted = (list * teamDiscountMultiplier(eligible: teamEligible)).rounded(scale: 2)
        let final = launchActive ? usdAfterLaunchDiscount(teamAdjusted) : teamAdjusted

        var subline: String?
        if launchActive {
            subline = "\(launchDiscountPercent)% launch pricing applied at checkout"
        } else if interval == .yearly {
            let pct = annualSavingsPercent(plan: plan)
            if pct > 0 { subline = "About \(pct)% less than paying monthly" }
        }
        if teamEligible {
            subline = [subline, "\(teamDiscountPercent)% team discount at \(teamMinInteractiveSeats)+ seats"]
                .compactMap { $0 }
                .joined(separator: " · ")
        }

        return SATPlanPriceDisplay(
            amount: final,
            listAmount: (launchActive || teamEligible) ? list : nil,
            periodSuffix: interval == .monthly ? "/mo" : "/yr",
            subline: subline
        )
    }

    static func checkoutFeatures(plan: SATPaidPlanId) -> [String] {
        switch plan {
        case .core:
            return [
                "Expanded included usage",
                "Everything in Starter",
                "2 GB agent file storage",
                "Unlimited agents & 100+ connectors",
                "Heartbeats, crons & automations",
                "Multi-user support",
            ]
        case .pro:
            return [
                "Expanded included usage for heavier work",
                "Everything in Core",
                "8 GB agent file storage",
                "Largest self-serve shared usage pool",
                "More runtime memory for heavy work",
                "Same isolated security model",
            ]
        }
    }
}

struct SATPlanPriceDisplay: Equatable {
    let amount: Decimal
    let listAmount: Decimal?
    let periodSuffix: String
    let subline: String?

    var formattedAmount: String { SATSubscriptionFormat.usd(amount) }
    var formattedListAmount: String? {
        guard let listAmount else { return nil }
        return SATSubscriptionFormat.usd(listAmount)
    }
}

enum SATSubscriptionFormat {
    static func usd(_ value: Decimal) -> String {
        let n = NSDecimalNumber(decimal: value)
        let whole = n.doubleValue.rounded()
        if abs(n.doubleValue - whole) < 0.005 {
            return "$\(Int(whole).formatted())"
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: n) ?? "$\(n)"
    }
}

private extension Decimal {
    func rounded(scale: Int) -> Decimal {
        var input = self
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }
}
