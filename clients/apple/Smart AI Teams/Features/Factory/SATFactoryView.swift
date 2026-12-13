import SwiftUI

struct SATFactoryView: View {
    var agentID: String? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var workspace: SATFactoryWorkspace?
    @State private var loadedScope: SATFactorySessionScope?
    @State private var error: String?
    @State private var create = false
    @State private var factoryCreationGeneration = 0
    @State private var currentRead = 0
    @State private var loadedRead = 0
    @Environment(\.satFloatingTabBarInset) private var tabBarInset

    private var scope: SATFactorySessionScope { SATFactorySessionScope(session: session) }

    private var activeScope: SATFactorySessionScope? {
        scope.isCurrent(in: session) && !session.isShowingCachedWorkspace ? scope : nil
    }

    private var hasCurrentWorkspace: Bool {
        activeScope != nil && loadedScope == activeScope && loadedRead > session.factoryAccess.deniedThrough
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let agentID {
                if let workspace, let loadedScope, hasCurrentWorkspace {
                    let floors = workspace.factories.compactMap { session.factoryFloorStates[$0.id] }
                        .filter { !$0.factory.roles(for: agentID).isEmpty }
                    if !floors.isEmpty {
                        SATCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Label("Factories", systemImage: "point.3.connected.trianglepath.dotted")
                                    .font(.satSubheadline.weight(.semibold))
                                ForEach(floors, id: \.factory.id) { floor in
                                    floorLink(floor, workspace: workspace, scope: loadedScope) {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(floor.factory.name).font(.satSubheadline.weight(.medium))
                                                Text(floor.factory.roles(for: agentID).joined(separator: " · "))
                                                    .font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption)
                                        }
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                    }
                                }
                            }
                            .foregroundStyle(theme.palette.text)
                        }
                    }
                }
            } else {
                directory
            }
        }
        .task(id: scenePhase == .active ? activeScope : nil) {
            if loadedScope != activeScope {
                workspace = nil
                loadedScope = nil
                error = nil
            }
            if scenePhase == .active, activeScope != nil { await load() }
        }
    }

    private var directory: some View {
        Group {
            if let workspace, let loadedScope, hasCurrentWorkspace {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let error { SATFactoryMessage(text: error) }
                        if workspace.factories.isEmpty {
                            SATEmptyState(icon: "point.3.connected.trianglepath.dotted", title: "No factories yet",
                                          message: "Create a factory to assign workflow steps to your agents.",
                                          actionTitle: "New factory", action: { create = true })
                        }
                        ForEach(workspace.factories) { factory in
                            if let floor = session.factoryFloorStates[factory.id] {
                                floorLink(floor, workspace: workspace, scope: loadedScope) {
                                    factoryCard(floor.factory, tickets: floor.tickets)
                                }
                            }
                        }
                    }
                    .padding(20)
                    .padding(.bottom, workspace.factories.isEmpty ? 0 : tabBarInset + 68)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .refreshable { await load() }
                .overlay(alignment: .bottomTrailing) {
                    if !workspace.factories.isEmpty {
                        SATFloatingActionButton(systemImage: "plus.circle.fill", accessibilityLabel: "New factory") {
                            create = true
                        }
                    }
                }
                .sheet(isPresented: $create) {
                    SATFactorySettingsSheet(factory: nil, agents: workspace.agentIds, scope: loadedScope, onSaved: store)
                        .satModalEnvironments(session: session, theme: theme)
                }
            } else if let error {
                SATEmptyState(icon: "point.3.connected.trianglepath.dotted", title: "Factory unavailable",
                              message: error, actionTitle: "Try again", action: { Task { await load() } })
            } else {
                ProgressView("Loading factories")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.palette.bg)
    }

    private func floorLink<Content: View>(_ floor: SATFactoryFloorState, workspace: SATFactoryWorkspace,
                                          scope: SATFactorySessionScope, @ViewBuilder label: () -> Content) -> some View {
        NavigationLink {
            SATFactoryFloor(floor: floor, agents: workspace.agentIds, scope: scope, onSaved: store)
                .satHidesFloatingTabBar(true)
        } label: { label() }
        .buttonStyle(.plain)
        .accessibilityIdentifier("factory.card.\(floor.factory.id)")
    }

    private func factoryCard(_ factory: SATFactory, tickets: [SATFactoryTicket]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(factory.name)
                    .font(.satTitle2)
                    .foregroundStyle(theme.palette.text)
                Spacer(minLength: 12)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.palette.textMuted)
            }
            SATProfileStack(ids: [factory.overseer] + factory.steps.compactMap { factory.agent(for: $0) })
            Text(factory.objective)
                .font(.satSubheadline)
                .foregroundStyle(theme.palette.textMuted)
                .lineLimit(3)
            HStack {
                Label("\(tickets.filter(\.isComplete).count) of \(tickets.count) done", systemImage: "checkmark.circle")
                Spacer(minLength: 10)
                Text(factory.scheduleLabel)
            }
            .font(.satCaption.weight(.medium))
            .foregroundStyle(theme.palette.textMuted)
        }
        .satFactoryCard(theme)
    }

    private func load() async {
        let requestedScope = scope
        guard requestedScope.isCurrent(in: session) else { return }
        let sequence = session.beginFactoryRead()
        currentRead = sequence
        let creationGeneration = factoryCreationGeneration
        let scheduleReads = session.factoryFloorStates.mapValues { $0.scheduleGeneration }
        do {
            let result: SATFactoryWorkspace
            if requestedScope.workspace.preview {
                result = .factoryPreview
            } else {
                guard let api = session.makeTenantAPI() else { throw APIError.http(status: 401, message: "", code: nil) }
                result = try await api.fetchFactories()
            }
            guard !Task.isCancelled, requestedScope.isCurrent(in: session),
                  sequence == currentRead, creationGeneration == factoryCreationGeneration else { return }
            guard session.confirmFactoryAccess(true, read: sequence) else { return }
            for factory in result.factories {
                let tickets = result.tickets.filter { $0.factoryIds.contains(factory.id) }
                if let existing = session.factoryFloorStates[factory.id] {
                    if existing.pendingCadence == nil, (scheduleReads[factory.id] ?? 0) == existing.scheduleGeneration,
                       existing.acceptRead(factory, tickets: tickets, generation: existing.scheduleGeneration, sequence: sequence) {
                        existing.error = nil
                    }
                } else {
                    let floor = SATFactoryFloorState(factory: factory, tickets: tickets, readSequence: sequence)
                    session.installFactoryFloor(floor, read: sequence)
                }
            }
            workspace = result
            loadedRead = sequence
            loadedScope = requestedScope
            error = nil
        } catch {
            guard !Task.isCancelled, requestedScope.isCurrent(in: session),
                  sequence == currentRead, creationGeneration == factoryCreationGeneration else { return }
            if SATFactoryAccess.isDenied(error) {
                guard session.confirmFactoryAccess(false, read: sequence) else { return }
                workspace = nil
                loadedScope = nil
            }
            self.error = (error as? APIError)?.statusCode == 404
                ? "Factories aren’t available in this workspace." : UserFacingError.message(for: error)
        }
    }

    private func store(_ factory: SATFactory) {
        guard hasCurrentWorkspace else { return }
        if let floor = session.factoryFloorStates[factory.id] {
            guard factory.revision >= floor.factory.revision else { return }
            floor.factory = factory
        } else {
            let sequence = session.beginFactoryRead()
            let floor = SATFactoryFloorState(factory: factory, tickets: [], readSequence: sequence)
            session.installFactoryFloor(floor, read: sequence)
        }
        if let index = workspace?.factories.firstIndex(where: { $0.id == factory.id }) {
            workspace?.factories[index] = factory
        } else {
            workspace?.factories.insert(factory, at: 0)
            factoryCreationGeneration += 1
        }
    }
}

private struct SATFactoryFloor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let floor: SATFactoryFloorState
    let agents: [String]
    let scope: SATFactorySessionScope
    let onSaved: (SATFactory) -> Void
    @State private var step: SATFactoryStep?
    @State private var ticket: SATFactoryTicket?
    @State private var configure = false
    private var factory: SATFactory { floor.factory }
    private var tickets: [SATFactoryTicket] { floor.tickets }

    private var hasFloor: Bool {
        scope.matchesIdentity(in: session) && session.hasFactoryFloor(floor)
    }

    var body: some View {
        Group {
            if hasFloor { contents }
            else { Color.clear.task { dismiss() } }
        }
    }

    private var contents: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error = floor.error { SATFactoryMessage(text: error) }
                HStack(spacing: 12) {
                    metric("Tickets done", "\(tickets.filter(\.isComplete).count) / \(tickets.count)")
                    metric("In progress", String(tickets.filter { $0.run(in: factory.id)?.state == "running" }.count))
                }
                workflow
                schedule
                workspaceTickets
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(theme.palette.bg)
        .navigationTitle(factory.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Configure") { configure = true }
                    .disabled(factory.scheduleState != "paused" || floor.pendingCadence != nil)
                    .tint(theme.palette.primaryStrong)
            }
        }
        .sheet(isPresented: $configure) {
            SATFactorySettingsSheet(factory: factory, agents: agents, scope: scope, onSaved: store)
                .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(item: $step) { step in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Label(factory.agentLabel(for: step), systemImage: "person.crop.circle")
                            .font(.satSubheadline)
                            .foregroundStyle(theme.palette.textMuted)
                        Text(step.instructions)
                            .font(.satBody)
                            .foregroundStyle(theme.palette.text)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .background(theme.palette.bg)
                .navigationTitle(step.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { self.step = nil } }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $ticket) { ticket in
            SATFactoryTicketSheet(ticket: ticket, factoryID: ticket.factoryRun?.factoryId ?? factory.id, scope: scope)
                .satModalEnvironments(session: session, theme: theme)
        }
        .refreshable { await reload() }
        .onChange(of: session.tenantSessionIdentity) { _, _ in
            if !scope.isCurrent(in: session) { dismiss() }
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.satCaption).foregroundStyle(theme.palette.textMuted)
            Spacer(minLength: 0)
            Text(value).font(.satTitle2.monospacedDigit()).foregroundStyle(theme.palette.text)
        }
        .satFactoryCard(theme)
        .accessibilityElement(children: .combine)
    }

    private var workflow: some View {
        let runningSteps = Set(tickets.compactMap { $0.run(in: factory.id)?.state == "running" ? $0.run(in: factory.id)?.cursor : nil })
        return VStack(alignment: .leading, spacing: 12) {
            Text("Workflow").font(.satTitle2).accessibilityAddTraits(.isHeader)
            Label("Oversee · @\(factory.overseer)", systemImage: "person.crop.circle")
                .font(.satSubheadline.weight(.semibold))
                .satFactoryCard(theme)
                .accessibilityIdentifier("factory.oversee")
            ForEach(Array(factory.steps.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Image(systemName: "arrow.down")
                        .font(.caption)
                        .foregroundStyle(theme.palette.textMuted)
                        .padding(.leading, 18)
                        .accessibilityHidden(true)
                }
                Button { step = entry } label: {
                    HStack(spacing: 12) {
                        Image(systemName: entry.id == SATFactoryStep.ingest ? "tray.and.arrow.down" :
                                entry.isRequired ? "checkmark.circle" : "gearshape")
                            .frame(width: 28)
                            .foregroundStyle(theme.palette.primaryStrong)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).font(.satSubheadline.weight(.semibold))
                            Text(factory.agentLabel(for: entry))
                                .font(.satCaption)
                                .foregroundStyle(theme.palette.textMuted)
                        }
                        Spacer()
                        if runningSteps.contains(index) { ProgressView().accessibilityLabel("Running") }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.palette.textMuted)
                            .accessibilityHidden(true)
                    }
                    .satFactoryCard(theme, active: runningSteps.contains(index))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("factory.step.\(entry.name)")
            }
            Text(factory.approval.title).font(.satCaption.weight(.semibold)).foregroundStyle(theme.palette.textMuted)
        }
        .foregroundStyle(theme.palette.text)
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Run schedule").font(.satTitle2).accessibilityAddTraits(.isHeader)
            if scope.workspace.preview || floor.pendingCadence != nil || floor.needsRefresh || factory.scheduleState == "syncing" {
                Text(floor.pendingCadence?.title ?? factory.scheduleLabel)
                    .font(.satSubheadline)
                    .foregroundStyle(theme.palette.textMuted)
                if factory.scheduleState == "syncing", !scope.workspace.preview,
                   floor.pendingCadence == nil, !floor.needsRefresh {
                    TimelineView(.periodic(from: .now, by: 15)) { time in
                        if factory.canRetrySchedule(at: time.date) {
                            Button("Retry schedule") { chooseCadence(factory.cadence) }
                                .tint(theme.palette.primaryStrong)
                        }
                    }
                }
            } else {
                Menu {
                    ForEach(SATFactoryCadence.allCases) { option in
                        Button {
                            chooseCadence(option)
                        } label: {
                            if option == factory.cadence {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(factory.cadence.title).font(.satSubheadline.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(theme.palette.primaryStrong)
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Cadence")
                .accessibilityValue(factory.cadence.title)
                .accessibilityIdentifier("factory.cadence")
            }
            if floor.pendingCadence != nil { ProgressView("Saving schedule") }
            if factory.scheduleState == "error" { SATFactoryMessage(text: factory.scheduleLabel) }
        }
        .foregroundStyle(theme.palette.text)
        .satFactoryCard(theme)
    }

    private var workspaceTickets: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Workspace tickets").font(.satTitle2).accessibilityAddTraits(.isHeader)
            if tickets.isEmpty { Text("No tickets assigned").font(.satSubheadline).foregroundStyle(theme.palette.textMuted) }
            ForEach(tickets) { entry in
                Button { ticket = entry } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "ticket").foregroundStyle(theme.palette.primaryStrong)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.title).font(.satSubheadline.weight(.semibold))
                            Text(entry.label(in: factory.id)).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        }
                        Spacer()
                        if entry.run(in: factory.id)?.state == "running" { ProgressView().accessibilityHidden(true) }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.palette.textMuted)
                            .accessibilityHidden(true)
                    }
                    .satFactoryCard(theme, active: entry.run(in: factory.id)?.state == "running")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("factory.ticket.\(entry.id)")
            }
        }
        .foregroundStyle(theme.palette.text)
    }

    private func chooseCadence(_ value: SATFactoryCadence) {
        guard scope.isCurrent(in: session), hasFloor, !scope.workspace.preview,
              floor.pendingCadence == nil, !floor.needsRefresh else { return }
        let target = factory
        let isRetry = value == target.cadence && target.canRetrySchedule()
        let isChange = value != target.cadence && target.scheduleState != "syncing"
        guard isRetry || isChange else { return }
        floor.scheduleGeneration += 1
        floor.pendingCadence = value
        // This task belongs to the shared floor state. The navigation view may be popped during the debounce.
        Task {
            defer {
                floor.scheduleGeneration += 1
                floor.pendingCadence = nil
            }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard scope.isCurrent(in: session), hasFloor, !Task.isCancelled,
                  let api = session.makeTenantAPI() else { return }
            await applyCadence(value, target: target, api: api)
        }
    }

    private func applyCadence(_ value: SATFactoryCadence, target: SATFactory, api: TenantAPI) async {
        do {
            let saved = try await api.saveFactorySchedule(target, cadence: value)
            guard scope.isCurrent(in: session), hasFloor else { return }
            store(saved)
            floor.error = nil
        } catch {
            guard scope.isCurrent(in: session), hasFloor else { return }
            do {
                let confirmed = try await readFloor(api)
                guard scope.isCurrent(in: session), hasFloor else { return }
                let updated = confirmed.cadence == value && ["active", "paused"].contains(confirmed.scheduleState)
                floor.error = updated ? nil : "The schedule couldn’t be changed. Review the current cadence and try again."
            } catch {
                if scope.isCurrent(in: session), hasFloor {
                    floor.needsRefresh = true
                    floor.error = "Couldn’t confirm the schedule. Pull down to refresh before trying again."
                }
            }
        }
    }

    private func reload() async {
        guard scope.isCurrent(in: session), hasFloor, !scope.workspace.preview, floor.pendingCadence == nil, let api = session.makeTenantAPI() else { return }
        do {
            _ = try await readFloor(api)
            if scope.isCurrent(in: session), hasFloor { floor.error = nil }
        } catch is CancellationError {
            return
        } catch {
            if scope.isCurrent(in: session), hasFloor { floor.error = UserFacingError.message(for: error) }
        }
    }

    private func readFloor(_ api: TenantAPI) async throws -> SATFactory {
        guard scope.isCurrent(in: session), hasFloor else { throw CancellationError() }
        let generation = floor.scheduleGeneration
        let sequence = session.beginFactoryRead()
        let latest: SATFactoryWorkspace
        do { latest = try await api.fetchFactories() }
        catch {
            guard !Task.isCancelled, scope.isCurrent(in: session), hasFloor, sequence > floor.lastReadSequence else {
                throw CancellationError()
            }
            if SATFactoryAccess.isDenied(error) { session.confirmFactoryAccess(false, read: sequence) }
            throw error
        }
        guard !Task.isCancelled, scope.isCurrent(in: session), hasFloor,
              session.confirmFactoryAccess(true, read: sequence), sequence > floor.lastReadSequence else {
            throw CancellationError()
        }
        guard let saved = latest.factories.first(where: { $0.id == factory.id }) else {
            session.markFactoryMissing(floor, read: sequence)
            throw APIError.http(status: 404, message: "This factory is no longer available.", code: nil)
        }
        let tickets = latest.tickets.filter { $0.factoryIds.contains(factory.id) }
        guard floor.acceptRead(saved, tickets: tickets, generation: generation, sequence: sequence) else { throw CancellationError() }
        onSaved(saved)
        return saved
    }

    private func store(_ saved: SATFactory) {
        guard hasFloor, saved.revision >= factory.revision else { return }
        floor.factory = saved
        onSaved(saved)
    }
}

private struct SATFactoryTicketSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let ticket: SATFactoryTicket
    let factoryID: String
    let scope: SATFactorySessionScope
    @State private var results: [SATFactoryEvidence.Result]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(ticket.title).font(.satTitle2).foregroundStyle(theme.palette.text)
                    Text(ticket.label(in: factoryID)).font(.satSubheadline).foregroundStyle(theme.palette.textMuted)
                    if let error { SATFactoryMessage(text: error) }
                    if let results {
                        if results.isEmpty {
                            Text("No step results yet").font(.satSubheadline).foregroundStyle(theme.palette.textMuted)
                        }
                        ForEach(results) { result in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(result.name).font(.satHeadline)
                                Text("@\(result.agentId)").font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                Text(result.output).font(.satBody).textSelection(.enabled)
                            }
                            .foregroundStyle(theme.palette.text)
                            .satFactoryCard(theme)
                        }
                    } else if error == nil {
                        ProgressView("Loading results")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(theme.palette.bg)
            .navigationTitle("Run details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task {
                guard scope.isCurrent(in: session) else { return }
                if scope.workspace.preview {
                    results = [.init(claimId: "plan", name: "Plan", agentId: "brief-writer",
                                     output: "Collect the release notes and check each claim against the ticket.")]
                    return
                }
                do {
                    guard let api = session.makeTenantAPI() else { throw APIError.http(status: 401, message: "", code: nil) }
                    let response = try await api.fetchFactoryEvidence(factoryID: factoryID, ticketID: ticket.id)
                    if !Task.isCancelled, scope.isCurrent(in: session) { results = response.results }
                } catch {
                    if !Task.isCancelled, scope.isCurrent(in: session) { self.error = UserFacingError.message(for: error) }
                }
            }
        }
    }
}

struct SATFactoryMessage: View {
    @Environment(\.satTheme) private var theme
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.satSubheadline)
            .foregroundStyle(theme.palette.text)
            .satFactoryCard(theme)
    }
}

extension View {
    fileprivate func satFactoryCard(_ theme: SATTheme, active: Bool = false) -> some View {
        self.padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? theme.palette.primarySoft : theme.palette.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

private extension SATFactoryWorkspace {
    static let factoryPreview = Self(
        factories: [SATFactory(id: "release", name: "Launch Brief Factory", objective: "Draft and verify release briefs before the team publishes.",
                               steps: SATFactorySettings().orderedSteps, approvalLevel: .l1, context: .fresh, overseerAgentId: nil,
                               agentMode: "single", agentId: "brief-writer", cadence: .paused, scheduleState: "paused", revision: 1)],
        agentIds: ["brief-writer", "quality-reviewer"],
        tickets: [SATFactoryTicket(id: "launch-brief", title: "Draft the December launch brief", status: "assigned", storyPoints: 3,
                                   factoryIds: ["release"], factoryRun: .init(factoryId: "release", state: "running", cursor: 2, completion: nil))]
    )
}
