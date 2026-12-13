import SwiftUI

struct DashboardAnalyticsChartWidget: View {
    @Environment(\.satTheme) private var theme
    @Bindable var model: DashboardViewModel
    let item: HomeLayoutItem

    private var metricKey: String {
        item.payload?.metricKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? item.payload!.metricKey!
            : "apiRequests"
    }

    private var title: String {
        let custom = item.payload?.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? DashboardAnalyticsLogic.analyticsLabel(for: metricKey) : custom
    }

    private var chartData: [(label: String, value: Double)] {
        DashboardAnalyticsLogic.chartPoints(from: model.analytics?.series, metricKey: metricKey)
    }

    var body: some View {
        DashboardWidgetShell(title: title, subtitle: "Workspace activity · \(model.dateRange.label)") {
            if model.loadingAnalytics {
                RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.75))
                    .frame(height: 120)
                    .satShimmer()
            } else if chartData.isEmpty {
                emptyState
            } else {
                DashboardActivityChart(data: chartData, accent: theme.palette.primaryStrong)
                    .frame(height: 120)
            }
        }
    }

    private var emptyState: some View {
        Text("Activity data will appear after your team runs a few workflows.")
            .font(.caption)
            .foregroundStyle(theme.palette.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }
}

struct DashboardActivityChart: View {
    let data: [(label: String, value: Double)]
    var accent: Color

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let pad = EdgeInsets(top: 8, leading: 4, bottom: 18, trailing: 4)
            let coords = chartCoordinates(width: width, height: height, pad: pad)
            ZStack(alignment: .bottomLeading) {
                chartGrid(width: width, height: height, pad: pad, maxY: maxValue)
                if coords.count >= 2 {
                    chartArea(coords: coords, width: width, height: height, pad: pad)
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.22), accent.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    chartLine(coords: coords)
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    ForEach(Array(coords.enumerated()), id: \.offset) { index, point in
                        Circle()
                            .fill(accent.opacity(0.95))
                            .frame(width: index == coords.count - 1 ? 6 : 4, height: index == coords.count - 1 ? 6 : 4)
                            .position(point)
                    }
                }
                xLabels(width: width, height: height, pad: pad, coords: coords)
            }
        }
    }

    private var maxValue: Double {
        max(1, data.map(\.value).max() ?? 1)
    }

    private func chartCoordinates(width: CGFloat, height: CGFloat, pad: EdgeInsets) -> [CGPoint] {
        guard data.count >= 2 else { return [] }
        let chartWidth = width - pad.leading - pad.trailing
        let chartHeight = height - pad.top - pad.bottom
        return data.enumerated().map { index, point in
            let x = pad.leading + (CGFloat(index) * chartWidth) / CGFloat(max(1, data.count - 1))
            let y = pad.top + chartHeight - (CGFloat(point.value) / CGFloat(maxValue)) * chartHeight
            return CGPoint(x: x, y: y)
        }
    }

    private func chartLine(coords: [CGPoint]) -> Path {
        var path = Path()
        for (index, point) in coords.enumerated() {
            if index == 0 { path.move(to: point) }
            else { path.addLine(to: point) }
        }
        return path
    }

    private func chartArea(coords: [CGPoint], width: CGFloat, height: CGFloat, pad: EdgeInsets) -> Path {
        var path = chartLine(coords: coords)
        if let last = coords.last, let first = coords.first {
            path.addLine(to: CGPoint(x: last.x, y: height - pad.bottom))
            path.addLine(to: CGPoint(x: first.x, y: height - pad.bottom))
            path.closeSubpath()
        }
        return path
    }

    @ViewBuilder
    private func chartGrid(width: CGFloat, height: CGFloat, pad: EdgeInsets, maxY: Double) -> some View {
        let chartHeight = height - pad.top - pad.bottom
        ForEach(0..<3, id: \.self) { index in
            let y = pad.top + (CGFloat(index) * chartHeight) / 2
            Path { path in
                path.move(to: CGPoint(x: pad.leading, y: y))
                path.addLine(to: CGPoint(x: width - pad.trailing, y: y))
            }
            .stroke(Color.white.opacity(0.06), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func xLabels(width: CGFloat, height: CGFloat, pad: EdgeInsets, coords: [CGPoint]) -> some View {
        let step = max(1, coords.count / 5)
        ForEach(Array(coords.enumerated()), id: \.offset) { index, point in
            if index % step == 0 || index == coords.count - 1 {
                Text(data[index].label)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .position(x: point.x, y: height - 6)
            }
        }
    }
}
