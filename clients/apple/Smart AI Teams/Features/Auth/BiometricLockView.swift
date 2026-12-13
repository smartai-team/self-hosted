import SwiftUI

struct BiometricLockView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var unlocking = false
    @State private var errorMessage: String?
    @State private var unlockTask: Task<Void, Never>?
    @State private var attempt: UUID?

    var body: some View {
        let p = theme.palette
        ZStack {
            SATBackground()
                .ignoresSafeArea()

            VStack(spacing: 28) {
                SATBrandMark(size: 88)
                    .satStaggeredAppear(index: 0)

                Text("Workspace Locked")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(p.text)
                    .satStaggeredAppear(index: 1)

                SATButton(
                    title: "Unlock",
                    systemImage: "lock.open",
                    kind: .primary,
                    isLoading: unlocking
                ) {
                    guard !unlocking else { return }
                    unlockTask = Task { await unlock() }
                }
                .satStaggeredAppear(index: 2)

                SATButton(title: "Sign out", kind: .ghost) {
                    Task { await session.signOut() }
                }
                .satStaggeredAppear(index: 3)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(p.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .padding(32)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)) { _ in cancelUnlock() }
        .onChange(of: session.cpToken) { _, _ in cancelUnlock() }
        .onDisappear { cancelUnlock() }
    }

    private func cancelUnlock() {
        unlockTask?.cancel()
        if let attempt { session.cancelBiometricUnlock(attempt) }
    }

    @MainActor
    private func unlock() async {
        guard !unlocking, let id = session.beginBiometricUnlock() else { return }
        attempt = id
        unlocking = true
        errorMessage = nil
        defer { session.cancelBiometricUnlock(id); attempt = nil; unlocking = false }
        do {
            try await SATBiometricLock.unlock(reason: "Unlock your workspace")
            try Task.checkCancellation()
            guard session.completeBiometricUnlock(id) else { return }
            SATHaptics.success()
            NotificationCenter.default.post(name: .satNavigationPending, object: nil)
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            let ns = error as NSError
            if ns.domain == LAError.errorDomain {
                let code = LAError.Code(rawValue: ns.code)
                if code == .userCancel || code == .systemCancel {
                    return
                }
            }
            errorMessage = UserFacingError.message(for: error)
        }
    }
}

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif
