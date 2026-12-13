import SwiftUI

struct AgentsOrgChartView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.satFloatingTabBarInset) private var tabBarInset

    let agents: [AgentSummary]
    let onSelectAgent: (AgentSummary) -> Void

    @State private var loading = true
    @State private var error: String?
    @State private var warnings: [String] = []
    @State private var doc: SATOrgChart.Document?
    @State private var tree: SATOrgChart.Tree?
    @State private var agentIDs: [String] = []
    @State private var zoom: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @GestureState private var gestureZoom: CGFloat = 1
    @GestureState private var gesturePan: CGSize = .zero
    @State private var collapsed = Set<String>()
    @State private var focusMyTeam = true
    @State private var draggingID: String?
    @State private var dropTargetID: String?
    @State private var saving = false
    @State private var saveNote: String?
    @State private var showLinkSheet = false

    private var agentByID: [String: AgentSummary] {
        Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0) })
    }

    private var layout: SATOrgChart.CanvasLayout? {
        guard let tree else { return nil }
        return SATOrgChart.canvasLayout(tree: tree, collapsed: collapsed)
    }

    private var focusIDs: Set<String> {
        guard let tree else { return [] }
        return SATOrgChart.focusNodeIDs(tree: tree, focusFromHuman: focusMyTeam)
    }

    private var zoomLabel: String {
        if abs(zoom - 1) < 0.01 { return "Fit" }
        return "\(Int((zoom * 100).rounded()))%"
    }

    var body: some View {
        Group {
            if loading {
                SATShimmerStack(rows: 5).padding(.top, 8)
            } else if let error {
                SATEmptyState(
                    icon: "point.3.connected.trianglepath.dotted",
                    title: "Org chart unavailable",
                    message: error,
                    actionTitle: "Retry",
                    action: { Task { await load() } }
                )
            } else if let layout, let tree, let doc {
                VStack(spacing: 0) {
                    orgToolbar
                    canvas(layout: layout, tree: tree, doc: doc)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let saveNote {
                Text(saveNote)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.palette.text)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .padding(.bottom, 8)
            }
        }
        .task(id: agents.map(\.id)) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .satAgentsAreaRefresh)) { note in
            guard note.userInfo?["area"] as? String == AgentsAreaMode.orgChart.rawValue else { return }
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .satOpenOrgChartLink)) { _ in
            showLinkSheet = true
        }
        .sheet(isPresented: $showLinkSheet) {
            if let doc {
                OrgChartLinkSheet(agents: agents, doc: doc, agentIDs: agentIDs) { saved in
                    applyDocument(saved)
                }
                .satModalEnvironments(session: session, theme: theme)
            }
        }
    }

    @ViewBuilder
    private var orgToolbar: some View {
        HStack(spacing: 10) {
            Button {
                SATHaptics.selection()
                withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                    focusMyTeam.toggle()
                    resetViewport()
                }
            } label: {
                Label(focusMyTeam ? "My team" : "Full chart", systemImage: focusMyTeam ? "person.crop.circle.badge.checkmark" : "person.3")
                    .font(.satCaption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(focusMyTeam ? "Focus on your team hierarchy" : "Show full org chart")

            zoomControls

            Spacer()

            Button("Add link") { showLinkSheet = true }
                .font(.satCaption.weight(.semibold))
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button {
                SATHaptics.light()
                withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                    zoom = clampedZoom(zoom / 1.18)
                }
            } label: {
                Image(systemName: "minus")
                    .frame(width: 20, height: 20)
            }
            .accessibilityLabel("Zoom org chart out")

            Button {
                SATHaptics.selection()
                withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                    resetViewport()
                }
            } label: {
                Text(zoomLabel)
                    .font(.satCaption.weight(.bold))
                    .monospacedDigit()
                    .frame(minWidth: 42)
            }
            .accessibilityLabel("Fit org chart to screen")

            Button {
                SATHaptics.light()
                withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                    zoom = clampedZoom(zoom * 1.18)
                }
            } label: {
                Image(systemName: "plus")
                    .frame(width: 20, height: 20)
            }
            .accessibilityLabel("Zoom org chart in")
        }
        .padding(4)
        .background(.thinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(theme.palette.border.opacity(0.55), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func canvas(layout: SATOrgChart.CanvasLayout, tree: SATOrgChart.Tree, doc: SATOrgChart.Document) -> some View {
        let p = theme.palette
        GeometryReader { geo in
            let fit = fitScale(for: layout.canvasSize, in: geo.size)
            let liveZoom = clampedZoom(zoom * gestureZoom)
            let canvasScale = fit * liveZoom
            let liveOffset = CGSize(
                width: panOffset.width + gesturePan.width,
                height: panOffset.height + gesturePan.height
            )

            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [p.surface.opacity(0.72), p.surfaceMuted.opacity(0.46)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(alignment: .topLeading) {
                        Circle()
                            .fill(p.primarySoft.opacity(0.7))
                            .frame(width: 180, height: 180)
                            .blur(radius: 42)
                            .offset(x: -70, y: -80)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(p.primary.opacity(0.12))
                            .frame(width: 210, height: 210)
                            .blur(radius: 54)
                            .offset(x: 92, y: 86)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(p.border.opacity(0.55), lineWidth: 1)
                    )
                    .shadow(color: p.shadowSoft, radius: 18, y: 10)

                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        for edge in layout.edges {
                            guard let from = layout.positions[edge.parent], let to = layout.positions[edge.child] else { continue }
                            let parentBottom = CGPoint(x: from.x, y: from.y + layout.nodeSize.height / 2)
                            let childTop = CGPoint(x: to.x, y: to.y - layout.nodeSize.height / 2)
                            let elbowY = parentBottom.y + max((childTop.y - parentBottom.y) * 0.44, 22)
                            var path = Path()
                            path.move(to: parentBottom)
                            path.addLine(to: CGPoint(x: parentBottom.x, y: elbowY))
                            path.addLine(to: CGPoint(x: childTop.x, y: elbowY))
                            path.addLine(to: childTop)
                            let dimmed = focusMyTeam && (!focusIDs.contains(edge.parent) || !focusIDs.contains(edge.child))
                            context.stroke(path, with: .color(p.border.opacity(dimmed ? 0.14 : 0.62)), lineWidth: 2.4)
                        }
                    }
                    .frame(width: layout.canvasSize.width, height: layout.canvasSize.height)

                    ForEach(Array(layout.positions.keys.sorted()), id: \.self) { nodeID in
                        if let point = layout.positions[nodeID] {
                            orgNode(
                                id: nodeID,
                                tree: tree,
                                doc: doc,
                                dimmed: focusMyTeam && !focusIDs.contains(nodeID),
                                isDropTarget: dropTargetID == nodeID
                            )
                            .position(point)
                            .gesture(dragGesture(for: nodeID, doc: doc, canvasScale: canvasScale))
                        }
                    }
                }
                .frame(width: layout.canvasSize.width, height: layout.canvasSize.height)
                .scaleEffect(canvasScale)
                .position(
                    x: geo.size.width / 2 + liveOffset.width,
                    y: geo.size.height / 2 + liveOffset.height
                )
                .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: collapsed)
                .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: focusMyTeam)

                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Label("Pinch to zoom. Drag the canvas to inspect. Drag a card onto another to update reporting.", systemImage: "hand.draw")
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(p.border.opacity(0.45), lineWidth: 1)
                    )
                    .padding(12)
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(Rectangle())
            .simultaneousGesture(magnifyGesture)
            .simultaneousGesture(panGesture)
        }
        .frame(minHeight: 430)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Org chart canvas")
        .accessibilityRotor("Org chart nodes") {
            ForEach(Array(layout.positions.keys.sorted()), id: \.self) { nodeID in
                AccessibilityRotorEntry(nodeLabel(nodeID), id: nodeID) {
                    if nodeID != SATOrgChart.humanID, let agent = agentByID[nodeID] {
                        onSelectAgent(agent)
                    }
                }
            }
        }
        .satFloatingTabBarContentInset(extra: 12)
    }

    private var magnifyGesture: some Gesture {
        MagnificationGesture()
            .updating($gestureZoom) { value, state, _ in
                state = value
            }
            .onChanged { value in
                guard value.isFinite else { return }
            }
            .onEnded { value in
                guard value.isFinite else { return }
                zoom = clampedZoom(zoom * value)
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .updating($gesturePan) { value, state, _ in
                guard draggingID == nil else { return }
                state = value.translation
            }
            .onChanged { value in
                guard draggingID == nil else { return }
                _ = value
            }
            .onEnded { value in
                guard draggingID == nil else { return }
                panOffset = CGSize(
                    width: panOffset.width + value.translation.width,
                    height: panOffset.height + value.translation.height
                )
            }
    }

    private func dragGesture(for nodeID: String, doc: SATOrgChart.Document, canvasScale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard nodeID != SATOrgChart.humanID, let start = layout?.positions[nodeID] else { return }
                draggingID = nodeID
                let adjustedScale = max(canvasScale, 0.01)
                let probe = CGPoint(
                    x: start.x + value.translation.width / adjustedScale,
                    y: start.y + value.translation.height / adjustedScale
                )
                dropTargetID = nearestDropTarget(to: probe, excluding: nodeID)
            }
            .onEnded { _ in
                defer {
                    draggingID = nil
                    dropTargetID = nil
                }
                guard nodeID != SATOrgChart.humanID,
                      let target = dropTargetID,
                      target != nodeID
                else { return }
                Task { await reparent(agentId: nodeID, parent: target, from: doc) }
            }
    }

    private func nearestDropTarget(to point: CGPoint, excluding: String) -> String? {
        guard let layout else { return nil }
        let threshold: CGFloat = 92
        var best: (id: String, dist: CGFloat)?
        for (id, pos) in layout.positions where id != excluding {
            let d = hypot(pos.x - point.x, pos.y - point.y)
            if d <= threshold, best == nil || d < best!.dist {
                best = (id, d)
            }
        }
        return best?.id
    }

    private func resetViewport() {
        zoom = 1
        panOffset = .zero
    }

    private func fitScale(for canvasSize: CGSize, in viewportSize: CGSize) -> CGFloat {
        let availableWidth = max(viewportSize.width - 32, 1)
        let availableHeight = max(viewportSize.height - 32, 1)
        guard canvasSize.width > 0, canvasSize.height > 0 else { return 1 }
        let widthFit = min(availableWidth / canvasSize.width, 1)
        let heightFit = min(availableHeight / canvasSize.height, 1)
        // Keep the default view legible. Very tall charts can still be panned,
        // but should not force every card into an unreadably tiny scale.
        let comfortableFit = max(min(widthFit, heightFit), 0.52)
        return min(comfortableFit, 1)
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(max(value, 0.45), 3.2)
    }

    @ViewBuilder
    private func orgNode(id: String, tree: SATOrgChart.Tree, doc: SATOrgChart.Document, dimmed: Bool, isDropTarget: Bool) -> some View {
        let p = theme.palette
        let isHuman = id == SATOrgChart.humanID
        let agent = agentByID[id]
        let kids = tree.childrenBy[id] ?? []
        let hasKids = !kids.isEmpty

        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button {
                    guard !isHuman, agent != nil else { return }
                    SATHaptics.light()
                    onSelectAgent(agent!)
                } label: {
                    VStack(spacing: 6) {
                        if isHuman {
                            Circle()
                                .fill(p.primarySoft)
                                .frame(width: 44, height: 44)
                                .overlay {
                                    Image(systemName: "person.fill").foregroundStyle(p.primary)
                                }
                        } else if let agent {
                            SATAgentAvatar(agent: agent, size: .medium)
                        } else {
                            SATAgentAvatar(agentId: id, size: .medium)
                        }
                        Text(isHuman ? "You" : (agent?.displayName ?? id))
                            .font(.satCaption.weight(.semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                            .frame(maxWidth: 108)
                    }
                    .frame(width: 112, height: 82)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(p.surface.opacity(0.96))
                            .shadow(color: p.shadowSoft, radius: draggingID == id ? 14 : 8, y: 4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(isDropTarget ? p.primary : p.border.opacity(0.4), lineWidth: isDropTarget ? 2.5 : 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .scaleEffect(draggingID == id ? 1.06 : 1)
                .opacity(dimmed ? 0.35 : 1)
                .animation(SATMotion.springSnappy(reduceMotion: reduceMotion), value: draggingID)
                .accessibilityLabel(nodeLabel(id))
                .accessibilityHint(isHuman ? "Workspace owner" : "Double tap for agent details. Drag onto another node to change supervisor.")

                if hasKids {
                    Button {
                        SATHaptics.selection()
                        withAnimation(SATMotion.springSnappy(reduceMotion: reduceMotion)) {
                            if collapsed.contains(id) { collapsed.remove(id) }
                            else { collapsed.insert(id) }
                        }
                    } label: {
                        Image(systemName: collapsed.contains(id) ? "chevron.down.circle.fill" : "chevron.up.circle.fill")
                            .font(.caption)
                            .foregroundStyle(p.primary)
                    }
                    .offset(x: 6, y: -6)
                    .accessibilityLabel(collapsed.contains(id) ? "Expand reports" : "Collapse reports")
                }
            }
        }
    }

    private func nodeLabel(_ id: String) -> String {
        if id == SATOrgChart.humanID { return "You, workspace owner" }
        let agent = agentByID[id]
        return "\(agent?.displayName ?? id), \(agent?.role ?? "agent")"
    }

    @MainActor
    private func reparent(agentId: String, parent: String, from doc: SATOrgChart.Document) async {
        guard let result = SATOrgChart.setParent(doc: doc, agentId: agentId, parent: parent, agentIDs: agentIDs) else { return }
        if let err = result.error {
            saveNote = err
            return
        }
        saving = true
        saveNote = "Saving org chart…"
        defer { saving = false }
        applyDocument(result.doc)

        if session.usePreviewData {
            saveNote = "Org chart updated"
            SATHaptics.success()
            try? await Task.sleep(for: .seconds(1.6))
            saveNote = nil
            return
        }
        guard let api = session.makeTenantAPI() else { return }
        do {
            try await api.saveAgentsMdOverlay(SATOrgChart.formatOverlay(doc: result.doc))
            saveNote = "Supervisor updated"
            SATHaptics.success()
        } catch let err {
            saveNote = UserFacingError.message(for: err)
        }
        try? await Task.sleep(for: .seconds(2))
        saveNote = nil
    }

    @MainActor
    private func applyDocument(_ next: SATOrgChart.Document) {
        doc = next
        tree = SATOrgChart.buildTree(doc: next, agentIDs: agentIDs)
    }

    @MainActor
    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        let sourceAgents = session.usePreviewData ? PreviewData.agents : agents
        agentIDs = SATOrgChart.agentIDsForOrgChart(agents: sourceAgents)
        if session.usePreviewData {
            let parsed = SATOrgChart.parseDocument(raw: PreviewData.agentsMdOrgOverlay, agentIDs: agentIDs)
            applyDocument(parsed.doc)
            warnings = parsed.warnings
            return
        }
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected"; return }
        do {
            let content = try await api.fetchAgentsMd()
            let parsed = SATOrgChart.parseDocument(raw: content, agentIDs: agentIDs)
            applyDocument(parsed.doc)
            warnings = parsed.warnings
        } catch let err { error = UserFacingError.message(for: err) }
    }
}
