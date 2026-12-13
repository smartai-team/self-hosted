import SwiftUI

private enum AuthScreenMode: String, CaseIterable {
    case login
    case signup

    var title: String {
        switch self {
        case .login: return "Sign in"
        case .signup: return "Create account"
        }
    }

    var submitTitle: String {
        switch self {
        case .login: return "Sign in"
        case .signup: return "Create account"
        }
    }

    var flow: NativeAuthFlow {
        switch self {
        case .login: return .login
        case .signup: return .signup
        }
    }
}

struct SignInView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @State private var mode: AuthScreenMode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var fullName = ""
    @State private var working = false
    @State private var showGoogle = false
    @State private var showEmailSheet = false
    @State private var showSelfHosted = false

    var body: some View {
        let p = theme.palette
        ZStack {
            SignInAmbientField(palette: p, isDark: theme.colorScheme == .dark)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    hero(palette: p)
                        .padding(.top, 48)
                        .padding(.bottom, 36)

                    authActions(palette: p)
                        .satStaggeredAppear(index: 4)

                    accountFooter(palette: p)
                        .padding(.top, 20)
                        .satStaggeredAppear(index: 5)

                    if let err = session.lastError {
                        errorBanner(err, palette: p)
                            .padding(.top, 16)
                    }
                }
                #if targetEnvironment(macCatalyst)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                #endif
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
            }
        }
        .task {
            await NativeAuthService.prefetchConfig()
            showGoogle = NativeAuthService.isGoogleSignInAvailable
        }
        .sheet(isPresented: $showEmailSheet) {
            EmailAuthSheet(
                mode: $mode,
                email: $email,
                password: $password,
                fullName: $fullName,
                working: $working,
                errorMessage: session.lastError,
                onSubmit: { Task { await submitEmailPassword() } }
            )
        }
    }

    // MARK: - Hero

    @ViewBuilder
    private func hero(palette p: SATThemePalette) -> some View {
        VStack(spacing: 22) {
            SATBrandMark(size: 92, showGlow: true)
                .satStaggeredAppear(index: 0)

            VStack(alignment: .center, spacing: 10) {
                Text("Your AI team,")
                    .font(.satDisplayHero)
                    .foregroundStyle(p.text)
                Text("always within reach.")
                    .font(.satDisplayHero)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [p.primary, p.primaryStrong],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
            .satStaggeredAppear(index: 2)
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private func authActions(palette p: SATThemePalette) -> some View {
        VStack(spacing: 14) {
            SATButton(title: "Continue with email", systemImage: "envelope.fill", kind: .primary, isLoading: false) {
                session.lastError = nil
                mode = .login
                showEmailSheet = true
            }
            .disabled(working)

            Button("Open self-hosted workspace") { showSelfHosted = true }
                .fullScreenCover(isPresented: $showSelfHosted) { SATSelfHostedWorkspace() }

            SignInOrDivider(palette: p)

            if showGoogle {
                SignInOutlineProviderButton(
                    title: "Continue with Google",
                    systemImage: "g.circle.fill",
                    palette: p,
                    isDark: theme.colorScheme == .dark,
                    isLoading: working
                ) {
                    Task { await signInGoogle() }
                }
            }

            #if !(targetEnvironment(macCatalyst) && SAT_LOCAL_MAC)
            SignInAppleProviderButton(isLoading: working) {
                Task { await signInApple() }
            }
            #endif

        }
        .signInGlassCard(palette: p, isDark: theme.colorScheme == .dark)
    }

    @ViewBuilder
    private func accountFooter(palette p: SATThemePalette) -> some View {
        Button {
            SATHaptics.selection()
            session.lastError = nil
            mode = .signup
            showEmailSheet = true
        } label: {
            HStack(spacing: 4) {
                Text("New to Smart AI Teams?")
                    .foregroundStyle(p.textMuted)
                Text("Create account")
                    .foregroundStyle(p.primaryStrong)
                    .fontWeight(.semibold)
            }
            .font(.satSubheadline)
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    @ViewBuilder
    private func errorBanner(_ message: String, palette p: SATThemePalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(p.danger)
            Text(message)
                .font(.footnote)
                .foregroundStyle(p.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                .fill(p.danger.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                        .stroke(p.danger.opacity(0.25), lineWidth: 1)
                )
        )
    }

    // MARK: - Auth handlers

    @MainActor
    private func submitEmailPassword() async {
        working = true
        session.lastError = nil
        defer { working = false }
        do {
            let result = try await NativeAuthService.signInWithEmailPassword(
                email: email,
                password: password,
                name: mode == .signup ? fullName : nil,
                flow: mode.flow
            )
            showEmailSheet = false
            try await session.completeNativeSignIn(result, flow: mode.flow)
        } catch {
            session.lastError = UserFacingError.message(for: error)
        }
    }

    @MainActor
    private func signInApple() async {
        working = true
        session.lastError = nil
        defer { working = false }
        do {
            let result = try await NativeAuthService.signInWithApple(flow: mode.flow)
            try await session.completeNativeSignIn(result, flow: mode.flow)
        } catch {
            session.lastError = UserFacingError.message(for: error)
        }
    }

    @MainActor
    private func signInGoogle() async {
        working = true
        session.lastError = nil
        defer { working = false }
        guard let presenter = SATRootPresenter.topViewController() else {
            session.lastError = "Could not present Google Sign-In."
            return
        }
        do {
            let result = try await NativeAuthService.signInWithGoogle(flow: mode.flow, presenter: presenter)
            try await session.completeNativeSignIn(result, flow: mode.flow)
        } catch is CancellationError {
            return
        } catch {
            session.lastError = UserFacingError.message(for: error)
        }
    }
}

// MARK: - Ambient & chrome

private struct SignInAmbientField: View {
    let palette: SATThemePalette
    let isDark: Bool
    @State private var drift = false

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [palette.primary.opacity(isDark ? 0.35 : 0.22), .clear],
                        center: .center,
                        startRadius: 20,
                        endRadius: 220
                    )
                )
                .frame(width: 420, height: 420)
                .blur(radius: 12)
                .offset(x: drift ? 48 : -32, y: drift ? -120 : -88)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [palette.primarySoft.opacity(isDark ? 0.28 : 0.45), .clear],
                        center: .center,
                        startRadius: 10,
                        endRadius: 180
                    )
                )
                .frame(width: 360, height: 360)
                .blur(radius: 8)
                .offset(x: drift ? -72 : 64, y: drift ? 280 : 320)

            Ellipse()
                .fill(palette.success.opacity(isDark ? 0.12 : 0.08))
                .frame(width: 280, height: 140)
                .blur(radius: 50)
                .offset(x: drift ? 40 : -20, y: 180)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                drift.toggle()
            }
        }
    }
}

private struct SignInOrDivider: View {
    let palette: SATThemePalette

    var body: some View {
        HStack(spacing: 14) {
            line
            Text("or")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.textMuted.opacity(0.9))
                .textCase(.uppercase)
                .tracking(0.8)
            line
        }
    }

    private var line: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [palette.border.opacity(0.05), palette.border.opacity(0.45), palette.border.opacity(0.05)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1)
    }
}

private struct SignInGlassCardModifier: ViewModifier {
    let palette: SATThemePalette
    let isDark: Bool

    func body(content: Content) -> some View {
        content
            .padding(20)
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .background(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(palette.surface.opacity(isDark ? 0.35 : 0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        palette.primary.opacity(isDark ? 0.35 : 0.22),
                                        palette.border.opacity(0.2),
                                        palette.primaryStrong.opacity(0.15),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: palette.shadowSoft.opacity(isDark ? 0.5 : 0.35), radius: 32, y: 16)
            }
    }
}

private extension View {
    func signInGlassCard(palette: SATThemePalette, isDark: Bool) -> some View {
        modifier(SignInGlassCardModifier(palette: palette, isDark: isDark))
    }
}

private struct SignInOutlineProviderButton: View {
    let title: String
    let systemImage: String
    let palette: SATThemePalette
    let isDark: Bool
    var isLoading: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            SATHaptics.light()
            action()
        } label: {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .tint(palette.text)
                } else {
                    Image(systemName: systemImage)
                        .font(.body.weight(.semibold))
                }
                Text(title)
                    .font(.satBody.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
            .foregroundStyle(palette.text)
            .background(
                Capsule()
                    .fill(isDark ? palette.surfaceMuted.opacity(0.65) : Color.white.opacity(0.92))
            )
            .overlay(
                Capsule()
                    .stroke(palette.border.opacity(isDark ? 0.45 : 0.35), lineWidth: 1)
            )
            .shadow(color: palette.shadowSoft.opacity(0.2), radius: 12, y: 4)
        }
        .buttonStyle(SATPressStyle())
        .disabled(isLoading)
        .opacity(isLoading ? 0.7 : 1)
    }
}

private struct SignInAppleProviderButton: View {
    var isLoading: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            SATHaptics.light()
            action()
        } label: {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "apple.logo")
                        .font(.body.weight(.semibold))
                }
                Text("Continue with Apple")
                    .font(.satBody.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
            .foregroundStyle(.white)
            .background(Capsule().fill(Color.black))
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.35), radius: 16, y: 8)
        }
        .buttonStyle(SATPressStyle())
        .disabled(isLoading)
        .opacity(isLoading ? 0.75 : 1)
    }
}

// MARK: - Email sheet

private struct EmailAuthSheet: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Binding var mode: AuthScreenMode
    @Binding var email: String
    @Binding var password: String
    @Binding var fullName: String
    @Binding var working: Bool
    let errorMessage: String?
    let onSubmit: () -> Void

    private var canSubmit: Bool {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.contains("@"), trimmedEmail.contains(".") else { return false }
        return password.count >= 8
    }

    var body: some View {
        let p = theme.palette
        let isDark = theme.colorScheme == .dark
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(mode == .signup ? "Set up your control plane access." : "Welcome back — pick up where your team left off.")
                            .font(.satFootnote)
                            .foregroundStyle(p.textMuted)
                            .padding(.bottom, 4)

                        EmailAuthModeToggle(mode: $mode, palette: p, isDark: isDark)
                            .disabled(working)

                        if mode == .signup {
                            emailField("Full name", palette: p) {
                                TextField("Your name", text: $fullName)
                                    .textContentType(.name)
                                    .textInputAutocapitalization(.words)
                                    .autocorrectionDisabled()
                            }
                        }

                        emailField("Email", palette: p) {
                            TextField("you@company.com", text: $email)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        emailField("Password", palette: p) {
                            SecureField(mode == .signup ? "At least 8 characters" : "Password", text: $password)
                                .textContentType(mode == .signup ? .newPassword : .password)
                        }

                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(p.danger)
                        }

                        SATButton(title: mode.submitTitle, systemImage: "arrow.right.circle.fill", isLoading: working) {
                            onSubmit()
                        }
                        .disabled(working || !canSubmit)
                        .padding(.top, 4)
                    }
                    .padding(22)
                }
            }
            .navigationTitle(mode == .signup ? "Create account" : "Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
            }
        }
        .onChange(of: errorMessage) { _, message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    @ViewBuilder
    private func emailField<Content: View>(_ title: String, palette p: SATThemePalette, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(p.textMuted)
                .textCase(.uppercase)
                .tracking(0.6)
            content()
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                        .fill(p.surfaceMuted.opacity(0.5))
                        .overlay(
                            RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                                .stroke(p.border.opacity(0.4), lineWidth: 1)
                        )
                )
        }
    }
}

private struct EmailAuthModeToggle: View {
    @Binding var mode: AuthScreenMode
    let palette: SATThemePalette
    let isDark: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AuthScreenMode.allCases, id: \.self) { item in
                Button {
                    SATHaptics.selection()
                    withAnimation(SATMotion.springSnappy) { mode = item }
                } label: {
                    Text(item.title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(mode == item ? palette.primaryStrong : palette.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            Capsule()
                                .fill(mode == item ? (isDark ? palette.surface : Color.white) : Color.clear)
                                .shadow(color: mode == item ? palette.shadowSoft.opacity(0.25) : .clear, radius: 8, y: 2)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            Capsule()
                .fill(palette.surfaceMuted.opacity(isDark ? 0.5 : 0.65))
                .overlay(Capsule().stroke(palette.border.opacity(0.35), lineWidth: 1))
        )
    }
}
