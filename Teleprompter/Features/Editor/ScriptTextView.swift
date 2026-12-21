import SwiftUI
import UIKit

/// A UITextView-backed editor. UIKit's text view handles very long scripts,
/// pasting and undo better than SwiftUI's `TextEditor`, and it lets the
/// editor update the binding without resetting the cursor.
struct ScriptTextView: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onEditingChanged: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 19))
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = .label
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 16, bottom: 32, right: 16)
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.autocapitalizationType = .sentences
        textView.smartDashesType = .yes
        textView.smartQuotesType = .yes
        textView.layoutManager.allowsNonContiguousLayout = true
        textView.text = text
        textView.accessibilityLabel = "Script text"

        let placeholderLabel = UILabel()
        placeholderLabel.text = placeholder
        placeholderLabel.font = textView.font
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.numberOfLines = 0
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.isHidden = !text.isEmpty
        placeholderLabel.isAccessibilityElement = false
        textView.addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 12),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.frameLayoutGuide.leadingAnchor, constant: 21),
            placeholderLabel.trailingAnchor.constraint(equalTo: textView.frameLayoutGuide.trailingAnchor, constant: -21),
        ])
        context.coordinator.placeholderLabel = placeholderLabel

        let toolbar = UIToolbar()
        toolbar.sizeToFit()
        toolbar.items = [
            UIBarButtonItem(systemItem: .flexibleSpace),
            UIBarButtonItem(title: "Done", style: .done, target: textView, action: #selector(UIResponder.resignFirstResponder)),
        ]
        textView.inputAccessoryView = toolbar
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        // Only push text into the view when it changed elsewhere (e.g. a
        // paste-replace action), so typing never moves the cursor.
        if textView.text != text {
            textView.text = text
        }
        context.coordinator.placeholderLabel?.isHidden = !text.isEmpty
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ScriptTextView
        weak var placeholderLabel: UILabel?

        init(parent: ScriptTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            let newText = textView.text ?? ""
            placeholderLabel?.isHidden = !newText.isEmpty
            if parent.text != newText {
                parent.text = newText
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onEditingChanged(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onEditingChanged(false)
        }
    }
}
