import Foundation

enum DashboardMetricTone {
    case indigo, emerald, amber, rose

    var analyticsMetricKey: String? {
        switch self {
        case .indigo: "apiRequests"
        case .emerald: "tasksCreated"
        case .amber: "comments"
        case .rose: "comments"
        }
    }
}

enum DashboardMetricTrendTone {
    case up, down, neutral
}

struct DashboardMetricTrend: Equatable {
    let label: String
    let tone: DashboardMetricTrendTone
}

struct DashboardEnrichedAgent: Identifiable, Equatable {
    let agent: AgentSummary
    let requests: Int?
    let lastSeenAt: String?

    var id: String { agent.id }
}

enum DashboardAnalyticsLogic {
    private static let sparklineFallback = [10.0, 25, 15, 30, 20, 45, 35]
    private static let sparklineLimit = 7

    static func formatInteger(_ value: Int?) -> String {
        guard let value else { return "0" }
        return value.formatted(.number.grouping(.automatic))
    }

    static func miniSeries(from series: [AnalyticsSeriesDay]?, metricKey: KeyPath<AnalyticsSeriesDay, Int?>, limit: Int = sparklineLimit) -> [Double] {
        guard let series, !series.isEmpty else { return [] }
        return series.suffix(limit).compactMap { day in
            guard let raw = day[keyPath: metricKey] else { return nil }
            return Double(max(0, raw))
        }
    }

    static func miniSeriesFromBacklog(_ series: [AnalyticsSeriesDay]?, limit: Int = sparklineLimit) -> [Double] {
        guard let series, !series.isEmpty else { return [] }
        var backlog = 0
        return series.suffix(limit).map { day in
            backlog = max(0, backlog + (day.tasksCreated ?? 0) - (day.tasksCompleted ?? 0))
            return Double(backlog)
        }
    }

    static func ensureMiniSeries(_ points: [Double], seed: Int) -> [Double] {
        let clean = points.filter { $0.isFinite && $0 >= 0 }
        if clean.count >= 2 { return Array(clean.suffix(sparklineLimit)) }
        let offset = max(1, seed % 9)
        return Self.sparklineFallback.enumerated().map { index, point in
            max(2, point + Double((offset + index * 2) % 7 - 3))
        }
    }

    static func computeTrend(_ points: [Double], preferLower: Bool = false) -> DashboardMetricTrend {
        guard points.count >= 2 else {
            return DashboardMetricTrend(label: "Stable", tone: .neutral)
        }
        let previous = points[points.count - 2]
        let current = points[points.count - 1]
        let delta = current - previous
        if abs(delta) < 0.0001 {
            return DashboardMetricTrend(label: "Stable", tone: .neutral)
        }
        let percent = previous == 0 ? (current == 0 ? 0 : 100) : (delta / abs(previous)) * 100
        if abs(percent) < 0.8 {
            return DashboardMetricTrend(label: "Stable", tone: .neutral)
        }
        let improved = preferLower ? delta < 0 : delta > 0
        return DashboardMetricTrend(
            label: formatTrendLabel(percent),
            tone: improved ? .up : .down
        )
    }

    static func analyticsTotal(_ analytics: AnalyticsSummaryResponse?, key: String) -> Int? {
        guard let totals = analytics?.totals else { return nil }
        switch key {
        case "apiRequests": return totals.apiRequests
        case "tasksCreated": return totals.tasksCreated
        case "tasksCompleted": return totals.tasksCompleted
        case "comments": return totals.comments
        case "tokens": return totals.tokens
        default: return nil
        }
    }

    static func analyticsLabel(for key: String) -> String {
        switch key {
        case "apiRequests": "API requests"
        case "tasksCreated": "Tasks created"
        case "tasksCompleted": "Tasks completed"
        case "comments": "Comments"
        case "tokens": "Tokens"
        default: key
        }
    }

    static func toneForAnalyticsMetric(_ key: String) -> DashboardMetricTone {
        switch key {
        case "tasksCreated", "tasksCompleted": .emerald
        case "comments": .amber
        case "tokens": .indigo
        default: .indigo
        }
    }

    static func chartPoints(from series: [AnalyticsSeriesDay]?, metricKey: String) -> [(label: String, value: Double)] {
        guard let series else { return [] }
        return series.compactMap { day in
            let label = day.day.map { String($0.suffix(5)) } ?? ""
            let value: Double
            switch metricKey {
            case "apiRequests": value = Double(day.apiRequests ?? 0)
            case "tasksCreated": value = Double(day.tasksCreated ?? 0)
            case "tasksCompleted": value = Double(day.tasksCompleted ?? 0)
            case "comments": value = Double(day.comments ?? 0)
            case "tokens": value = Double(day.tokens ?? 0)
            default: value = Double(day.apiRequests ?? 0)
            }
            return (label: label, value: value)
        }
    }

    private static func formatTrendLabel(_ percent: Double) -> String {
        let abs = abs(percent)
        let decimals = abs < 10 ? 1 : 0
        let value = (percent * pow(10, Double(decimals))).rounded() / pow(10, Double(decimals))
        let sign = value > 0 ? "+" : ""
        if decimals == 1 {
            return "\(sign)\(String(format: "%.1f", value))%"
        }
        return "\(sign)\(Int(value))%"
    }
}
