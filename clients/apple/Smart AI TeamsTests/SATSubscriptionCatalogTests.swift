import XCTest
@testable import Smart_AI_Teams

final class SATSubscriptionCatalogTests: XCTestCase {
    func testWorkspaceYearlyIsTenTimesMonthly() {
        XCTAssertEqual(SATSubscriptionCatalog.workspaceYearlyDisplayUSD(plan: .core), 490)
        XCTAssertEqual(SATSubscriptionCatalog.workspaceYearlyDisplayUSD(plan: .pro), 1670)
    }

    func testLaunchDiscountMatchesSharedPercent() {
        let discounted = SATSubscriptionCatalog.usdAfterLaunchDiscount(49)
        XCTAssertEqual(discounted, 36.75)
    }

    func testAnnualSavingsIsAboutSeventeenPercent() {
        let pct = SATSubscriptionCatalog.annualSavingsPercent(plan: .core)
        XCTAssertEqual(pct, 17)
    }

    func testTeamDiscountEligibleAtThreeSeats() {
        let price = SATSubscriptionCatalog.displayPrice(
            plan: .core,
            interval: .monthly,
            launchActive: false,
            teamEligible: true
        )
        XCTAssertEqual(price.amount, 44.1)
        XCTAssertEqual(price.listAmount, 49)
    }

    func testCoreFeaturesIncludeAutomation() {
        let features = SATSubscriptionCatalog.checkoutFeatures(plan: .core)
        XCTAssertTrue(features.contains(where: { $0.localizedCaseInsensitiveContains("automation") }))
    }

    func testUsageComparisonIsRelativeToStarter() {
        XCTAssertEqual(
            SATSubscriptionCatalog.usageComparisonLine(
                plan: .core,
                currentPlan: nil,
                currentMonthlyUsage: 30
            ),
            "10× your current included usage"
        )
    }

    func testUsageComparisonIsRelativeToCurrentCoreWorkspace() {
        XCTAssertEqual(
            SATSubscriptionCatalog.usageComparisonLine(
                plan: .pro,
                currentPlan: .core,
                currentMonthlyUsage: 300
            ),
            "3× your current included usage"
        )
    }

    func testUsageComparisonIncludesExistingCapacity() {
        XCTAssertEqual(
            SATSubscriptionCatalog.usageComparisonLine(
                plan: .pro,
                currentPlan: .core,
                currentMonthlyUsage: 510
            ),
            "2.2× your current included usage"
        )
    }
}
