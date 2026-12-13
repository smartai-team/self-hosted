import SwiftUI
import Charts
import OSLog

/// Native rendering only: no WebView, script evaluator, network maps or actions.
struct SATChatVisualReply: View {
    let markdown: String
    let streaming: Bool
    @Environment(\.satTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(SATChatVisuals.segments(markdown, streaming: streaming).enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .markdown(let text):
                    SATChatMarkdownText(markdown: text, style: .assistant, alreadyPrepared: true, linkAgentMentions: true)
                case .visual(let source, let closed):
                    SATVisualBlock(source: source, streaming: streaming && !closed)
                }
            }
        }
    }
}

private struct SATVisualBlock: View {
    let source: String
    let streaming: Bool
    @State private var lastReady: SATChatVisuals.Program?
    @State private var traceCount = 0
    private static let log = Logger(subsystem: "app.smartaiteam.com", category: "chat.visual")
    private var result: SATChatVisuals.Result { SATChatVisuals.parse(source, streaming: streaming) }

    var body: some View {
        Group {
            switch result {
            case .ready(let program): SATVisualProgram(program: program)
            case .waiting:
                if let lastReady { SATVisualProgram(program: lastReady) }
                else { SATVisualStatus(waiting: true) }
            case .failed: SATVisualStatus(waiting: false)
            }
        }
        .onChange(of: result, initial: true) { _, value in
            switch value {
            case .ready(let program): lastReady = program
            case .failed: lastReady = nil
            case .waiting: break
            }
            // Bounded local diagnostics. Never include source, labels or values.
            guard traceCount < 8 else { return }; traceCount += 1
            let outcome: String
            switch value { case .ready: outcome = "ready"; case .waiting: outcome = "waiting"; case .failed(let error): outcome = error.rawValue }
            Self.log.info("format=sat-openui-pilot-v1 outcome=\(outcome, privacy: .public) streaming=\(streaming) characters=\(source.utf16.count)")
        }
    }
}

private struct SATVisualStatus: View {
    let waiting: Bool
    @Environment(\.satTheme) private var theme
    var body: some View {
        Label(waiting ? "Preparing visual…" : "Visual unavailable. You can ask for a text summary.", systemImage: waiting ? "chart.xyaxis.line" : "exclamationmark.circle")
            .font(.satCaption).foregroundStyle(theme.palette.textMuted)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(theme.palette.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(waiting ? "Preparing interactive visual" : "Visual unavailable. You can ask for a text summary.")
    }
}

struct SATVisualProgram: View {
    let program: SATChatVisuals.Program
    @Environment(\.satTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(program.title).font(.satHeadline).foregroundStyle(theme.palette.text).accessibilityAddTraits(.isHeader)
            ForEach(Array(program.views.enumerated()), id: \.offset) { _, visual in
                SATNativeVisual(visual: visual)
            }
        }
    }
}

private struct SATNativeVisual: View {
    let visual: SATChatVisuals.Visual
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(visual.title).font(.satSubheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            switch visual.content {
            case .bars(let unit, let rows): SATVisualBars(unit: unit, rows: rows)
            case .line(let unit, let labels, let series): SATVisualLine(unit: unit, labels: labels, series: series)
            case .pie(let unit, let rows): SATVisualPie(unit: unit, rows: rows)
            case .table(let columns, let rows): SATVisualTable(columns: columns, rows: rows)
            case .plan(let items): SATVisualPlan(items: items)
            case .metrics(let cards): SATVisualMetrics(cards: cards)
            case .map(let locations): SATVisualMap(locations: locations)
            }
        }
        .font(.satBody).foregroundStyle(theme.palette.text)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.palette.border, lineWidth: 1))
        .opacity(appeared || reduceMotion ? 1 : 0)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { appeared = true } }
    }
}

func visualNumber(_ value: Double) -> String {
    // Detail and VoiceOver readouts retain supplied precision; very small
    // non-zero values use scientific notation instead of rounding to zero.
    if value != 0 && abs(value) < 0.000001 {
        return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...17)))
    }
    return value.formatted(.number.precision(.significantDigits(1...17)))
}

func visualShare(_ part: Double, total: Double) -> String {
    guard total > 0 else { return "" }
    let fraction = part / total
    if fraction > 0 && fraction < 0.001 { return "<0.1%" }
    return fraction.formatted(.percent.precision(.fractionLength(1)))
}

private struct SATVisualBars: View {
    let unit: String; let rows: [SATChatVisuals.Row]
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: Int?
    @State private var appeared = false
    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows.indices, id: \.self) { index in
                Button { selected = index } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(rows[index].label); Spacer(minLength: 8)
                            Text("\(visualNumber(rows[index].value)) \(unit)").fontWeight(.semibold)
                        }
                        GeometryReader { geo in
                            Capsule().fill(theme.palette.surfaceMuted).overlay(alignment: .leading) {
                                Capsule().fill(theme.palette.primary)
                                    .frame(width: geo.size.width * CGFloat(rows[index].value / max(rows.map(\.value).max() ?? 1, 1)))
                                    .scaleEffect(x: appeared || reduceMotion ? 1 : 0, anchor: .leading)
                            }
                        }.frame(height: 7).accessibilityHidden(true)
                    }.padding(6).background(selected == index ? theme.palette.primarySoft : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityAddTraits(selected == index ? .isSelected : [])
            }
        }.font(.satCaption)
            .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { appeared = true } }
    }
}

private struct SATVisualLine: View {
    let unit: String; let labels: [String]; let series: [SATChatVisuals.Series]
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: Int?
    @State private var appeared = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(unit).font(.satCaption).foregroundStyle(theme.palette.textMuted)
            Chart {
                ForEach(series.indices, id: \.self) { s in
                    ForEach(labels.indices, id: \.self) { index in
                        LineMark(x: .value("Period", index), y: .value(unit, series[s].values[index]), series: .value("Series", s))
                            .foregroundStyle(by: .value("Series", series[s].label))
                        PointMark(x: .value("Period", index), y: .value(unit, series[s].values[index]))
                            .foregroundStyle(by: .value("Series", series[s].label))
                            .accessibilityLabel("\(series[s].label), \(labels[index])")
                            .accessibilityValue("\(visualNumber(series[s].values[index])) \(unit)")
                    }
                }
                if let selected, labels.indices.contains(selected) { RuleMark(x: .value("Period", selected)).foregroundStyle(theme.palette.textMuted) }
            }
            .chartXAxis { AxisMarks(values: Array(stride(from: 0, to: labels.count, by: max(1, labels.count / 4)))) { axis in
                AxisGridLine(); AxisTick(); AxisValueLabel { if let index = axis.as(Int.self), labels.indices.contains(index) { Text(labels[index]) } }
            } }
            .chartXSelection(value: $selected)
            .frame(height: 200)
            .mask(alignment: .leading) { Rectangle().scaleEffect(x: appeared || reduceMotion ? 1 : 0, anchor: .leading) }
            if let selected, labels.indices.contains(selected) {
                Text(labels[selected] + ": " + series.map { "\($0.label) \(visualNumber($0.values[selected])) \(unit)" }.joined(separator: ", "))
                    .font(.satCaption).accessibilityAddTraits(.updatesFrequently)
            }
        }.onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.65)) { appeared = true } }
    }
}

private struct SATVisualPie: View {
    let unit: String; let rows: [SATChatVisuals.Row]
    @Environment(\.satTheme) private var theme
    @State private var selected: Int?
    var total: Double { rows.reduce(0) { $0 + $1.value } }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if total > 0 {
                Chart(Array(rows.enumerated()), id: \.offset) { index, row in
                    SectorMark(angle: .value(unit, row.value), innerRadius: .ratio(0.6), angularInset: 2)
                        .foregroundStyle(by: .value("Category", row.label))
                        .opacity(selected == nil || selected == index ? 1 : 0.4)
                        .accessibilityLabel(row.label).accessibilityValue("\(visualNumber(row.value)) \(unit)")
                }.chartLegend(.hidden).frame(height: 180)
            } else { Text("No non-zero values to display.").font(.satCaption) }
            ForEach(rows.indices, id: \.self) { index in
                Button { selected = selected == index ? nil : index } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(rows[index].label); Spacer(minLength: 6)
                        Text("\(visualNumber(rows[index].value)) \(unit)")
                        if total > 0 { Text(visualShare(rows[index].value, total: total)).foregroundStyle(theme.palette.textMuted) }
                    }.font(.satCaption).padding(.vertical, 5)
                }.buttonStyle(.plain).accessibilityAddTraits(selected == index ? .isSelected : [])
            }
            Text("Total: \(visualNumber(total)) \(unit)").font(.satCaption.weight(.semibold))
        }
    }
}

private struct SATVisualTable: View {
    let columns: [String]; let rows: [[String]]
    @State private var sort: Int?
    var sorted: [[String]] {
        guard let sort, columns.indices.contains(sort) else { return rows }
        return rows.sorted { $0[sort].localizedStandardCompare($1[sort]) == .orderedAscending }
    }
    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    ForEach(columns.indices, id: \.self) { index in
                        Button { sort = index } label: { Label(columns[index], systemImage: sort == index ? "arrow.up" : "arrow.up.arrow.down") }
                            .font(.satCaption.weight(.semibold)).frame(minWidth: 105, alignment: .leading)
                            .accessibilityLabel("Sort by \(columns[index])")
                    }
                }
                ForEach(Array(sorted.enumerated()), id: \.offset) { _, row in
                    GridRow { ForEach(row.indices, id: \.self) { index in
                        Text(row[index]).font(.satCaption).frame(minWidth: 105, maxWidth: 220, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true).accessibilityLabel("\(columns[index]): \(row[index])")
                    } }
                }
            }.padding(.bottom, 4)
        }
    }
}

private struct SATVisualPlan: View {
    let items: [String]
    @State private var drafts: [String] = []
    @State private var completed = Set<Int>()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(drafts.indices, id: \.self) { index in
                HStack(alignment: .top) {
                    Button { if completed.contains(index) { completed.remove(index) } else { completed.insert(index) } } label: {
                        Image(systemName: completed.contains(index) ? "checkmark.circle.fill" : "circle").frame(minWidth: 32, minHeight: 32)
                    }.accessibilityLabel("Draft step \(index + 1), \(completed.contains(index) ? "complete" : "incomplete")")
                    TextField("Draft step \(index + 1)", text: $drafts[index], axis: .vertical).font(.satBody)
                        .onChange(of: drafts[index]) { _, value in if value.utf16.count > 180 { drafts[index] = String(value.prefix(180)) } }
                }
            }
            Text("Draft only. Edits are local and do not create or update tasks.").font(.satCaption2)
        }.onChange(of: items, initial: true) { _, value in drafts = value; completed = [] }
    }
}

private struct SATVisualMetrics: View {
    let cards: [SATChatVisuals.Metric]
    @Environment(\.satTheme) private var theme
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], alignment: .leading, spacing: 12) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                VStack(alignment: .leading, spacing: 6) {
                    Text(card.label).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                    Text(card.value).font(.satTitle3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: card.sentiment == "positive" ? "checkmark.circle.fill" : card.sentiment == "negative" ? "exclamationmark.circle.fill" : "minus.circle")
                            .foregroundStyle(card.sentiment == "positive" ? theme.palette.success : card.sentiment == "negative" ? theme.palette.danger : theme.palette.textMuted)
                            .accessibilityLabel(card.sentiment)
                        Text(card.change).foregroundStyle(theme.palette.text)
                    }.font(.satCaption.weight(.semibold))
                    if !card.trend.isEmpty {
                        Chart(Array(card.trend.enumerated()), id: \.offset) { index, number in
                            LineMark(x: .value("Sample", index + 1), y: .value(card.detail, number)).foregroundStyle(theme.palette.primary)
                                .accessibilityValue(visualNumber(number))
                        }.chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 45)
                            .accessibilityLabel("\(card.label) trend, \(card.detail)")
                    }
                    Text(card.detail).font(.satCaption2).foregroundStyle(theme.palette.textMuted)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(theme.palette.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

private struct SATVisualMap: View {
    let locations: [SATChatVisuals.Location]
    @Environment(\.satTheme) private var theme
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var dragOrigin = CGSize.zero
    @State private var selected: Int?
    private static let land: [[[Double]]] = {
        guard let url = Bundle.main.url(forResource: "SATWorldLand", withExtension: "json"),
              let data = try? Data(contentsOf: url), data.count < 150_000,
              let rings = try? JSONDecoder().decode([[[Double]]].self, from: data) else { return [] }
        return rings
    }()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    Canvas { context, canvas in
                        for ring in Self.land {
                            var path = Path()
                            for (index, point) in ring.enumerated() where point.count == 2 {
                                let p = position(x: point[0] / 720, y: point[1] / 360, size: canvas)
                                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                            }
                            path.closeSubpath(); context.fill(path, with: .color(theme.palette.border))
                        }
                    }.accessibilityHidden(true)
                    ForEach(locations.indices, id: \.self) { index in
                        let location = locations[index]
                        Button { selected = index } label: {
                            Image(systemName: selected == index ? "mappin.circle.fill" : "mappin.circle")
                                .font(.system(size: 25)).foregroundStyle(theme.palette.primary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.position(position(x: (location.longitude + 180) / 360, y: (90 - location.latitude) / 180, size: size))
                            .accessibilityLabel(location.label).accessibilityValue(location.detail)
                    }
                }.background(theme.palette.surfaceMuted).clipped()
                    .gesture(DragGesture().onChanged { value in
                        offset = clamped(CGSize(width: dragOrigin.width + value.translation.width, height: dragOrigin.height + value.translation.height), size: size)
                    }.onEnded { _ in dragOrigin = offset })
            }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Button { zoom = min(zoom * 1.5, 8) } label: { Image(systemName: "plus.magnifyingglass").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Zoom in")
                Button { zoom = max(zoom / 1.5, 1); offset = .zero; dragOrigin = .zero } label: { Image(systemName: "minus.magnifyingglass").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Zoom out")
                Button("Reset") { zoom = 1; offset = .zero; dragOrigin = .zero }
                Spacer(); Text("\(zoom, specifier: "%.1f")×").font(.satCaption)
            }
            ForEach(locations.indices, id: \.self) { index in
                Button { selected = index } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(locations[index].label).font(.satCaption.weight(.semibold))
                        Text(locations[index].detail).font(.satCaption)
                        if selected == index { Text("\(locations[index].latitude.formatted()), \(locations[index].longitude.formatted())").font(.satCaption2) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(7)
                        .background(selected == index ? theme.palette.primarySoft : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityAddTraits(selected == index ? .isSelected : [])
            }
            Text("Offline overview · supplied locations · Natural Earth").font(.satCaption2).foregroundStyle(theme.palette.textMuted)
        }.onChange(of: locations) { _, _ in selected = nil }
    }
    private func position(x: Double, y: Double, size: CGSize) -> CGPoint {
        CGPoint(x: (CGFloat(x) - 0.5) * size.width * zoom + size.width / 2 + offset.width,
                y: (CGFloat(y) - 0.5) * size.height * zoom + size.height / 2 + offset.height)
    }
    private func clamped(_ value: CGSize, size: CGSize) -> CGSize {
        let x = size.width * (zoom - 1) / 2, y = size.height * (zoom - 1) / 2
        return CGSize(width: min(max(value.width, -x), x), height: min(max(value.height, -y), y))
    }
}
