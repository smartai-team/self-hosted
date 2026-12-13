import SwiftUI
import UIKit

enum SATDocumentLimits {
    /// Keep in sync with `WORKSPACE_CUSTOM_OPERATING_INSTRUCTIONS_MAX_CHARS` in multi-tenant-mclite.
    static let customOperatingInstructionsMax = 16_000
}

struct SATDocumentEditorConfiguration: Equatable {
    var title: String
    var pathLabel: String?
    var intro: String?
    var placeholder: String = ""
    var maxCharacters: Int?
    var monospace: Bool = true
    var supportsMarkdownPreview: Bool = false
    var readOnly: Bool = false
    var lastUpdated: String?
    var managedNote: String?
}

enum SATDocumentEditorPane: String, CaseIterable, Identifiable {
    case edit
    case preview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edit: "Edit"
        case .preview: "Preview"
        }
    }

    var systemImage: String {
        switch self {
        case .edit: "pencil"
        case .preview: "eye"
        }
    }
}

/// Full-screen scrollable text surface for markdown, playbooks, and workspace files.
struct SATDocumentEditorView: View {
    @Environment(\.satTheme) private var theme

    let config: SATDocumentEditorConfiguration
    @Binding var text: String
    @Binding var pane: SATDocumentEditorPane

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            if let intro = config.intro, !intro.isEmpty {
                Text(intro)
                    .font(.satCaption)
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let managedNote = config.managedNote, !managedNote.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.primaryStrong)
                    Text(managedNote)
                        .font(.satCaption)
                        .foregroundStyle(p.textMuted)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(p.surfaceMuted.opacity(0.55))
                )
            }

            if config.supportsMarkdownPreview, !config.readOnly {
                SATSegmentedControl(
                    options: [
                        SATSegmentOption(SATDocumentEditorPane.edit, title: "Edit", systemImage: "pencil"),
                        SATSegmentOption(SATDocumentEditorPane.preview, title: "Preview", systemImage: "eye"),
                    ],
                    selection: $pane
                )
            }

            editorBody
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            footer
        }
    }

    @ViewBuilder
    private var editorBody: some View {
        let p = theme.palette
        let showPreview = config.readOnly || (config.supportsMarkdownPreview && pane == .preview)

        if showPreview {
            ScrollView {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(config.placeholder.isEmpty ? "Nothing to preview yet." : config.placeholder)
                        .font(.satSubheadline)
                        .foregroundStyle(p.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else if config.supportsMarkdownPreview {
                    SATChatMarkdownText(markdown: text, style: .assistant)
                        .padding(16)
                } else {
                    Text(text)
                        .font(config.monospace ? .system(.body, design: .monospaced) : .satBody)
                        .foregroundStyle(p.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(p.surface.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(p.border.opacity(0.35), lineWidth: 1)
            )
        } else {
            SATScrollableTextEditor(
                text: $text,
                placeholder: config.placeholder,
                monospace: config.monospace,
                isEditable: !config.readOnly
            )
            .background(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .fill(p.surface.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: SATRadius.card, style: .continuous)
                    .stroke(p.border.opacity(0.35), lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private var footer: some View {
        let p = theme.palette
        HStack(alignment: .firstTextBaseline) {
            if let max = config.maxCharacters {
                let over = text.count > max
                Text("\(text.count.formatted()) / \(max.formatted()) characters")
                    .font(.satCaption2)
                    .foregroundStyle(over ? p.danger : p.textMuted)
            } else if !text.isEmpty {
                Text("\(text.count.formatted()) characters")
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
            }

            Spacer(minLength: 8)

            if let lastUpdated = config.lastUpdated, !lastUpdated.isEmpty {
                Text("Updated \(lastUpdated)")
                    .font(.satCaption2)
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
        }
    }
}

/// Navigation wrapper with save/discard affordances for document editing flows.
struct SATDocumentEditorSheet: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let config: SATDocumentEditorConfiguration
    @Binding var text: String
    let baseline: String
    var isSaving: Bool = false
    var saveError: String?
    var saveSuccess: String?
    var onSave: () -> Void

    @State private var pane: SATDocumentEditorPane = .edit
    @State private var showDiscardConfirm = false

    private var isDirty: Bool { text != baseline }
    private var isOverLimit: Bool {
        guard let max = config.maxCharacters else { return false }
        return text.count > max
    }
    private var canSave: Bool {
        !config.readOnly && isDirty && !isOverLimit && !isSaving
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SATBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerCard

                        if let saveSuccess, !saveSuccess.isEmpty {
                            statusBanner(saveSuccess, tone: .success)
                        }
                        if let saveError, !saveError.isEmpty {
                            statusBanner(saveError, tone: .danger)
                        }

                        SATDocumentEditorView(
                            config: config,
                            text: $text,
                            pane: $pane
                        )
                        .frame(minHeight: 360)

                        if !config.readOnly {
                            SATButton(
                                title: isSaving ? "Saving…" : "Save",
                                systemImage: "square.and.arrow.down",
                                isLoading: isSaving,
                                disabled: !canSave
                            ) {
                                onSave()
                            }
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(config.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { attemptDismiss() }
                }
                if !config.readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { onSave() }
                            .disabled(!canSave)
                    }
                }
            }
            .confirmationDialog(
                "Discard changes?",
                isPresented: $showDiscardConfirm,
                titleVisibility: .visible
            ) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your edits have not been saved.")
            }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isDirty && !config.readOnly)
    }

    private var headerCard: some View {
        let p = theme.palette
        return SATCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(config.title)
                    .font(.satHeadline)
                    .foregroundStyle(p.text)
                if let pathLabel = config.pathLabel, !pathLabel.isEmpty {
                    Text(pathLabel)
                        .font(.satCaption.monospaced())
                        .foregroundStyle(p.textMuted)
                }
            }
        }
    }

    private enum BannerTone {
        case success
        case danger
    }

    private func statusBanner(_ message: String, tone: BannerTone) -> some View {
        let p = theme.palette
        let color = tone == .success ? p.success : p.danger
        return Text(message)
            .font(.satCaption.weight(.semibold))
            .foregroundStyle(color)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(color.opacity(0.12))
            )
    }

    private func attemptDismiss() {
        if isDirty, !config.readOnly {
            showDiscardConfirm = true
        } else {
            dismiss()
        }
    }
}

private struct SATScrollableTextEditor: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var monospace: Bool
    var isEditable: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> SATScrollableTextEditorContainer {
        let container = SATScrollableTextEditorContainer()
        let textView = container.textView
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isScrollEnabled = true
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 14, bottom: 16, right: 14)
        textView.textContainer.lineFragmentPadding = 0
        textView.autocapitalizationType = .sentences
        textView.autocorrectionType = .yes
        textView.keyboardDismissMode = .interactive
        textView.adjustsFontForContentSizeCategory = true
        textView.inputAccessoryView = container.keyboardToolbar
        container.placeholderLabel.numberOfLines = 0
        container.placeholderLabel.font = textView.font
        return container
    }

    func updateUIView(_ uiView: SATScrollableTextEditorContainer, context: Context) {
        context.coordinator.parent = self
        let textView = uiView.textView
        let font: UIFont = if monospace {
            UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        } else {
            UIFont.preferredFont(forTextStyle: .body)
        }
        textView.font = font
        uiView.placeholderLabel.font = font
        textView.textColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.92) : UIColor.black.withAlphaComponent(0.88)
        }
        textView.isEditable = isEditable
        textView.isSelectable = true
        if textView.text != text {
            textView.text = text
        }
        uiView.placeholderLabel.text = placeholder
        uiView.placeholderLabel.isHidden = !text.isEmpty || textView.isFirstResponder
        uiView.placeholderLabel.textColor = .placeholderText
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SATScrollableTextEditor

        init(parent: SATScrollableTextEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            if let container = textView.superview as? SATScrollableTextEditorContainer {
                container.placeholderLabel.isHidden = !textView.text.isEmpty
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if let container = textView.superview as? SATScrollableTextEditorContainer {
                container.placeholderLabel.isHidden = true
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if let container = textView.superview as? SATScrollableTextEditorContainer {
                container.placeholderLabel.isHidden = !textView.text.isEmpty
            }
        }
    }
}

private final class SATScrollableTextEditorContainer: UIView {
    let textView = UITextView()
    let placeholderLabel = UILabel()
    lazy var keyboardToolbar: UIToolbar = {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        toolbar.sizeToFit()
        let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let done = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(dismissKeyboard)
        )
        toolbar.items = [flex, done]
        return toolbar
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        addSubview(textView)
        addSubview(placeholderLabel)
        textView.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 16),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 14),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: textView.trailingAnchor, constant: -14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func dismissKeyboard() {
        textView.resignFirstResponder()
    }
}
