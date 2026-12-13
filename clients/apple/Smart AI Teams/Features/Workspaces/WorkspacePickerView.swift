import SwiftUI

struct WorkspacePickerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    var onFlowComplete: (() -> Void)? = nil
    @State private var connectingId: String?
    @State private var error: String?
    @State private var query = ""
    @State private var connectionTask: Task<Void, Never>?
    @State private var connectionID = UUID()
    @State private var lastAttemptedWorkspace: WorkspaceRecord?

    private var filtered: [WorkspaceRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return session.workspaces }
        return session.workspaces.filter {
            $0.displayName.lowercased().contains(q) || $0.id.lowercased().contains(q)
        }
    }

    var body: some View {
        let p = theme.palette
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your workspaces")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(p.text)
                        if let user = session.cpUser {
                            Text(user.name ?? user.email)
                                .font(.subheadline)
                                .foregroundStyle(p.textMuted)
                        }
                    }
                    .satStaggeredAppear(index: 0)

                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(p.textMuted)
                        TextField("Search workspaces", text: $query)
                            .textInputAutocapitalization(.never)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(p.surface.opacity(0.9))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(p.border.opacity(0.4), lineWidth: 1))
                    )
                    .satStaggeredAppear(index: 1)

                    if session.workspaces.isEmpty {
                        SATEmptyState(
                            icon: "building.2",
                            title: "No workspaces yet",
                            message: "Create your first workspace at app.smartaiteam.com, then return here to connect."
                        )
                        .satStaggeredAppear(index: 2)
                    }

                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, ws in
                        Button {
                            startConnecting(ws)
                        } label: {
                            workspaceRow(ws)
                        }
                        .buttonStyle(SATPressStyle())
                        .disabled(connectingId != nil)
                        .satStaggeredAppear(index: 2 + index)
                    }

                    if let error {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(error).font(.footnote).foregroundStyle(p.danger)
                            if let workspace = lastAttemptedWorkspace {
                                SATButton(title: "Try again", kind: .ghost) { startConnecting(workspace) }
                                    .disabled(connectingId != nil)
                            }
                        }
                    } else if let last = session.lastError {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(last).font(.footnote).foregroundStyle(p.danger)
                            Text("Choose a workspace to try again.").font(.footnote).foregroundStyle(p.textMuted)
                        }
                    }

                    SATButton(title: "Sign out", kind: .ghost) {
                        Task {
                            cancelConnection()
                            await session.signOut()
                            onFlowComplete?()
                        }
                    }
                    .padding(.top, 8)
                }
                .padding(24)
            }
            .allowsHitTesting(session.workspaceOpeningStatus == nil)
            .accessibilityHidden(session.workspaceOpeningStatus != nil)
            .refreshable {
                guard connectingId == nil else { return }
                do { try await session.reloadWorkspaces(); error = nil }
                catch { self.error = UserFacingError.message(for: error) }
            }
            .onDisappear { cancelConnection() }
            .navigationBarHidden(true)
        }
        .overlay {
            if let status = session.workspaceOpeningStatus {
                SATWorkspaceOpeningModal(status: status, cancel: cancelConnection)
            }
        }
    }

    @ViewBuilder
    private func workspaceRow(_ ws: WorkspaceRecord) -> some View {
        let p = theme.palette
        let active = ws.status == "active"
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(colors: [p.primary, p.primaryStrong], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .frame(width: 48, height: 48)
                .overlay {
                    Text(String(ws.displayName.prefix(1)).uppercased())
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(ws.displayName)
                    .font(.headline)
                    .foregroundStyle(p.text)
                Text(connectingId == ws.id ? "Opening…" : (active ? "Workspace set up" : (ws.status ?? "unknown")))
                    .font(.caption)
                    .foregroundStyle(active ? p.success : p.textMuted)
            }
            Spacer()
            if connectingId == ws.id {
                ProgressView().tint(p.primary)
            } else {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.title2)
                    .foregroundStyle(p.primary)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(p.surface.opacity(0.94))
                .shadow(color: p.shadowSoft, radius: 10, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(p.border.opacity(0.35), lineWidth: 1)
        )
    }

    @MainActor
    private func startConnecting(_ workspace: WorkspaceRecord) {
        guard connectingId == nil else { return }
        let id = UUID()
        connectionID = id
        connectingId = workspace.id
        lastAttemptedWorkspace = workspace
        connectionTask = Task { await connect(workspace, id: id) }
    }

    @MainActor
    private func cancelConnection() {
        connectionTask?.cancel()
        connectionID = UUID()
        connectionTask = nil
        session.cancelWorkspaceOpening()
        connectingId = nil
    }

    @MainActor
    private func connect(_ ws: WorkspaceRecord, id: UUID) async {
        error = nil
        session.lastError = nil
        defer { if connectionID == id { connectingId = nil } }
        do {
            try await session.connectWorkspace(ws)
            SATHaptics.success()
            onFlowComplete?()
        } catch is CancellationError {
            // Cancel/closing the picker should not show a server failure.
        } catch let err {
            guard !Task.isCancelled, connectionID == id else { return }
            self.error = UserFacingError.message(for: err)
        }
    }
}

/// A modal isolates opening/cancellation from workspace selection and sign-out.
struct SATWorkspaceOpeningModal: View {
    @Environment(\.satTheme) private var theme
    let status: String
    let cancel: () -> Void
    @AccessibilityFocusState private var announcementFocused: Bool

    var body: some View {
        let p = theme.palette
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 20) {
                ProgressView().controlSize(.large).tint(p.primary)
                    .accessibilityHidden(true)
                Text(status)
                    .font(.satTitle2.weight(.semibold))
                    .foregroundStyle(p.text)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($announcementFocused)
                Text("Connecting securely to your workspace.")
                    .font(.satBody).foregroundStyle(p.textMuted)
                    .multilineTextAlignment(.center)
                SATButton(title: "Cancel", kind: .ghost, action: cancel)
                    .accessibilityIdentifier("workspace-opening-cancel")
            }
            .padding(28)
            .frame(maxWidth: 360)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(p.border.opacity(0.6), lineWidth: 1))
            .padding(24)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, cancel)
        }
        .task { announcementFocused = true }
    }
}
