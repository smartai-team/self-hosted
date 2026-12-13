import Foundation

enum DashboardLayoutLogic {
    private static let powerOverviewRows = 5

    static func resolveLayout(_ raw: [HomeLayoutItem], layoutVersion: Int?) -> [HomeLayoutItem] {
        let version = layoutVersion ?? 1
        let items = raw.isEmpty ? DashboardDefaultLayout.items : raw
        if version >= DashboardDefaultLayout.layoutVersion {
            return sortedForMobile(items)
        }
        return sortedForMobile(ensurePowerOverviewWidget(items))
    }

    static func sortedForMobile(_ items: [HomeLayoutItem]) -> [HomeLayoutItem] {
        items.sorted { lhs, rhs in
            if lhs.y != rhs.y { return lhs.y < rhs.y }
            return lhs.x < rhs.x
        }
    }

    static func bottomSpacing(for item: HomeLayoutItem) -> CGFloat {
        CGFloat(max(1, item.h)) * 10
    }

    static func isOfficeWidget(_ item: HomeLayoutItem) -> Bool {
        if item.widgetType == .officeView { return true }
        if item.widgetType == .link,
           item.payload?.embed == true,
           item.payload?.url?.trimmingCharacters(in: .whitespacesAndNewlines) == "/office" {
            return true
        }
        return false
    }

    static func isCompactMetricWidget(_ item: HomeLayoutItem) -> Bool {
        guard item.h <= 1 else { return false }
        switch item.widgetType {
        case .agentsCount, .tasks, .approvals, .notifications, .analytics:
            return true
        default:
            return false
        }
    }

    enum GridSection: Identifiable {
        case kpiRow([HomeLayoutItem])
        case widget(HomeLayoutItem)

        var id: String {
            switch self {
            case .kpiRow(let items): "kpi-\(items.map(\.id).joined(separator: "-"))"
            case .widget(let item): item.id
            }
        }
    }

    static func gridSections(from items: [HomeLayoutItem]) -> [GridSection] {
        var sections: [GridSection] = []
        var kpiBuffer: [HomeLayoutItem] = []

        func flushKPI() {
            guard !kpiBuffer.isEmpty else { return }
            sections.append(.kpiRow(kpiBuffer))
            kpiBuffer = []
        }

        for item in items {
            if isCompactMetricWidget(item) {
                kpiBuffer.append(item)
            } else {
                flushKPI()
                sections.append(.widget(item))
            }
        }
        flushKPI()
        return sections
    }

    /// Legacy dashboards had a fixed launch brief above the grid.
    private static func ensurePowerOverviewWidget(_ items: [HomeLayoutItem]) -> [HomeLayoutItem] {
        if items.contains(where: { $0.widgetType == .powerOverview }) { return items }
        let shifted = items.map { item in
            HomeLayoutItem(
                i: item.i, x: item.x, y: item.y + powerOverviewRows, w: item.w, h: item.h,
                type: item.type, payload: item.payload
            )
        }
        let overview = HomeLayoutItem(
            i: "power_overview", x: 0, y: 0, w: 12, h: powerOverviewRows,
            type: HomeWidgetType.powerOverview.rawValue, payload: nil
        )
        return [overview] + shifted
    }
}
