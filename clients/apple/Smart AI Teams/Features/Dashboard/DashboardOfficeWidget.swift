import SwiftUI

enum OfficeLiveConnectionState {
    case connecting, live, reconnecting, offline
}

struct DashboardOfficeWidget: View {
    @Environment(\.satTheme) private var theme
    @Environment(AppSession.self) private var session
    @Bindable var model: DashboardViewModel
    let actions: DashboardNavigationActions

    @State private var runningAgentIds: Set<String> = []
    @State private var archetypeOverrides: [String: String] = [:]
    @State private var selectedZone: OfficeWidgetZone?
    @State private var connectionState: OfficeLiveConnectionState = .connecting
    @State private var streamTask: Task<Void, Never>?
    @State private var officeLoading = true
    @State private var officeError: String?

    private var basePresence: [OfficeWidgetPresence] {
        OfficeWidgetLogic.buildPresence(
            agents: model.agents,
            tasks: model.tasks,
            runningAgentIds: runningAgentIds,
            archetypeOverrides: archetypeOverrides
        )
    }

    private var presence: [OfficeWidgetPresence] {
        OfficeWidgetLogic.applyZoneFocus(basePresence, selectedZone: selectedZone)
    }

    private var zoneCounts: [OfficeWidgetZone: Int] {
        OfficeWidgetLogic.zoneCounts(basePresence)
    }

    var body: some View {
        DashboardWidgetShell(title: "Office view", subtitle: "Live agent presence map") {
            if officeLoading && model.agents.isEmpty {
                RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                    .fill(theme.palette.surfaceMuted.opacity(0.75))
                    .frame(height: 220)
                    .satShimmer()
            } else if let officeError {
                Text(officeError)
                    .font(.caption)
                    .foregroundStyle(theme.palette.danger)
            } else {
                VStack(spacing: 12) {
                    headerRow
                    officeScene
                }
            }
        }
        .task { await bootstrapOffice() }
        .onDisappear {
            streamTask?.cancel()
            streamTask = nil
        }
    }

    @ViewBuilder
    private var headerRow: some View {
        let p = theme.palette
        HStack(spacing: 8) {
            connectionBadge
            Spacer(minLength: 0)
            Button("Open agents") {
                actions.onOpenAgents()
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(p.primaryStrong)
        }
    }

    @ViewBuilder
    private var connectionBadge: some View {
        let p = theme.palette
        let (label, color): (String, Color) = switch connectionState {
        case .live: ("Live", p.success)
        case .reconnecting: ("Reconnecting", Color(hex: "#d97706"))
        case .connecting: ("Connecting", p.textMuted)
        case .offline: ("Offline", p.textMuted)
        }
        Text(label)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private var officeScene: some View {
        let p = theme.palette
        GeometryReader { geo in
            let zoom = selectedZone != nil ? 1.25 : 1.0
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [p.surfaceMuted.opacity(0.95), p.surface.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                gridLines(in: geo.size)
                furniture(in: geo.size)
                ForEach(OfficeWidgetZone.allCases) { zone in
                    zoneChip(zone, in: geo.size)
                }
                ForEach(presence) { agent in
                    agentMarker(agent, canvasSize: geo.size, zoom: zoom)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(p.border.opacity(0.45), lineWidth: 1)
            }
            .scaleEffect(zoom, anchor: selectedZone.map { UnitPoint(x: $0.center.x, y: $0.center.y) } ?? .center)
            .animation(SATMotion.spring, value: selectedZone?.id)
        }
        .frame(height: 240)
    }

    @ViewBuilder
    private func gridLines(in size: CGSize) -> some View {
        Path { path in
            for index in 1..<4 {
                let x = size.width * CGFloat(index) / 4
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                let y = size.height * CGFloat(index) / 4
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        .stroke(Color.white.opacity(0.05), lineWidth: 1)
    }

    @ViewBuilder
    private func furniture(in size: CGSize) -> some View {
        Group {
            desk(at: CGPoint(x: size.width * 0.11, y: size.height * 0.24), width: size.width * 0.08)
            desk(at: CGPoint(x: size.width * 0.23, y: size.height * 0.24), width: size.width * 0.08)
            desk(at: CGPoint(x: size.width * 0.78, y: size.height * 0.24), width: size.width * 0.08)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: size.width * 0.18, height: size.height * 0.08)
                .position(x: size.width * 0.5, y: size.height * 0.57)
            Circle()
                .fill(Color(hex: "#34d399").opacity(0.25))
                .frame(width: 16, height: 16)
                .position(x: size.width * 0.08, y: size.height * 0.84)
            Circle()
                .fill(Color(hex: "#34d399").opacity(0.25))
                .frame(width: 16, height: 16)
                .position(x: size.width * 0.92, y: size.height * 0.84)
        }
    }

    @ViewBuilder
    private func desk(at origin: CGPoint, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.white.opacity(0.08))
            .frame(width: width, height: width * 0.55)
            .position(x: origin.x + width / 2, y: origin.y + width * 0.275)
    }

    @ViewBuilder
    private func zoneChip(_ zone: OfficeWidgetZone, in size: CGSize) -> some View {
        let p = theme.palette
        let count = zoneCounts[zone] ?? 0
        let active = selectedZone == zone
        Button {
            SATHaptics.selection()
            selectedZone = active ? nil : zone
        } label: {
            Text("\(zone.label)\(count > 0 ? " · \(count)" : "")")
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .foregroundStyle(active ? p.primaryStrong : p.textMuted)
                .background((active ? p.primarySoft : p.surface.opacity(0.75)).opacity(active ? 1 : 0.85))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .position(x: size.width * zone.center.x, y: size.height * max(0.06, zone.center.y - 0.08))
    }

    @ViewBuilder
    private func agentMarker(_ agent: OfficeWidgetPresence, canvasSize: CGSize, zoom: CGFloat) -> some View {
        let p = theme.palette
        let colors = OfficeWidgetLogic.accentColors(for: agent.id, archetype: agent.archetype)
        let accent = Color(hex: colors.accent)
        let point = CGPoint(x: canvasSize.width * agent.x, y: canvasSize.height * agent.y)
        Button {
            SATHaptics.light()
            actions.onOpenAgent(agent.id)
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    if agent.runningPulse {
                        Circle()
                            .stroke(accent.opacity(0.55), lineWidth: 2)
                            .frame(width: 34, height: 34)
                            .scaleEffect(1.08)
                    }
                    if let summary = model.agents.first(where: { $0.id == agent.id }) {
                        SATAgentAvatar(agent: summary, size: .small)
                    } else {
                        SATAgentAvatar(agentId: agent.id, size: .small)
                    }
                    Circle()
                        .fill(agent.connected ? p.success : p.textMuted.opacity(0.5))
                        .frame(width: 7, height: 7)
                        .offset(x: 11, y: -11)
                }
                Text("@\(agent.id)")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(agent.dimmed ? p.textMuted.opacity(0.45) : p.text)
                    .lineLimit(1)
            }
            .opacity(agent.dimmed ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .position(point)
        .accessibilityLabel("Agent \(agent.id) in \(agent.zone.label)")
    }

    private func bootstrapOffice() async {
        await refreshOfficeData(showLoading: true)
        startOfficeStream()
    }

    private func refreshOfficeData(showLoading: Bool) async {
        if showLoading { officeLoading = true }
        defer { officeLoading = false }

        if session.usePreviewData {
            runningAgentIds = ["main"]
            archetypeOverrides = [:]
            officeError = nil
            return
        }

        guard let api = session.makeTenantAPI() else {
            officeError = "Session unavailable."
            return
        }

        do {
            async let pulses = api.fetchRunningPulses()
            async let archetypes = api.fetchOfficeArchetypes()
            let pulseRows = try await pulses
            let archetypeResp = try await archetypes
            runningAgentIds = Set(pulseRows.compactMap { row in
                let id = row.agentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return id.isEmpty ? nil : id
            })
            archetypeOverrides = archetypeResp.overrides ?? [:]
            officeError = nil
        } catch {
            officeError = UserFacingError.message(for: error)
        }
    }

    private func startOfficeStream() {
        streamTask?.cancel()
        guard !session.usePreviewData,
              let baseURL = session.tenantBaseURL,
              let token = session.tenantToken else {
            connectionState = session.usePreviewData ? .live : .offline
            return
        }

        connectionState = .connecting
        streamTask = Task {
            await OfficeLiveStream.listen(
                baseURL: baseURL,
                bearerToken: token,
                refreshBearer: { await session.refreshTenantAccessToken(silent: true) },
                onSync: {
                    connectionState = .live
                    Task { await refreshOfficeData(showLoading: false) }
                    Task { await model.silentRefresh(session: session) }
                },
                onHeartbeat: {
                    connectionState = .live
                }
            )
            if !Task.isCancelled {
                connectionState = .reconnecting
            }
        }
    }
}
