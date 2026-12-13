import Foundation

/// Branded paywall variants — copy uses tiers and honest guarantees, not fake trial days.
enum SATSubscriptionVariant: String, CaseIterable, Identifiable {
    case coreFreeTrial
    case proFreeTrialIncentive
    case coreVsProCompare
    case teamSeatsDiscount
    case automationUnlock
    case usageHeadroom
    case launchPromo

    var id: String { rawValue }

    var eyebrow: String {
        switch self {
        case .coreFreeTrial: "Step up from Starter"
        case .proFreeTrialIncentive: "Pro, with more upside"
        case .coreVsProCompare: "Pick your plan"
        case .teamSeatsDiscount: "Team pricing"
        case .automationUnlock: "Upgrade to unlock"
        case .usageHeadroom: "Included usage"
        case .launchPromo: "Launch pricing"
        }
    }

    var headline: String {
        switch self {
        case .coreFreeTrial: "Try Core risk-free"
        case .proFreeTrialIncentive: "Try Pro with launch perks"
        case .coreVsProCompare: "Core or Pro?"
        case .teamSeatsDiscount: "Better together at 3+ seats"
        case .automationUnlock: "Put agents on autopilot"
        case .usageHeadroom: "Keep your team moving"
        case .launchPromo: "Launch pricing is live"
        }
    }

    var subtitle: String {
        switch self {
        case .coreFreeTrial:
            "Starter stays free. Upgrade to Core for daily operations—cancel anytime before your next bill."
        case .proFreeTrialIncentive:
            "Stack launch savings with annual billing (~2 months free) and a larger included usage pool."
        case .coreVsProCompare:
            "Compare what changes between our paid tiers. Same isolated workspace—scale usage and runtime when you need it."
        case .teamSeatsDiscount:
            "Add 3 or more interactive seats and Core & Pro seat prices drop 10% automatically at checkout."
        case .automationUnlock:
            "Heartbeats, scheduled crons, and pulses need Core or Pro. Your agents can keep working while you're away."
        case .usageHeadroom:
            "You're nearing this period's included usage. Upgrade for a larger pool without slowing the team down."
        case .launchPromo:
            "Limited-time launch pricing on Core and Pro—applied automatically when you checkout on the web."
        }
    }

    var defaultPlan: SATPaidPlanId {
        switch self {
        case .proFreeTrialIncentive, .launchPromo: .pro
        default: .core
        }
    }

    var defaultInterval: SATBillingInterval {
        switch self {
        case .proFreeTrialIncentive: .yearly
        default: .monthly
        }
    }

    var showsPlanPicker: Bool {
        switch self {
        case .coreVsProCompare, .automationUnlock, .launchPromo: true
        default: false
        }
    }

    var showsTeamSeatStepper: Bool {
        self == .teamSeatsDiscount
    }

    var accent: SATSubscriptionAccent {
        switch self {
        case .proFreeTrialIncentive, .launchPromo: .pro
        case .teamSeatsDiscount: .team
        default: .core
        }
    }

    var primaryCTA: (SATPaidPlanId) -> String {
        { plan in
            switch self {
            case .teamSeatsDiscount:
                return "Set up team checkout"
            case .coreFreeTrial:
                return "Start on Core"
            case .proFreeTrialIncentive:
                return "Start on Pro"
            case .usageHeadroom:
                return "Upgrade to \(plan.label)"
            default:
                return "Upgrade to \(plan.label)"
            }
        }
    }

    var secondaryCTA: String { "Maybe later" }

    var highlightBadges: [String] {
        switch self {
        case .coreFreeTrial:
            return ["Cancel anytime", "Starter stays free"]
        case .proFreeTrialIncentive:
            return ["3× Core usage", "Launch savings", "Annual ~2 mo. free"]
        case .teamSeatsDiscount:
            return ["10% off Core & Pro seats", "Min. 3 interactive seats"]
        case .automationUnlock:
            return ["Pulses & crons", "Heartbeats"]
        case .usageHeadroom:
            return ["Larger usage pool", "Same workspace"]
        case .launchPromo:
            return ["\(SATSubscriptionCatalog.launchDiscountPercent)% off", "Auto-applied"]
        case .coreVsProCompare:
            return ["Most popular: Core", "Mission-critical: Pro"]
        }
    }
}

enum SATSubscriptionAccent {
    case core
    case pro
    case team

    var heroSymbol: String {
        switch self {
        case .core: "bolt.circle.fill"
        case .pro: "crown.fill"
        case .team: "person.3.fill"
        }
    }
}
