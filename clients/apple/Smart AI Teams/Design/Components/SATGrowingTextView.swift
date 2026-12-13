import SwiftUI
import UIKit

struct SATGrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var caretLocation: Int
    @Binding var isFocused: Bool

    var placeholder: String
    var minHeight: CGFloat = 38
    var maxHeight: CGFloat = 120
    var onTextChange: ((String, Int) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> SATGrowingTextContainer {
        let container = SATGrowingTextContainer(minHeight: minHeight)
        let textView = container.textView
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        textView.textContainer.lineFragmentPadding = 0
        textView.isScrollEnabled = false
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.delegate = context.coordinator
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.required, for: .vertical)
        textView.accessibilityLabel = placeholder
        container.placeholderLabel.text = placeholder
        container.placeholderLabel.font = textView.font
        container.placeholderLabel.textColor = .placeholderText
        container.placeholderLabel.numberOfLines = 0
        container.setContentHuggingPriority(.required, for: .vertical)
        container.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        return container
    }

    func updateUIView(_ uiView: SATGrowingTextContainer, context: Context) {
        context.coordinator.parent = self
        context.coordinator.isApplyingSwiftUIUpdate = true
        defer { context.coordinator.isApplyingSwiftUIUpdate = false }
        let textView = uiView.textView

        let appliedExternalTextChange = textView.text != text
        if appliedExternalTextChange {
            textView.text = text
        }

        uiView.placeholderLabel.text = placeholder
        uiView.placeholderLabel.isHidden = !text.isEmpty || isFocused

        let safeCaret = min(max(0, caretLocation), (textView.text as NSString).length)
        let selectedRange = textView.selectedRange
        if appliedExternalTextChange || selectedRange.length == 0 {
            if selectedRange.location != safeCaret || selectedRange.length != 0 {
                textView.selectedRange = NSRange(location: safeCaret, length: 0)
            }
        }

        if isFocused, !textView.isFirstResponder {
            textView.becomeFirstResponder()
        } else if !isFocused, textView.isFirstResponder {
            textView.resignFirstResponder()
        }

        context.coordinator.updateHeight(for: uiView, width: uiView.bounds.width)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SATGrowingTextContainer, context: Context) -> CGSize? {
        let width = proposal.width ?? 280
        let height = context.coordinator.measuredHeight(for: uiView, width: width)
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SATGrowingTextView
        var isApplyingSwiftUIUpdate = false

        init(parent: SATGrowingTextView) {
            self.parent = parent
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !isApplyingSwiftUIUpdate, !parent.isFocused {
                parent.isFocused = true
            }
            if let container = textView.superview as? SATGrowingTextContainer {
                container.placeholderLabel.isHidden = true
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if !isApplyingSwiftUIUpdate, parent.isFocused {
                parent.isFocused = false
            }
            if let container = textView.superview as? SATGrowingTextContainer {
                container.placeholderLabel.isHidden = !textView.text.isEmpty
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingSwiftUIUpdate else { return }
            parent.text = textView.text
            parent.caretLocation = textView.selectedRange.location
            if let container = textView.superview as? SATGrowingTextContainer {
                container.placeholderLabel.isHidden = !textView.text.isEmpty
            }
            parent.onTextChange?(textView.text, textView.selectedRange.location)
            updateHeight(for: textView.superview as? SATGrowingTextContainer, width: textView.bounds.width)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingSwiftUIUpdate else { return }
            parent.caretLocation = textView.selectedRange.location
            parent.onTextChange?(textView.text, textView.selectedRange.location)
        }

        func measuredHeight(for container: SATGrowingTextContainer, width: CGFloat) -> CGFloat {
            let layoutWidth = max(width, 1)
            let fitting = container.textView.sizeThatFits(
                CGSize(width: layoutWidth, height: .greatestFiniteMagnitude)
            ).height
            return min(max(fitting, parent.minHeight), parent.maxHeight)
        }

        func updateHeight(for container: SATGrowingTextContainer?, width: CGFloat) {
            guard let container else { return }
            let clamped = measuredHeight(for: container, width: width)
            container.textView.isScrollEnabled = clamped >= parent.maxHeight - 0.5
            if abs(container.preferredHeight - clamped) > 0.5 {
                container.preferredHeight = clamped
                container.invalidateIntrinsicContentSize()
            }
        }
    }
}

final class SATGrowingTextContainer: UIView {
    let textView = UITextView()
    let placeholderLabel = UILabel()
    var preferredHeight: CGFloat

    init(minHeight: CGFloat) {
        preferredHeight = minHeight
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(placeholderLabel)
        addSubview(textView)
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 8),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 4),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: textView.trailingAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: preferredHeight)
    }
}
