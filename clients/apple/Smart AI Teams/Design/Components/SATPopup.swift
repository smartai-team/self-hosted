import SwiftUI

// MARK: - Tokens

enum SATPopupStyle {
    /// Generic branded container for custom content (graphics, previews, tool panels).
    case card
    /// Title, message, and stacked actions — replaces `alert` / action sheets.
    case alert
    /// Title, field, and confirm/cancel — replaces prompt-style dialogs.
    case input
    /// Select list anchored to a field — replaces `Menu` / `Picker(.menu)`.
    case menu
}

// MARK: - Menu model

struct SATPopupMenuItem: Identifiable, Equatable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var colorHex: String? = nil
    var systemImage: String? = nil
    var isDestructive: Bool = false
    var agent: AgentSummary? = nil
}

/// One-shot action row (toolbar ⋯ menus) — not a persistent selection.
struct SATPopupActionItem: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var isDestructive: Bool = false
    let action: () -> Void
}

// MARK: - Alert actions

struct SATPopupAlertAction: Identifiable {
    enum Role { case `default`, cancel, destructive }

    let id = UUID()
    let title: String
    let role: Role
    let handler: () -> Void
}

// MARK: - Anchor tracking

private struct SATPopupAnchorKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0, next.height > 0 { value = next }
    }
}

extension View {
    func satPopupAnchor(_ anchor: Binding<CGRect>) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(key: SATPopupAnchorKey.self, value: geo.frame(in: .global))
            }
        )
        .onPreferenceChange(SATPopupAnchorKey.self) { anchor.wrappedValue = $0 }
    }
}

// MARK: - Panel shell

struct SATPopupPanel<Content: View>: View {
    @Environment(\.satTheme) private var theme
    let style: SATPopupStyle
    var maxWidth: CGFloat = 340
    @ViewBuilder var content: () -> Content

    var body: some View {
        let p = theme.palette
        content()
            .frame(maxWidth: maxWidth)
            .background(
                RoundedRectangle(cornerRadius: SATRadius.popup, style: .continuous)
                    .fill(p.surface.opacity(0.98))
                    .shadow(color: p.shadowSoft.opacity(0.9), radius: 22, y: 12)
            )
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.popup, style: .continuous)
                    .stroke(
                        style == .alert
                            ? p.danger.opacity(0.12)
                            : p.border.opacity(0.55),
                        lineWidth: 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: SATRadius.popup, style: .continuous))
    }
}

// MARK: - Full-screen host (anchored or centered)

struct SATPopupHost<Content: View>: View {
    @Environment(\.satTheme) private var theme
    @Binding var isPresented: Bool
    var anchor: CGRect = .zero
    var centersWhenNoAnchor: Bool = false
    @ViewBuilder var content: () -> Content

    @State private var revealed = false

    var body: some View {
        GeometryReader { root in
            ZStack(alignment: .topLeading) {
                theme.palette.text.opacity(revealed ? 0.28 : 0)
                    .ignoresSafeArea()
                    .onTapGesture { dismiss() }

                content()
                    .satPopupPosition(
                        anchor: anchor,
                        rootSize: root.size,
                        centersWhenNoAnchor: centersWhenNoAnchor
                    )
                    .scaleEffect(revealed ? 1 : 0.96)
                    .opacity(revealed ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(SATMotion.popupSpring) { revealed = true }
        }
    }

    private func dismiss() {
        SATHaptics.light()
        withAnimation(SATMotion.popupFade) { revealed = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            isPresented = false
        }
    }
}

// MARK: - Fade overlay presenter (replaces sheet-style fullScreenCover)

private struct SATFadePopupPresenter<PopupContent: View>: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var anchor: CGRect
    var centersWhenNoAnchor: Bool
    @ViewBuilder var popupContent: () -> PopupContent

    @Environment(\.satTheme) private var theme
    @Environment(AppSession.self) private var session

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        let coordinator = context.coordinator

        if isPresented {
            guard coordinator.hostingController == nil else { return }

            let host = UIHostingController(
                rootView: SATPopupHost(
                    isPresented: $isPresented,
                    anchor: anchor,
                    centersWhenNoAnchor: centersWhenNoAnchor,
                    content: popupContent
                )
                .satModalEnvironments(session: session, theme: theme)
            )
            host.view.backgroundColor = .clear
            host.modalPresentationStyle = .overFullScreen
            host.modalTransitionStyle = .crossDissolve
            coordinator.hostingController = host

            // Present in the originating window, including while the App Lock
            // window owns keyboard focus above it. Protected content stays below it.
            let root = uiViewController.view.window?.rootViewController ?? uiViewController
            let presenter = Self.topViewController(base: root) ?? uiViewController
            presenter.present(host, animated: true)
        } else if let host = coordinator.hostingController {
            host.dismiss(animated: true) {
                coordinator.hostingController = nil
            }
        }
    }

    private static func topViewController(base: UIViewController?) -> UIViewController? {
        let root = base
        guard let root else { return nil }
        if let presented = root.presentedViewController {
            return topViewController(base: presented)
        }
        if let nav = root as? UINavigationController {
            return topViewController(base: nav.visibleViewController) ?? nav
        }
        if let tab = root as? UITabBarController {
            return topViewController(base: tab.selectedViewController) ?? tab
        }
        return root
    }

    final class Coordinator {
        deinit {}
        var hostingController: UIViewController?
    }
}

private extension View {
    func satFadePopup<Content: View>(
        isPresented: Binding<Bool>,
        anchor: CGRect = .zero,
        centersWhenNoAnchor: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        background {
            SATFadePopupPresenter(
                isPresented: isPresented,
                anchor: anchor,
                centersWhenNoAnchor: centersWhenNoAnchor,
                popupContent: content
            )
            .frame(width: 0, height: 0)
        }
    }
}

private extension View {
    func satPopupPosition(anchor: CGRect, rootSize: CGSize, centersWhenNoAnchor: Bool) -> some View {
        modifier(SATPopupPositionModifier(anchor: anchor, rootSize: rootSize, centersWhenNoAnchor: centersWhenNoAnchor))
    }
}

private struct SATPopupPositionModifier: ViewModifier {
    let anchor: CGRect
    let rootSize: CGSize
    let centersWhenNoAnchor: Bool
    @State private var panelSize: CGSize = .zero

    func body(content: Content) -> some View {
        let hasAnchor = anchor.width > 1 && anchor.height > 1
        let x: CGFloat = {
            if centersWhenNoAnchor || !hasAnchor { return rootSize.width / 2 }
            let raw = anchor.midX
            let half = panelSize.width / 2
            return min(max(raw, half + 12), rootSize.width - half - 12)
        }()
        let y: CGFloat = {
            if centersWhenNoAnchor || !hasAnchor { return rootSize.height * 0.38 }
            let below = anchor.maxY + 10 + panelSize.height / 2
            let above = anchor.minY - 10 - panelSize.height / 2
            if below + panelSize.height / 2 <= rootSize.height - 12 { return below }
            return max(panelSize.height / 2 + 12, above)
        }()

        content
            .background(
                GeometryReader { geo in
                    Color.clear.onAppear { panelSize = geo.size }
                        .onChange(of: geo.size) { _, s in panelSize = s }
                }
            )
            .position(x: x, y: y)
    }
}

// MARK: - Menu content

struct SATPopupMenuContent: View {
    @Environment(\.satTheme) private var theme
    let items: [SATPopupMenuItem]
    @Binding var selection: String
    var searchable: Bool = false
    var searchPlaceholder: String = "Search…"
    var onSelect: (() -> Void)?

    @State private var query = ""

    private var filtered: [SATPopupMenuItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard searchable, !q.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(q)
                || ($0.subtitle?.lowercased().contains(q) ?? false)
                || $0.id.lowercased().contains(q)
        }
    }

    var body: some View {
        let p = theme.palette
        SATPopupPanel(style: .menu, maxWidth: 320) {
            VStack(alignment: .leading, spacing: 0) {
                if searchable {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(p.textMuted)
                        TextField(searchPlaceholder, text: $query)
                            .font(.satSubheadline)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    Divider().opacity(0.35)
                }

                ScrollView {
                    LazyVStack(spacing: 4) {
                        if filtered.isEmpty {
                            Text("No matches")
                                .font(.satFootnote)
                                .foregroundStyle(p.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                        } else {
                            ForEach(filtered) { item in
                                menuRow(item)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: min(360, CGFloat(max(filtered.count, 1)) * 48 + (searchable ? 0 : 8)))
            }
        }
    }

    @ViewBuilder
    private func menuRow(_ item: SATPopupMenuItem) -> some View {
        let p = theme.palette
        let selected = selection == item.id
        Button {
            SATHaptics.selection()
            selection = item.id
            onSelect?()
        } label: {
            HStack(spacing: 10) {
                if let agent = item.agent {
                    SATAgentAvatar(agent: agent, size: .small)
                } else if let hex = item.colorHex {
                    SATPopupProjectDot(color: hex)
                } else if let icon = item.systemImage {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(item.isDestructive ? p.danger : p.primaryStrong)
                        .frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(item.isDestructive ? p.danger : p.text)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(p.primary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? p.primarySoft.opacity(0.72) : Color.clear)
            )
        }
        .buttonStyle(SATPressStyle())
    }
}

// MARK: - Action menu content

struct SATPopupActionMenuContent: View {
    @Environment(\.satTheme) private var theme
    let items: [SATPopupActionItem]
    var onDismiss: () -> Void

    var body: some View {
        SATPopupPanel(style: .menu, maxWidth: 280) {
            VStack(spacing: 4) {
                ForEach(items) { item in
                    actionRow(item)
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private func actionRow(_ item: SATPopupActionItem) -> some View {
        let p = theme.palette
        Button {
            SATHaptics.selection()
            onDismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                item.action()
            }
        } label: {
            HStack(spacing: 10) {
                if let icon = item.systemImage {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(item.isDestructive ? p.danger : p.primaryStrong)
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.satSubheadline.weight(.semibold))
                        .foregroundStyle(item.isDestructive ? p.danger : p.text)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.clear)
            )
        }
        .buttonStyle(SATPressStyle())
    }
}

// MARK: - Toolbar icon → action menu

struct SATPopupIconMenu<Label: View>: View {
    var accessibilityLabel: String
    let items: [SATPopupActionItem]
    @ViewBuilder var label: () -> Label

    @State private var isOpen = false
    @State private var anchor: CGRect = .zero

    var body: some View {
        Button {
            SATHaptics.light()
            isOpen = true
        } label: {
            label()
        }
        .buttonStyle(SATPressStyle())
        .satPopupAnchor($anchor)
        .accessibilityLabel(accessibilityLabel)
        .satFadePopup(isPresented: $isOpen, anchor: anchor) {
            SATPopupActionMenuContent(items: items) {
                isOpen = false
            }
        }
    }
}

struct SATPopupProjectDot: View {
    let color: String?
    var body: some View {
        Circle()
            .fill(Color(hex: SATProjectColors.normalizedHex(color)))
            .frame(width: 10, height: 10)
    }
}

// MARK: - Alert content

struct SATPopupAlertContent: View {
    @Environment(\.satTheme) private var theme
    let title: String
    let message: String?
    let actions: [SATPopupAlertAction]

    var body: some View {
        let p = theme.palette
        SATPopupPanel(style: .alert, maxWidth: 300) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
                if let message, !message.isEmpty {
                    Text(message)
                        .font(.satSubheadline)
                        .foregroundStyle(p.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 8) {
                    ForEach(actions) { action in
                        alertButton(action)
                    }
                }
            }
            .padding(18)
        }
    }

    @ViewBuilder
    private func alertButton(_ action: SATPopupAlertAction) -> some View {
        switch action.role {
        case .cancel:
            SATButton(title: action.title, kind: .ghost, action: action.handler)
        case .destructive:
            Button(action: action.handler) {
                Text(action.title)
                    .font(.satBody.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(theme.palette.danger)
            }
            .buttonStyle(SATPressStyle())
        case .default:
            SATButton(title: action.title, kind: .primary, action: action.handler)
        }
    }
}

// MARK: - Input content

struct SATPopupInputContent: View {
    @Environment(\.satTheme) private var theme
    let title: String
    let message: String?
    let placeholder: String
    @Binding var text: String
    let confirmTitle: String
    var isConfirmEnabled: (String) -> Bool = { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @FocusState private var focused: Bool

    private var canConfirm: Bool { isConfirmEnabled(text) }

    var body: some View {
        let p = theme.palette
        SATPopupPanel(style: .input, maxWidth: 320) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
                if let message, !message.isEmpty {
                    Text(message)
                        .font(.satFootnote)
                        .foregroundStyle(p.textMuted)
                }
                TextField(placeholder, text: $text)
                    .font(.satSubheadline)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                            .fill(p.surfaceMuted.opacity(0.55))
                    )
                    .focused($focused)
                HStack(spacing: 10) {
                    SATButton(title: "Cancel", kind: .ghost, action: onCancel)
                    SATButton(title: confirmTitle, kind: .primary, action: onConfirm)
                        .disabled(!canConfirm)
                }
            }
            .padding(18)
        }
        .onAppear { focused = true }
    }
}

// MARK: - Card wrapper

struct SATPopupCardContent<Content: View>: View {
    var maxWidth: CGFloat = 360
    @ViewBuilder var content: () -> Content

    var body: some View {
        SATPopupPanel(style: .card, maxWidth: maxWidth) {
            content()
                .padding(18)
        }
    }
}

// MARK: - Select field (menu trigger + popup)

struct SATPopupSelectField: View {
    @Environment(\.satTheme) private var theme

    var label: String? = nil
    var placeholder: String
    var items: [SATPopupMenuItem]
    @Binding var selection: String
    var searchable: Bool = false
    var searchPlaceholder: String = "Search…"

    @State private var isOpen = false
    @State private var anchor: CGRect = .zero

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 6) {
            if let label {
                Text(label)
                    .font(.satSubheadline)
                    .foregroundStyle(p.textMuted)
            }
            Button {
                SATHaptics.light()
                withAnimation(SATMotion.springSnappy) { isOpen = true }
            } label: {
                HStack(spacing: 10) {
                    if let row = selectedItem {
                        if let agent = row.agent {
                            SATAgentAvatar(agent: agent, size: .small)
                        } else if let hex = row.colorHex {
                            SATPopupProjectDot(color: hex)
                        }
                        Text(row.title)
                            .font(.satSubheadline.weight(.semibold))
                            .foregroundStyle(p.text)
                    } else {
                        Text(placeholder)
                            .font(.satSubheadline)
                            .foregroundStyle(p.textMuted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(p.textMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                        .fill(p.surfaceMuted.opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: SATRadius.control, style: .continuous)
                                .stroke(isOpen ? p.primary.opacity(0.45) : p.border.opacity(0.35), lineWidth: isOpen ? 2 : 1)
                        )
                )
            }
            .buttonStyle(SATPressStyle())
            .satPopupAnchor($anchor)
        }
        .satFadePopup(isPresented: $isOpen, anchor: anchor) {
            SATPopupMenuContent(
                items: items,
                selection: $selection,
                searchable: searchable,
                searchPlaceholder: searchPlaceholder,
                onSelect: { isOpen = false }
            )
        }
    }

    private var selectedItem: SATPopupMenuItem? {
        items.first { $0.id == selection }
    }
}

// MARK: - Compact menu trigger (toolbar / filter chips)

struct SATPopupMenuButton: View {
    @Environment(\.satTheme) private var theme
    let title: String
    var systemImage: String? = nil
    let items: [SATPopupMenuItem]
    @Binding var selection: String

    @State private var isOpen = false
    @State private var anchor: CGRect = .zero

    var body: some View {
        let p = theme.palette
        Button {
            SATHaptics.light()
            isOpen = true
        } label: {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
                    .font(.satCaption.weight(.semibold))
            }
            .foregroundStyle(p.primaryStrong)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(p.primarySoft.opacity(0.55)))
        }
        .buttonStyle(SATPressStyle())
        .satPopupAnchor($anchor)
        .satFadePopup(isPresented: $isOpen, anchor: anchor) {
            SATPopupMenuContent(
                items: items,
                selection: $selection,
                onSelect: { isOpen = false }
            )
        }
    }
}

// MARK: - Presenters for alert / input / card

extension View {
    func satPopupAlert(
        isPresented: Binding<Bool>,
        title: String,
        message: String? = nil,
        actions: [SATPopupAlertAction]
    ) -> some View {
        satFadePopup(isPresented: isPresented, centersWhenNoAnchor: true) {
            SATPopupAlertContent(
                title: title,
                message: message,
                actions: actions.map { action in
                    SATPopupAlertAction(title: action.title, role: action.role) {
                        isPresented.wrappedValue = false
                        action.handler()
                    }
                }
            )
        }
    }

    func satPopupInput(
        isPresented: Binding<Bool>,
        title: String,
        message: String? = nil,
        placeholder: String,
        text: Binding<String>,
        confirmTitle: String = "Save",
        isConfirmEnabled: @escaping (String) -> Bool = { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
        onConfirm: @escaping () -> Void
    ) -> some View {
        satFadePopup(isPresented: isPresented, centersWhenNoAnchor: true) {
            SATPopupInputContent(
                title: title,
                message: message,
                placeholder: placeholder,
                text: text,
                confirmTitle: confirmTitle,
                isConfirmEnabled: isConfirmEnabled,
                onConfirm: {
                    onConfirm()
                    isPresented.wrappedValue = false
                },
                onCancel: { isPresented.wrappedValue = false }
            )
        }
    }

    func satPopupCard<Content: View>(
        isPresented: Binding<Bool>,
        maxWidth: CGFloat = 360,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        satFadePopup(isPresented: isPresented, centersWhenNoAnchor: true) {
            SATPopupCardContent(maxWidth: maxWidth, content: content)
        }
    }
}
