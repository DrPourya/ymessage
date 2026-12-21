import SwiftUI
import UIKit
import YMCore

/// The keypad's number line: a caret and paste, without the system keyboard.
struct DialField: UIViewRepresentable {
    @Binding var entry: DialEntry
    let format: (String) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PasteField {
        let field = PasteField()
        field.inputView = UIView()
        field.inputAssistantItem.leadingBarButtonGroups = []
        field.inputAssistantItem.trailingBarButtonGroups = []
        field.font = .systemFont(ofSize: 40)
        field.textAlignment = .center
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 20
        field.semanticContentAttribute = .forceLeftToRight
        field.accessibilityIdentifier = "keypad.number"
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: PasteField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.isUpdating = true
        defer { context.coordinator.isUpdating = false }
        field.onPaste = { entry.insert($0) }
        field.text = format(entry.text)
        let offset = Self.offset(in: field.text ?? "", afterDialable: entry.cursor)
        if let position = field.position(from: field.beginningOfDocument, offset: offset) {
            field.selectedTextRange = field.textRange(from: position, to: position)
        }
    }

    /// The formatted text has spaces the entry does not; positions are counted over dialable characters.
    private static func offset(in shown: String, afterDialable count: Int) -> Int {
        var seen = 0, offset = 0
        for c in shown {
            if seen == count { break }
            offset += c.utf16.count
            if DialEntry.isDialable(c) { seen += 1 }
        }
        return offset
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: DialField
        var isUpdating = false

        init(_ parent: DialField) { self.parent = parent }

        func textFieldDidChangeSelection(_ field: UITextField) {
            guard !isUpdating, let range = field.selectedTextRange, let shown = field.text else { return }
            let end = field.offset(from: field.beginningOfDocument, to: range.end)
            let cursor = String(shown.utf16.prefix(end))?.filter(DialEntry.isDialable).count ?? parent.entry.text.count
            if cursor != parent.entry.cursor { parent.entry.moveCursor(to: cursor) }
        }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString: String) -> Bool { false }
    }

    final class PasteField: UITextField {
        var onPaste: (String) -> Void = { _ in }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)) { return UIPasteboard.general.hasStrings }
            if action == #selector(cut(_:)) { return false }
            return super.canPerformAction(action, withSender: sender)
        }

        override func paste(_ sender: Any?) {
            if let s = UIPasteboard.general.string { onPaste(s) }
        }
    }
}
