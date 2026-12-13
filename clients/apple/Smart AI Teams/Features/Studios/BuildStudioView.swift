import SwiftUI

struct BuildStudioView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    @State private var section = SATBuildSection.studio
    @State private var projects: [SATBuildProject] = []
    @State private var agents: [AgentSummary] = []
    @State private var loading = true
    @State private var error: String?
    @State private var creating = false
    @State private var selected: SATBuildProject?
    @State private var request = UUID()
    private var current: Bool { !Task.isCancelled && canUse() && scope == SATWorkspaceScope(session: session) }
    private var readContext: SATBuildReadContext {
        SATBuildReadContext(scope: scope, api: { session.makeTenantAPI()?.studio }, allowed: { canUse() && scope == SATWorkspaceScope(session: session) }, denied: onDenied)
    }
    var body: some View {
        VStack(spacing: 0) {
            Picker("Build section", selection: $section) {
                ForEach(SATBuildSection.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
            if section == .studio { studio }
            else { SATBuildWorkspaceView(section: section, context: readContext, onStudio: { section = .studio }) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var studio: some View {
        Group {
            if loading && projects.isEmpty { SATShimmerStack(rows: 4) }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Spacer()
                            Button { creating = true } label: { Label("New project", systemImage: "plus") }.disabled(agents.isEmpty || !canUse())
                        }
                        if let error { Text(error).font(.satCaption).foregroundStyle(theme.palette.danger); Button("Retry") { Task { await load() } } }
                        if projects.isEmpty { SATEmptyState(icon: "hammer", title: "Build your next idea", message: "Create a project, make changes with your agent and preview the result.") }
                        ForEach(projects) { project in
                            Button { selected = project } label: {
                                SATCard {
                                    HStack(spacing: 12) {
                                        Image(systemName: "shippingbox").font(.title2)
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(project.title).font(.satHeadline)
                                            Text(project.sitesPath).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                                            SATProfileStack(ids: project.agentIds)
                                            Text(project.agentIds.map { "@" + $0 }.joined(separator: ", ")).font(.satCaption)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                    }.foregroundStyle(theme.palette.text)
                                }
                            }.buttonStyle(.plain).disabled(project.root == nil || project.agentIds.isEmpty)
                            .accessibilityHint("Open project files, editing and preview")
                        }
                    }.foregroundStyle(theme.palette.text).padding(16).satFloatingTabBarContentInset(extra: 12)
                }.refreshable { await load() }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
        .sheet(isPresented: $creating) {
            BuildCreateProjectView(agents: agents, scope: scope, canUse: canUse, onDenied: onDenied) { project in
                projects.insert(project, at: 0)
            }
            .opacity(canUse() ? 1 : 0).allowsHitTesting(canUse()).accessibilityHidden(!canUse())
            .overlay { if !canUse() { SATStudioAccessPlaceholder() } }
            .satModalEnvironments(session: session, theme: theme)
        }
        .sheet(item: $selected) { project in
            BuildProjectView(project: project, scope: scope, canUse: canUse, onDenied: onDenied)
                .opacity(canUse() ? 1 : 0).allowsHitTesting(canUse()).accessibilityHidden(!canUse())
                .overlay { if !canUse() { SATStudioAccessPlaceholder() } }
                .satModalEnvironments(session: session, theme: theme)
        }
    }
    @MainActor private func load() async {
        guard current else { return }; let token = UUID(); request = token
        loading = true; error = nil; defer { if request == token { loading = false } }
        if session.usePreviewData { projects = SATStudioPreview.allProjects(scope: scope); agents = PreviewData.agents; return }
        guard let api = session.makeTenantAPI() else { error = "Workspace not connected"; return }
        async let loaded = SATWorkflowAccessRead.result(operation: { try await api.studio.builds() }, onDenied: { if current { onDenied() } })
        async let loadedAgents = api.fetchAgents()
        do {
            let result = await loaded; let rows = try result.get(); let team = try await loadedAgents
            guard current, request == token else { return }
            projects = rows; agents = team.filter { $0.disabled != true }
        } catch { guard current, request == token else { return }; self.error = UserFacingError.message(for: error) }
    }
}

private struct BuildCreateProjectView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let agents: [AgentSummary]
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    var onCreated: (SATBuildProject) -> Void
    @State private var title = ""
    @State private var agentID = ""
    @State private var working = false
    @State private var error: String?
    @State private var uncertain = false
    private var current: Bool { canUse() && scope == SATWorkspaceScope(session: session) }
    var body: some View {
        NavigationStack {
            Form {
                Section("Your project") {
                    TextField("Project name", text: $title).accessibilityLabel("Project name")
                    Picker("Builder", selection: $agentID) { ForEach(agents) { Text($0.displayName).tag($0.id) } }
                    Text("Start with a simple page, then edit the code or ask your builder for changes.").font(.satCaption)
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                if uncertain { Section { Text("Creation was not fully confirmed. Close and refresh Build to check for the project before trying again.") } }
                Section { Button(working ? "Creating…" : "Create project") { Task { await create() } }.disabled(working || uncertain || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 100 || agentID.isEmpty || !current) }
            }.navigationTitle("New project").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working) } }
            .interactiveDismissDisabled(working)
            .onAppear { if agentID.isEmpty { agentID = agents.first?.id ?? "" } }
        }
    }
    @MainActor private func create() async {
        guard current, !working, !uncertain, !agentID.isEmpty else { return }
        working = true; error = nil; defer { working = false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = name.lowercased().split(whereSeparator: { !$0.isASCII || !$0.isLetter && !$0.isNumber }).joined(separator: "-")
        let path = String((slug.isEmpty ? "project" : slug).prefix(50)) + "-" + UUID().uuidString.prefix(8).lowercased()
        let project = SATBuildProject(id: path, sitesPath: path, title: name, agentIds: [agentID])
        guard let root = project.root else { return }
        if session.usePreviewData { SATStudioPreview.create(project, scope: scope); onCreated(project); dismiss(); return }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do {
            try await api.mutate(agent: agentID, op: "mkdir", path: root, root: root)
            guard current else { uncertain = true; return }
            try await api.mutate(agent: agentID, op: "create", path: root + "/index.html", root: root, content: SATBuildPaths.starter(title: name))
            guard current else { uncertain = true; return }
            try await api.register(project)
            guard current else { uncertain = true; return }
            onCreated(project); dismiss()
        } catch {
            guard current else { uncertain = true; return }
            if (error as? APIError)?.statusCode == 403 { onDenied() }
            self.error = UserFacingError.message(for: error); uncertain = true
        }
    }
}

private struct BuildProjectView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let project: SATBuildProject
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    @State private var preview = false
    @State private var refresh = UUID()
    var body: some View {
        NavigationStack {
            BuildDirectoryView(project: project, directory: project.root ?? "", scope: scope, canUse: canUse, onDenied: onDenied)
                .id(refresh)
                .navigationTitle(project.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("Preview") { preview = true } }
                }
                .navigationDestination(for: FSEntry.self) { entry in
                    if entry.isDirectory {
                        BuildDirectoryView(project: project, directory: entry.path, scope: scope, canUse: canUse, onDenied: onDenied).navigationTitle(entry.name)
                    } else {
                        BuildFileEditorView(project: project, entry: entry, scope: scope, canUse: canUse, onDenied: onDenied)
                    }
                }
        }
        .sheet(isPresented: $preview) {
            NavigationStack {
                if let root = project.root, let agent = project.agentIds.first {
                    SATBuildPreviewView(agent: agent, root: root, scope: scope, canUse: canUse)
                        .navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = false; refresh = UUID() } } }
                }
            }
        }
    }
}

private struct BuildDirectoryView: View {
    @Environment(AppSession.self) private var session
    let project: SATBuildProject
    let directory: String
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    @State private var entries: [FSEntry] = []
    @State private var loading = true
    @State private var error: String?
    @State private var newName = ""
    @State private var newFile = false
    @State private var working = false
    private var current: Bool { !Task.isCancelled && canUse() && scope == SATWorkspaceScope(session: session) }
    var body: some View {
        List {
            if loading { ProgressView() }
            if let error { Text(error).foregroundStyle(.red); Button("Retry") { Task { await load() } } }
            ForEach(entries) { entry in
                NavigationLink(value: entry) { Label(entry.name, systemImage: entry.isDirectory ? "folder" : "doc.text") }
            }
            if !loading && entries.isEmpty { Text("No files in this folder.").font(.satCaption) }
            Button { newName = ""; newFile = true } label: { Label("New file", systemImage: "doc.badge.plus") }.disabled(working)
        }
        .task { await load() }.refreshable { await load() }
        .alert("New text file", isPresented: $newFile) {
            TextField("filename.html", text: $newName)
            Button("Cancel", role: .cancel) { }
            Button("Create") { Task { await createFile() } }
        } message: { Text("Add a file in this folder. Existing files are kept.") }
    }
    @MainActor private func load() async {
        guard current, let root = project.root, let agent = project.agentIds.first else { return }
        loading = true; error = nil; defer { loading = false }
        if session.usePreviewData { entries = SATStudioPreview.files(root: root, directory: directory, scope: scope); return }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do { let rows = try await api.files(agent: agent, path: directory, root: root); guard current else { return }; entries = rows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        catch { handle(error) }
    }
    @MainActor private func createFile() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current, !working, !name.contains("/"), SATBuildPaths.validRelative(name), let root = project.root, let agent = project.agentIds.first else { error = "Enter a filename without folders."; return }
        working = true; defer { working = false }
        let path = directory + "/" + name
        if session.usePreviewData { SATStudioPreview.write(path: path, content: "", scope: scope); entries.append(FSEntry(name: name, path: path, kind: "file", bytes: 0, updatedAt: nil)); return }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do { try await api.mutate(agent: agent, op: "create", path: path, root: root, content: ""); guard current else { return }; await load() }
        catch { handle(error) }
    }
    private func handle(_ failure: Error) {
        guard current else { return }
        if (failure as? APIError)?.statusCode == 403 { onDenied() }
        error = UserFacingError.message(for: failure)
    }
}

private struct BuildFileEditorView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let project: SATBuildProject
    let entry: FSEntry
    let scope: SATWorkspaceScope
    var canUse: () -> Bool
    var onDenied: () -> Void
    @State private var content = ""
    @State private var baseline = ""
    @State private var loaded = false
    @State private var loading = true
    @State private var working = false
    @State private var error: String?
    @State private var instruction = ""
    @State private var showAI = false
    @State private var reply: String?
    @State private var assistantUncertain = false
    @State private var asking = false
    @State private var discard = false
    @State private var discarded = false
    @State private var conflict: String?
    @State private var preview = false
    private var current: Bool { !Task.isCancelled && canUse() && scope == SATWorkspaceScope(session: session) }
    private var dirty: Bool { content != baseline }
    private var draftKey: String { (project.agentIds.first ?? "") + ":" + entry.path }
    private var draft: SATBuildEditorDraft { SATBuildEditorDraft(content: content, baseline: baseline, instruction: instruction, reply: reply, assistantUncertain: assistantUncertain || asking) }
    private func rememberDraft() { if loaded && !discarded { SATStudioDraftMemory.storeFile(draft, key: draftKey, scope: scope) } }
    var body: some View {
        VStack(spacing: 10) {
            if let error { Text(error).font(.satCaption).foregroundStyle(.red).padding(.horizontal) }
            if let remote = conflict {
                Text("This file changed elsewhere. Your draft is still here.").font(.satCaption)
                HStack {
                    Button("Copy my draft") { UIPasteboard.general.string = content }
                    Button("Load latest") { content = remote; baseline = remote; conflict = nil; error = nil }
                    Button("Keep my draft") { baseline = remote; conflict = nil; error = "Review your draft, then tap Save to replace the latest version." }
                }.font(.satCaption)
            }
            if loading { ProgressView() }
            if !loaded && !loading { Button("Retry loading file") { Task { await load() } } }
            if content.utf8.count > 48_000 { Text("AI suggestions are available for files under 48 KB.").font(.satCaption) }
            if content.utf8.count > 200_000 { Text("Keep files under 200 KB in the mobile editor.").font(.satCaption).foregroundStyle(.red) }
            TextEditor(text: $content).font(.system(.body, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel("Code editor").disabled(!loaded || loading || working)
            HStack {
                Button("Ask AI") { showAI = true }.disabled(!loaded || working || loading || content.utf8.count > 48_000)
                Spacer()
                if working { ProgressView() }
                Text(dirty ? "Unsaved changes" : "Saved").font(.satCaption)
                Button("Preview") { preview = true }.disabled(!loaded || working || dirty)
            }.padding()
        }
        .navigationTitle(entry.name).navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Back") { if dirty { discard = true } else { dismiss() } }.disabled(working) }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(!loaded || !dirty || working || loading || conflict != nil || content.utf8.count > 200_000) }
        }
        .interactiveDismissDisabled(dirty || working)
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard) { Button("Discard changes", role: .destructive) { discarded = true; SATStudioDraftMemory.clearFile(draftKey, scope: scope); dismiss() }; Button("Keep editing", role: .cancel) { } }
        .task { await load() }
        .onChange(of: draft) { _, _ in rememberDraft() }
        .sheet(isPresented: $showAI) {
            aiSheet.opacity(current ? 1 : 0).allowsHitTesting(current).accessibilityHidden(!current)
                .overlay { if !current { SATStudioAccessPlaceholder() } }
        }
        .sheet(isPresented: $preview) {
            NavigationStack {
                if let root = project.root, let agent = project.agentIds.first {
                    SATBuildPreviewView(agent: agent, root: root, scope: scope, canUse: canUse)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = false } } }
                }
            }
        }
    }
    private var aiSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Describe the changes").font(.satHeadline)
                    TextEditor(text: $instruction).font(.satBody).frame(minHeight: 120).accessibilityLabel("Build instructions")
                    Text("Uses your builder agent and workspace allowance.").font(.satCaption)
                    Button(working ? "Asking your builder…" : "Suggest changes") { Task { await assist() } }
                        .disabled(working || assistantUncertain || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || instruction.utf16.count > 8000 || !current)
                    if let error { Text(error).foregroundStyle(.red).font(.satCaption) }
                    if assistantUncertain { Text("The response was not confirmed. Check your project before sending another request.").font(.satCaption) }
                    if let reply {
                        Text(reply).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if let proposal = SATBuildPaths.proposal(reply) {
                            Button("Use proposed changes") { guard current else { return }; content = proposal; rememberDraft(); showAI = false }
                            Text("Review the code, then tap Save.").font(.satCaption)
                        }
                    }
                }.padding()
            }.navigationTitle("Build with AI").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAI = false }.disabled(working) } }
            .interactiveDismissDisabled(working)
        }
    }
    @MainActor private func load() async {
        guard current, let root = project.root, let agent = project.agentIds.first else { return }
        loading = true; defer { loading = false }
        guard (entry.bytes ?? 0) <= 200_000 else { error = "This file is too large for the mobile editor."; return }
        if session.usePreviewData { content = SATStudioPreview.read(path: entry.path, root: root, scope: scope); baseline = content; loaded = true; restoreDraft(remote: content); return }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do { let text = try await api.read(agent: agent, path: entry.path, root: root); guard current else { return }; content = text; baseline = text; loaded = true; restoreDraft(remote: text) }
        catch { handle(error) }
    }
    private func restoreDraft(remote: String) {
        guard let saved = SATStudioDraftMemory.file(draftKey, scope: scope) else { return }
        instruction = saved.instruction; reply = saved.reply; assistantUncertain = saved.assistantUncertain
        if saved.content != saved.baseline {
            content = saved.content
            baseline = saved.baseline
            if remote == SATBuildPaths.canonicalSavedText(saved.content) { content = remote; baseline = remote }
            else if remote != saved.baseline { conflict = remote }
        }
    }
    @MainActor private func save() async {
        guard current, !working, dirty, conflict == nil, let root = project.root, let agent = project.agentIds.first else { return }
        working = true; error = nil; defer { working = false }
        let draft = SATBuildPaths.canonicalSavedText(content)
        if session.usePreviewData { SATStudioPreview.write(path: entry.path, content: draft, scope: scope); content = draft; baseline = draft; rememberDraft(); return }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do {
            let remote = try await api.read(agent: agent, path: entry.path, root: root)
            guard current else { return }
            if remote == draft { content = draft; baseline = draft; rememberDraft(); return }
            guard remote == baseline else { conflict = remote; return }
            try await api.mutate(agent: agent, op: "write", path: entry.path, root: root, content: draft)
            guard current else { return }; content = draft; baseline = draft; rememberDraft()
        } catch { handle(error) }
    }
    @MainActor private func assist() async {
        guard current, !working, !assistantUncertain, let root = project.root, let agent = project.agentIds.first else { return }
        working = true; asking = true; error = nil; reply = nil; defer { working = false; asking = false }
        if session.usePreviewData { reply = "Updated the page.\n```html\n" + SATBuildPaths.starter(title: "Your updated project") + "\n```"; return }
        guard let api = session.makeTenantAPI()?.studio else { return }
        do {
            let result = try await api.assist(agent: agent, path: entry.path, root: root, content: content, instruction: instruction)
            guard current else { assistantUncertain = true; rememberDraft(); return }; reply = result
        } catch {
            handle(error)
            let status = (error as? APIError)?.statusCode
            assistantUncertain = status == nil || (status ?? 0) >= 500
        }
    }
    private func handle(_ failure: Error) {
        guard current else { return }
        if (failure as? APIError)?.statusCode == 403 { onDenied() }
        error = UserFacingError.message(for: failure)
    }
}
