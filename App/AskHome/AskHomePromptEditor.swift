import SwiftUI
import UIKit

/// iPadOS-15-safe multiline prompt editor.
///
/// SwiftUI `TextField` is single-line on this deployment target and the
/// multiline `axis` API is post-iOS-15. This small UITextView bridge gives the
/// command bar Dynamic Type wrapping without horizontal scrolling. Height is
/// bounded; longer input scrolls vertically inside the editor rather than
/// letting the floating bar grow without limit.
struct AskHomePromptEditor: UIViewRepresentable {
    @Binding var text: String
    var isEnabled: Bool
    var accessibilityLabel: String
    var accessibilityHint: String
    var onReturnKey: () -> Void

    func makeCoordinator() -> PromptEditorCoordinator {
        PromptEditorCoordinator(parent: self)
    }

    func makeUIView(context: Context) -> AskHomeIntrinsicTextView {
        let textView = AskHomeIntrinsicTextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = Theme.Colors.textPrimary.uiColor
        textView.tintColor = Theme.Colors.textPrimary.uiColor
        textView.textContainerInset = UIEdgeInsets(
            top: AskHomeBarMetrics.promptTextVerticalInset,
            left: Theme.Spacing.tileInternalPadding,
            bottom: AskHomeBarMetrics.promptTextVerticalInset,
            right: Theme.Spacing.tileInternalPadding
        )
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.widthTracksTextView = true
        textView.isScrollEnabled = false
        textView.returnKeyType = .go
        textView.keyboardType = .default
        textView.autocapitalizationType = .sentences
        textView.autocorrectionType = .default
        textView.smartQuotesType = .default
        textView.smartDashesType = .default
        textView.accessibilityLabel = accessibilityLabel
        textView.accessibilityHint = accessibilityHint
        textView.setContentCompressionResistancePriority(.required, for: .vertical)
        textView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return textView
    }

    func updateUIView(_ textView: AskHomeIntrinsicTextView, context: Context) {
        context.coordinator.parent = self
        if textView.text != text {
            let selectedRange = textView.selectedRange
            textView.text = text
            let clampedLocation = min(selectedRange.location, (text as NSString).length)
            textView.selectedRange = NSRange(location: clampedLocation, length: 0)
        }
        textView.isEditable = isEnabled
        textView.isSelectable = true
        textView.accessibilityLabel = accessibilityLabel
        textView.accessibilityHint = accessibilityHint
        textView.updateScrollingAndIntrinsicHeight()
    }

    final class PromptEditorCoordinator: NSObject, UITextViewDelegate {
        var parent: AskHomePromptEditor

        init(parent: AskHomePromptEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            if let intrinsicTextView = textView as? AskHomeIntrinsicTextView {
                intrinsicTextView.updateScrollingAndIntrinsicHeight()
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            // Ask HOMEos is intentionally a one-shot command entry rather
            // than a multiline chat composer. Return/Go submits; users can
            // still type long wrapping natural-language requests.
            if text == "\n" {
                parent.onReturnKey()
                return false
            }
            return true
        }
    }
}

final class AskHomeIntrinsicTextView: UITextView {
    private var lastReportedHeight: CGFloat = 0

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: boundedContentHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateScrollingAndIntrinsicHeight()
    }

    func updateScrollingAndIntrinsicHeight() {
        let shouldScroll = contentSize.height > AskHomeBarMetrics.promptMaximumHeight + 1
        if isScrollEnabled != shouldScroll {
            isScrollEnabled = shouldScroll
        }
        let height = boundedContentHeight
        if abs(height - lastReportedHeight) > 0.5 {
            lastReportedHeight = height
            invalidateIntrinsicContentSize()
        }
    }

    private var boundedContentHeight: CGFloat {
        let contentHeight = max(contentSize.height, AskHomeBarMetrics.inputMinimumHeight)
        return min(contentHeight, AskHomeBarMetrics.promptMaximumHeight).rounded(.up)
    }
}
