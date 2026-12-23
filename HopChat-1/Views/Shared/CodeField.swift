//
//  CodeField.swift
//  HopChat-1
//
//  The invisible text field behind the sign-in code's six boxes.
//

import SwiftUI
import UIKit

/// A UIKit field on purpose. When a suggestion above the keyboard is tapped,
/// SwiftUI's `TextField` tells iOS it took the text but drops it (seen on iOS
/// 27.2), so the "From Messages" code disappears. `UITextField` doesn't claim
/// it, and iOS types the code in itself.
///
/// It shows nothing: no digits and no cursor. Whoever uses it draws the code.
struct CodeField: UIViewRepresentable {

    /// Digits only, never longer than `length`.
    @Binding var code: String
    /// Set it to open or close the keyboard. It also follows the user's taps.
    @Binding var isFocused: Bool
    let length: Int
    /// What VoiceOver reads.
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = .numberPad
        field.textContentType = .oneTimeCode
        field.textColor = .clear
        field.tintColor = .clear
        field.accessibilityLabel = label
        field.delegate = context.coordinator
        field.addTarget(context.coordinator,
                        action: #selector(Coordinator.textChanged(_:)),
                        for: .editingChanged)
        return field
    }

    /// SwiftUI → UIKit: runs each time `code` or `isFocused` changes.
    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != code { field.text = code }
        if field.isFirstResponder != isFocused { context.coordinator.applyFocus(to: field) }
    }

    /// UIKit → SwiftUI: hears from the field and updates the bindings.
    final class Coordinator: NSObject, UITextFieldDelegate {

        var parent: CodeField

        init(_ parent: CodeField) { self.parent = parent }

        @objc func textChanged(_ field: UITextField) {
            let digits = String((field.text ?? "").filter(\.isNumber).prefix(parent.length))
            if field.text != digits { field.text = digits }
            if parent.code != digits { parent.code = digits }
        }

        /// A second way to notice new text: `editingChanged` is reported to
        /// stay silent for some autofilled codes, but the cursor always moves.
        func textFieldDidChangeSelection(_ field: UITextField) {
            textChanged(field)
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            if parent.isFocused { parent.isFocused = false }
        }

        func applyFocus(to field: UITextField) {
            // On the next turn: SwiftUI is still in the middle of an update
            // here, and the field may not be on screen yet.
            DispatchQueue.main.async {
                if self.parent.isFocused {
                    field.becomeFirstResponder()
                } else {
                    field.resignFirstResponder()
                }
            }
        }
    }
}
