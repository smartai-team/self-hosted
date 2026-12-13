#if DEBUG
import SwiftUI

/// Offline native preview. No tenant, login, model request or billing operation.
struct SATChatVisualPreview: View {
    @State private var streaming = false
    @State private var partial = ""
    @State private var showFailure = false
    @State private var section = 0
    @State private var playback: Task<Void, Never>?
    static let sample = """
    Qualified leads rose from **45 to 95** in four weeks. These are example figures, not workspace analytics.

    ```openui
    root = SatAnswer("Growth at a glance", [SatLineChart("Qualified leads", "leads", ["Week 1", "Week 2", "Week 3", "Week 4"], [{label: "Leads", values: [45, 60, 75, 95]}]), SatPieChart("Lead sources", "leads", [{label: "Organic", value: 150}, {label: "Referral", value: 90}, {label: "Paid", value: 60}]), SatMetrics("This month", [{label: "Qualified leads", value: "300", change: "+15% vs last month", detail: "Leads, four weeks", sentiment: "positive", trend: [45, 60, 75, 95]}, {label: "Acquisition cost", value: "$16", change: "Down $4", detail: "USD per lead", sentiment: "positive", trend: [22, 20, 18, 16]}]), SatMap("Team locations", [{label: "Phoenix", latitude: 33.4484, longitude: -112.074, detail: "Example: 150 leads"}, {label: "London", latitude: 51.5074, longitude: -0.1278, detail: "Example: 90 leads"}])])
    ```

    Focus on the channels that bring qualified leads at a sustainable cost.
    """
    static let comparisons = """
    ```openui-lang
    root = SatAnswer("Your next steps", [SatChart("Channel comparison", "leads", [{label: "Organic", value: 150}, {label: "Referral", value: 90}]), SatTable("Channel details", ["Channel", "Leads"], [["Organic", "150"], ["Referral", "90"]]), SatPlan("Local draft", ["Review organic sources", "Compare referral quality"])])
    ```
    """
    private var selectedSample: String {
        guard section == 1 else { return section == 2 ? Self.comparisons : Self.sample }
        // Same literal program, restricted to cards/map for a quick small-screen
        // inspection without changing production rendering or its map resource.
        let source = Self.sample
        guard let start = source.range(of: "SatMetrics("), let end = source.range(of: "])])", options: .backwards) else { return source }
        return "Offline example data.\n```openui\nroot = SatAnswer(\"Cards and locations\", [" + source[start.lowerBound..<end.lowerBound] + "])])\n```"
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Offline example · native iOS").font(.satCaption)
                    Picker("Examples", selection: $section) {
                        Text("Charts").tag(0); Text("Cards & map").tag(1); Text("More").tag(2)
                    }.pickerStyle(.segmented).disabled(streaming)
                    SATChatVisualReply(markdown: streaming ? partial : selectedSample, streaming: streaming)
                    if showFailure {
                        SATChatVisualReply(markdown: "Before.\n```openui\nroot = UnknownWidget(\"not allowed\")\n```\nThe ordinary reply continues here.", streaming: false)
                    }
                }.padding()
            }
            .navigationTitle("Chat visuals")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Error") { showFailure.toggle() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(streaming ? "Finish" : "Stream") {
                        playback?.cancel()
                        if streaming { streaming = false; return }
                        streaming = true; partial = ""
                        playback = Task { @MainActor in
                            let characters = Array(selectedSample)
                            for end in stride(from: 40, through: characters.count + 39, by: 40) {
                                guard !Task.isCancelled else { return }
                                partial = String(characters.prefix(min(end, characters.count)))
                                try? await Task.sleep(for: .milliseconds(80))
                            }
                            streaming = false
                        }
                    }
                }
            }
            .onDisappear { playback?.cancel() }
        }
    }
}
#endif
