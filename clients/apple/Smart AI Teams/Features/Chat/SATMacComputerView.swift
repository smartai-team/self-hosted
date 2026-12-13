#if targetEnvironment(macCatalyst)
import SwiftUI

struct MacComputerError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct MacComputerAction: Decodable {
    let kind: String
    let x: Int?
    let y: Int?
    let message: String?
    let target: Int?
    let text: String?
}

struct MacComputerPlan {
    let action: MacComputerAction
    let approve: @MainActor () async throws -> Void
}

struct SATMacComputerView: View {
    let taskPlanner: MacTaskPlanner
    let visualTaskPlanner: MacVisualPlanner?
    let plannerDescription: String
    @StateObject private var run = MacTaskRun()
    @State private var finding: Task<Void, Never>?
    @State private var needsChoice = false
    let recoveryKey: String?
    private let recoveryService = "com.smartaiteam.mac.permission-task"
    let destination: String
    let shareDescription: String
    let isCurrent: @MainActor () -> Bool
    let propose: @MainActor (Data, String, String) async throws -> MacComputerPlan
    let onResult: @MainActor (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var task: String
    @State private var bridge: SATDesktopBridge?
    @State private var windows: [MacTaskWindow] = []
    @State private var selected: UInt32?
    @State private var jpeg: Data?
    @State private var plan: MacComputerPlan?
    @State private var expiry: Date?
    @State private var version = UUID()
    @State private var busy = false
    @State private var status = ""

    init(task: String, destination: String, shareDescription: String, recoveryKey: String? = nil,
         taskPlanner: @escaping MacTaskPlanner = MacTaskPlanning.local,
         visualTaskPlanner: MacVisualPlanner? = nil,
         plannerDescription: String = "Window text is processed on this Mac using Apple Intelligence.",
         isCurrent: @escaping @MainActor () -> Bool,
         propose: @escaping @MainActor (Data, String, String) async throws -> MacComputerPlan,
         onResult: @escaping @MainActor (String) -> Void) {
        _task = State(initialValue: task)
        self.visualTaskPlanner = visualTaskPlanner
        self.taskPlanner = taskPlanner
        self.plannerDescription = plannerDescription
        self.recoveryKey = recoveryKey
        self.destination = destination
        self.shareDescription = shareDescription
        self.isCurrent = isCurrent
        self.propose = propose
        self.onResult = onResult
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("What should the agent do?", text: $task, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Text("Smart AI Teams finds the app and window for your task. If needed, the planner sees open app names to help choose. " + plannerDescription)
                        .font(.callout)
                    Button("Run on this Mac") { start() }
                        .buttonStyle(.borderedProminent)
                        .disabled(bridge == nil || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if needsChoice {
                        Text("Which window should the agent use?")
                        ForEach(windows) { window in
                            Button(label(window)) { start(using: window) }
                        }
                    }
                    DisclosureGroup("Window options") {
                        Button("List windows", action: list)
                        if !windows.isEmpty {
                            Picker("Single-click preview", selection: Binding(get: { selected }, set: { value in
                                reset()
                                selected = value
                            })) {
                                Text("Select a window").tag(nil as UInt32?)
                                ForEach(windows) { w in Text(label(w)).tag(Optional(w.id)) }
                            }
                            if selected != nil { Button("Preview locally", action: preview) }
                        }
                    }
                    if let jpeg, let image = UIImage(data: jpeg) {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                            .overlay {
                                if let action = plan?.action, let x = action.x, let y = action.y {
                                    GeometryReader { g in
                                        Circle().stroke(.white, lineWidth: 6).overlay(Circle().stroke(.red, lineWidth: 3))
                                            .frame(width: 18, height: 18)
                                            .position(x: CGFloat(x) * g.size.width / 1000, y: CGFloat(y) * g.size.height / 1000)
                                    }
                                }
                            }
                        if plan == nil {
                            Text(shareDescription).font(.callout)
                            Button("Share preview with \(destination)") { Task { await share() } }
                                .disabled(task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        } else {
                            HStack {
                                Button("Approve marked click") { Task { await apply() } }
                                Button("Discard") { reset(); status = "Proposal discarded." }
                            }
                        }
                    }
                }
                .disabled(busy || run.active)
                if !run.status.isEmpty { Text(run.status).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6) }
                if let r = run.review, let image = UIImage(data: r.image) {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).overlay {
                        GeometryReader { box in
                            Circle().stroke(.red, lineWidth: 4).frame(width: 20, height: 20)
                                .position(x: CGFloat(r.x) * box.size.width / 1000, y: CGFloat(r.y) * box.size.height / 1000)
                        }
                    }
                    Button("Approve click on “" + r.label + "”") { run.approve() }
                }
                if run.active { Button("Stop task", role: .destructive) { run.stop() } }
                if let permission = SATMacPermission.blocking(status) ?? SATMacPermission.blocking(run.status), !run.active, !busy {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(permission.explanation)
                        Button("Open " + permission.rawValue + " Settings") {
                            guard isCurrent() else { return }
                            if let recoveryKey {
                                try? KeychainStore.save(key: recoveryKey, value: task, service: recoveryService)
                            }
                            if bridge?.openPrivacySettings(permission.rawValue) != true {
                                status = "Open System Settings → Privacy & Security → " + permission.rawValue + "."
                            }
                        }
                        Text("Return here after granting access. Your task stays in this window.")
                            .font(.callout)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if busy { ProgressView().padding() }
                if finding != nil { Button("Cancel search") { reset(); status = "" } }
                if !status.isEmpty { Text(status).frame(maxWidth: .infinity, alignment: .leading).padding(.top) }
            }
            .padding()
            .navigationTitle("Use this Mac")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { clearRecovery(); run.stop(); reset(); dismiss() } } }
        }
        .task {
            guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("DesktopKit.bundle"),
                  let bundle = Bundle(url: url), let type = bundle.principalClass as? SATDesktopBridge.Type else {
                status = "The desktop control component could not load."; return
            }
            bridge = type.init()
            if isCurrent(), let recoveryKey, let saved = KeychainStore.load(key: recoveryKey, service: recoveryService) {
                task = saved
                clearRecovery()
            }
        }
        .onChange(of: task) { _, _ in reset(); needsChoice = false; windows = []; selected = nil; status = "" }
        .onDisappear { run.stop(); reset() }
    }

    private func clearRecovery() {
        if let recoveryKey { KeychainStore.delete(key: recoveryKey, service: recoveryService) }
    }

    private func reset() {
        bridge?.invalidate()
        finding?.cancel()
        finding = nil
        version = UUID()
        busy = false
        jpeg = nil
        plan = nil
        expiry = nil
    }

    private func label(_ window: MacTaskWindow) -> String {
        window.app == window.title ? window.app : window.app + " — " + window.title
    }

    private func start(using choice: MacTaskWindow? = nil) {
        guard let bridge, isCurrent(), !run.active else { return }
        clearRecovery()
        reset()
        let generation = version
        let valid = { @MainActor in generation == version && isCurrent() }
        busy = true
        needsChoice = false
        status = "Finding the right window…"
        finding = Task { @MainActor in
            defer { if generation == version { busy = false; finding = nil } }
            do {
                let match: MacWindowDiscovery.Match
                if let choice {
                    let fresh = try await MacWindowDiscovery.inventory(bridge: bridge)
                    guard valid() else { return }
                    guard let live = fresh.first(where: { $0.id == choice.id && $0.pid == choice.pid && $0.title == choice.title })
                    else { throw MacComputerError("That window changed. Run the task again to find it.") }
                    match = .ready(live)
                } else {
                    match = try await MacWindowDiscovery.discover(task: task, bridge: bridge, planner: taskPlanner, current: valid)
                }
                guard valid() else { return }
                switch match {
                case .ready(let window):
                    windows = [window]
                    selected = window.id
                    status = "Using " + label(window) + "."
                    let draft = window.mail && ["reply", "respond", "response"].contains { task.localizedCaseInsensitiveContains($0) }
                    run.start(window: window, task: task, draft: draft, bridge: bridge,
                              current: isCurrent, planner: taskPlanner, visual: visualTaskPlanner, result: onResult)
                case .choose(let options):
                    windows = options
                    selected = nil
                    needsChoice = !options.isEmpty
                    status = options.isEmpty ? "No matching window is visible. Open the app or document and run the task again." : ""
                case .open, .consult:
                    throw MacComputerError("Couldn’t identify a window for this task.")
                }
            } catch { if valid() { status = error.localizedDescription } }
        }
    }

    private func list() {
        guard let bridge, isCurrent() else { return }
        reset()
        let generation = version
        busy = true
        finding = Task { @MainActor in
            defer { if generation == version { busy = false; finding = nil } }
            do {
                let fresh = try await MacWindowDiscovery.inventory(bridge: bridge)
                guard generation == version, isCurrent() else { return }
                windows = fresh.sorted { ($0.app, $0.title) < ($1.app, $1.title) }
                selected = nil
                needsChoice = false
                status = windows.isEmpty ? "No visible app windows." : ""
            } catch { if generation == version { status = error.localizedDescription } }
        }
    }

    private func preview() {
        guard isCurrent(), let bridge, let window = windows.first(where: { $0.id == selected }) else { return }
        reset()
        let generation = version
        busy = true
        bridge.preview(window.pid, window: window.id) { bytes, error in
            guard generation == version, isCurrent() else { return }
            jpeg = bytes
            busy = false
            status = error ?? ""
        }
    }

    private func share() async {
        guard !busy, isCurrent(), let jpeg, let w = windows.first(where: { $0.id == selected }) else { return }
        let generation = version
        busy = true
        defer { if generation == version { busy = false } }
        do {
            let proposal = try await propose(jpeg, task, w.app)
            guard generation == version, isCurrent() else { return }
            let action = proposal.action
            if action.kind == "done" { status = action.message ?? "Finished."; reset(); return }
            guard action.kind == "click", let x = action.x, let y = action.y, (0..<1000).contains(x), (0..<1000).contains(y) else {
                throw MacComputerError("The agent returned an invalid click. Review another preview to retry.")
            }
            plan = proposal
            expiry = Date().addingTimeInterval(90)
            status = "Review the marked point in \(w.app)."
        } catch { if generation == version { status = error.localizedDescription } }
    }

    private func apply() async {
        guard !busy, let bridge, let plan, let expiry, let x = plan.action.x, let y = plan.action.y else { return }
        guard isCurrent(), Date() < expiry else { reset(); status = "The proposal expired. Preview the window again."; return }
        let generation = version
        self.plan = nil
        busy = true
        do {
            try await plan.approve()
            guard version == generation, isCurrent(), Date() < expiry else { throw MacComputerError("The proposal expired.") }
            bridge.apply(x, y: y, authorized: { version == generation && isCurrent() && Date() < expiry }) { error in
                guard version == generation, isCurrent() else { return }
                let result = "Applied the approved click in " + (windows.first { $0.id == selected }?.app ?? "the selected app") + "."
                reset()
                status = error ?? result
                if error == nil { onResult(result) }
            }
        } catch { if version == generation { reset(); status = error.localizedDescription } }
    }
}
#endif
