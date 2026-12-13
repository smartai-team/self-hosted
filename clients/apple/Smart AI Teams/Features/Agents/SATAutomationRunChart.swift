import SwiftUI

struct SATAutomationRunChart: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let buckets: [SATAutomationDayBucket]

    @State private var appeared = false

    private let plotHeight: CGFloat = 112

    var body: some View {
        let maxTotal = max(1, buckets.map(\.drawnTotal).max() ?? 1)
        let ticks = SATAutomationHistory.tickIndices(length: buckets.count)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                    barColumn(bucket, index: index, maxTotal: maxTotal)
                }
            }
            .frame(height: plotHeight)

            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 0.5))
                path.addLine(to: CGPoint(x: size.width, y: 0.5))
                context.stroke(
                    path,
                    with: .color(theme.palette.border),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            }
            .frame(height: 1)
            .accessibilityHidden(true)
            tickLabels(ticks)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .onAppear { appeared = true }
    }

    private var accessibilitySummary: String {
        let totals = SATAutomationHistory.totals(buckets)
        return "Run history, last 30 days. \(totals.succeeded) succeeded, \(totals.failed) failed, \(totals.running) running."
    }

    private func barColumn(_ bucket: SATAutomationDayBucket, index: Int, maxTotal: Int) -> some View {
        let fraction = bucket.drawnTotal > 0
            ? max(0.12, CGFloat(bucket.drawnTotal) / CGFloat(maxTotal))
            : 0
        let barHeight = plotHeight * fraction
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if bucket.drawnTotal == 0 {
                Capsule()
                    .fill(theme.palette.textMuted.opacity(0.28))
                    .frame(height: 4)
                    .frame(maxWidth: 8)
            } else {
                stackedBar(bucket, height: barHeight)
                    .frame(maxWidth: 8)
                    .frame(height: barHeight)
                    .clipShape(Capsule())
                    .scaleEffect(y: appeared || reduceMotion ? 1 : 0.04, anchor: .bottom)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.78).delay(Double(min(index, 24)) * 0.012),
                        value: appeared
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private func stackedBar(_ bucket: SATAutomationDayBucket, height: CGFloat) -> some View {
        let weights = CGFloat(max(bucket.drawnTotal, 1))
        return VStack(spacing: 0) {
            if bucket.running > 0 {
                runningColor
                    .frame(height: segmentHeight(bucket.running, weights: weights, barHeight: height))
                    .opacity(reduceMotion ? 1 : 0.85)
            }
            if bucket.succeeded > 0 {
                theme.palette.success
                    .frame(height: segmentHeight(bucket.succeeded, weights: weights, barHeight: height))
            }
            if bucket.failed > 0 {
                theme.palette.danger
                    .frame(height: segmentHeight(bucket.failed, weights: weights, barHeight: height))
            }
        }
    }

    private func segmentHeight(_ count: Int, weights: CGFloat, barHeight: CGFloat) -> CGFloat {
        max(2, barHeight * CGFloat(count) / weights)
    }

    private var runningColor: Color { Color(hex: "#22d3ee") }

    private func tickLabels(_ ticks: [Int]) -> some View {
        GeometryReader { geo in
            let count = CGFloat(max(buckets.count, 1))
            ForEach(ticks, id: \.self) { index in
                if buckets.indices.contains(index) {
                    let center = (CGFloat(index) + 0.5) / count * geo.size.width
                    Text(SATAutomationHistory.chartDayLabel(buckets[index].day))
                        .font(.satFootnote)
                        .foregroundStyle(theme.palette.textMuted)
                        .fixedSize()
                        .position(x: min(max(center, 22), geo.size.width - 22), y: 9)
                }
            }
        }
        .frame(height: 18)
    }
}
