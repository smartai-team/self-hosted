import Foundation

/// Mirrors `multi-tenant-mclite/lib/defaultHomeDashboardLayout.ts`.
enum DashboardDefaultLayout {
    static let layoutVersion = 2

    static let items: [HomeLayoutItem] = [
        HomeLayoutItem(i: "starter_power_overview", x: 0, y: 0, w: 12, h: 5, type: "power_overview", payload: nil),
    ]
}
