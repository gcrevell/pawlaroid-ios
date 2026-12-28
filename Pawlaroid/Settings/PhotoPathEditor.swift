import SatelliteNebula
import SwiftUI

/// Wraps a `UITextView` because coloring the text of a SwiftUI `TextEditor` clears its undo history.
@MainActor @Observable
final class PhotoPathEditor: NSObject, UITextViewDelegate, UITextPasteDelegate {
    private(set) var path: PhotoPath
    private let original: PhotoPath
    @ObservationIgnored let textView = UITextView()

    init(_ text: String) {
        original = PhotoPath(text)
        path = original
        super.init()
        textView.font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular))
        textView.adjustsFontForContentSizeCategory = true
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.spellCheckingType = .no
        textView.smartDashesType = .no
        textView.smartQuotesType = .no
        textView.smartInsertDeleteType = .no
        textView.backgroundColor = nil
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.text = text
        textView.selectedRange = NSRange(location: text.utf16.count, length: 0)
        textView.delegate = self
        textView.pasteDelegate = self
        colorVariables()
    }

    func isChanged(from saved: String?) -> Bool {
        path != original && path.text != saved
    }

    func add(_ variable: PhotoPath.Variable) {
        textView.insertText(variable.value)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        !text.contains(where: \.isNewline)
    }

    func textPasteConfigurationSupporting(
        _ supporting: any UITextPasteConfigurationSupporting, combineItemAttributedStrings strings: [NSAttributedString], for range: UITextRange
    ) -> NSAttributedString {
        NSAttributedString(string: strings.map(\.string).joined().filter { !$0.isNewline }, attributes: textView.typingAttributes)
    }

    func textViewDidChange(_ textView: UITextView) {
        path = PhotoPath(textView.text)
        if textView.markedTextRange == nil { colorVariables() }
    }

    private func colorVariables() {
        var start = 0
        for part in path.parts {
            let range = NSRange(location: start, length: part.text.utf16.count)
            textView.textStorage.addAttribute(.foregroundColor, value: part.variable == nil ? UIColor.label : UIColor(.accentPrimary), range: range)
            start = range.upperBound
        }
    }
}

struct PhotoPathField: UIViewRepresentable {
    let editor: PhotoPathEditor

    func makeUIView(context: Context) -> UITextView { editor.textView }

    func updateUIView(_ textView: UITextView, context: Context) {
        textView.isEditable = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .infinity)).height)
    }
}
