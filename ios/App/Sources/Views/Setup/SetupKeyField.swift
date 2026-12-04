// The key step's hidden text field: Android's transparent EditText over HexBoxes (OnboardingScreen.enterIdentity). The
// boxes are its face; the field itself draws nothing, no placeholder either (Android's hint is transparent), and its
// hint is its spoken label.
//
// iPhone only: each keystroke is judged before it lands (SetupFlow.edit). A typed character that would spoil a key
// being typed is refused, so the boxes always show what was typed; Android lets it in and draws the boxes empty until
// the text is a key again, and behind boxes that drew nothing the iPhone's field gave no sign of the typing, so a rider
// who typed a wrong letter couldn't see or fix it (the owner's hardware test, Dec 4). A UIKit field, because SwiftUI's
// TextField reports changes once per update: two quick keys could arrive as one change, which reads as a paste.

import SwiftUI
import UIKit
import VoltKit

struct SetupKeyField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    /// The last keystroke was a refused character that isn't hex: "Only 0–9 and A–F." and the refusal colour.
    @Binding var hexRefused: Bool
    let label: String
    let value: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.autocapitalizationType = .allCharacters
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.keyboardType = .asciiCapable
        field.textColor = .clear
        field.tintColor = .clear
        field.borderStyle = .none
        field.addTarget(context.coordinator, action: #selector(Coordinator.edited(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.accessibilityLabel = label
        field.accessibilityValue = value
        // Focus follows the binding (a tap on the boxes, the step opening), once the field is on screen.
        if focused != field.isFirstResponder {
            DispatchQueue.main.async {
                guard field.window != nil, self.focused != field.isFirstResponder else { return }
                if self.focused { field.becomeFirstResponder() } else { field.resignFirstResponder() }
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SetupKeyField

        init(_ parent: SetupKeyField) { self.parent = parent }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let old = field.text ?? ""
            guard let r = Range(range, in: old) else { return true }
            switch SetupFlow.edit(from: old, to: old.replacingCharacters(in: r, with: string)) {
            case .take:
                parent.hexRefused = false
                return true
            case .refuse(let hexOnly):
                parent.hexRefused = hexOnly
                return false
            case .clear:
                parent.hexRefused = false
                field.text = ""
                parent.text = ""
                return false
            }
        }

        @objc func edited(_ field: UITextField) { parent.text = field.text ?? "" }

        func textFieldDidBeginEditing(_ field: UITextField) { if !parent.focused { parent.focused = true } }
        func textFieldDidEndEditing(_ field: UITextField) { if parent.focused { parent.focused = false } }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return true
        }
    }
}
