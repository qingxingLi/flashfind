import AppKit
import SwiftUI
import FlashFindCore

struct PlainSecureField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var accessibilityID: String?

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSecureTextField {
        let field = NSSecureTextField()
        field.stringValue = context.coordinator.text.wrappedValue
        field.placeholderString = placeholder.isEmpty ? nil : placeholder
        field.lineBreakMode = .byTruncatingTail
        field.focusRingType = .default
        if let accessibilityID { field.identifier = NSUserInterfaceItemIdentifier(accessibilityID) }
        field.delegate = context.coordinator
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.textChanged(_:)),
            name: NSControl.textDidChangeNotification, object: field)
        return field
    }

    func updateNSView(_ field: NSSecureTextField, context: Context) {
        context.coordinator.text = $text
        if SecureFieldEcho.shouldWrite(fieldValue: field.stringValue,
                                        boundValue: text,
                                        isEditing: field.currentEditor() != nil) {
            field.stringValue = text
        }
    }

    static func dismantleNSView(_ field: NSSecureTextField, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        @objc func textChanged(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
