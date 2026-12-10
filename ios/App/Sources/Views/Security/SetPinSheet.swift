// Set handlebar PIN (MoreScreen.setPin) and Unlock without phone (MoreScreen.pinGuide), as sheets.
//
// Set handlebar PIN: the title and "Your phone-free fallback…", then two steps (Enter a new PIN, Repeat PIN) with two
// dashes that fill as the steps go, four boxes that show only whether each digit is typed (never the digit), the number
// pad, an error line, and Cancel with Next (Set PIN on the second step). Not four digits: "Enter exactly four numeric
// digits."; the two differ: a shake, "PINs didn't match. Try again." and back to the first step. The last tap checks the
// owner and a change waiting again (ScooterConnection.setPin), and only an admitted change closes the sheet. The digits
// live only in this sheet's state, are never logged or shown, and are cleared when it closes.

import SwiftUI
import UIKit
import VoltKit

struct SetPinSheet: View {
    @ObservedObject var connection: ScooterConnection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typed = ""
    @State private var first: String?
    @State private var error = ""
    @State private var shake = 0
    @FocusState private var focused: Bool

    private var stepTwo: Bool { first != nil }

    var body: some View {
        // Android's dialog: the title, its words and the boxes, then Cancel and Next (no round close: Cancel is one).
        VoltSheet(title: SecurityText.pinTitle, roundClose: false) {
            Text(SecurityText.pinBody)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 5) {
                Text(stepTwo ? SecurityText.pinRepeat : SecurityText.pinEnter)
                    .font(VoltType.body.weight(.semibold).font)
                    .foregroundStyle(VoltPalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(stepTwo ? SecurityText.pinStepTwo : SecurityText.pinStepOne)
                    .accessibilityIdentifier("pin-step")
                Capsule().fill(VoltPalette.accent).frame(width: 18, height: 4).accessibilityHidden(true)
                Capsule().fill(stepTwo ? VoltPalette.accent : VoltPalette.raised).frame(width: 18, height: 4).accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            ZStack {
                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { i in PinBox(filled: i < typed.count, active: focused && i == typed.count) }
                }
                .modifier(Shake(amount: CGFloat(shake)))
                .accessibilityHidden(true)
                // The real field over the boxes: it takes the taps and the number pad, and draws nothing.
                TextField(stepTwo ? SecurityText.pinRepeatHint : SecurityText.pinEnterHint, text: $typed)
                    .keyboardType(.numberPad)
                    .textContentType(nil)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .foregroundStyle(.clear)
                    .tint(.clear)
                    .opacity(0.02)
                    .frame(height: 60)
                    .accessibilityLabel(stepTwo ? SecurityText.pinRepeatHint : SecurityText.pinEnterHint)
                    .accessibilityValue("\(typed.count)/4")
                    .accessibilityIdentifier("pin-field")
                    // MoreScreen.setPin's keypad ✓ (IME_ACTION_DONE, :2209-2212, D23): the iPhone's number pad has no
                    // action key, so a bar above it carries one, named and enabled as Next (Set PIN on step two).
                    .background(PinKeyBar(title: SetPinKey.title(stepTwo: stepTwo), enabled: SetPinKey.enabled(typed), action: next))
                    .onChange(of: typed) { _, value in
                        let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
                        if digits != value { typed = digits }
                        if !digits.isEmpty { error = "" }
                    }
            }
            .frame(height: 60)
            if !error.isEmpty {
                Text(error)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pin-error")
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: error) }
            }
        } bottom: {
            HStack(spacing: 10) {
                Button(SecurityText.cancel) { dismiss() }
                    .buttonStyle(VoltSecondaryButtonStyle())
                Button(stepTwo ? SecurityText.pinSet : SecurityText.next, action: next)
                    .buttonStyle(VoltPrimaryButtonStyle())
                    .disabled(!SetPinKey.enabled(typed))
                    .accessibilityIdentifier("pin-next")
            }
        }
        .interactiveDismissDisabled(false)
        .onAppear {
            focused = true
            #if DEBUG
            if let render = SetPinRender.state() { typed = render.typed; first = render.first; error = render.error }
            #endif
        }
        .onDisappear { typed = ""; first = nil }
    }

    private func next() {
        guard typed.count == 4, typed.allSatisfy({ $0.isASCII && $0.isNumber }) else { error = SecurityText.pinDigits; return }
        guard let first else {
            first = typed
            typed = ""
            error = ""
            return
        }
        let same = first == typed
        if !same {
            // MoreScreen.shake: none with Reduce Motion on.
            if !reduceMotion { withAnimation(.linear(duration: 0.32)) { shake += 1 } }
            error = SecurityText.pinMismatch
            self.first = nil
            typed = ""
            return
        }
        if let refused = connection.setPin(first) { error = refused; return }
        self.first = nil
        typed = ""
        dismiss()
    }
}

/// The keyboard bar's action key (Android's keypad ✓): Next, then Set PIN; usable once four digits are typed, as the
/// sheet's own button.
enum SetPinKey {
    static func title(stepTwo: Bool) -> String { stepTwo ? SecurityText.pinSet : SecurityText.next }
    static func enabled(_ typed: String) -> Bool { typed.count == 4 }
}

/// The PIN field's key bar (D23) as UIKit's input accessory on the field's own text field. SwiftUI's
/// `ToolbarItemGroup(placement: .keyboard)` is never installed for this sheet on iOS 26 (no accessory, nothing in the
/// floating bar, with or without a NavigationStack; RD1 finisher, Dec 9), so the bar is attached directly: this
/// zero-size view finds the one text field next to it and gives it the toolbar. testThePinPadHasAnActionKey checks it.
struct PinKeyBar: UIViewRepresentable {
    let title: String
    let enabled: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.bar = context.coordinator.toolbar
        return view
    }

    func updateUIView(_ view: Finder, context: Context) {
        context.coordinator.action = action
        context.coordinator.key.title = title
        context.coordinator.key.isEnabled = enabled
        view.attach()
    }

    final class Coordinator: NSObject {
        var action: () -> Void = {}
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        private(set) lazy var key: UIBarButtonItem = {
            let item = UIBarButtonItem(title: nil, style: .done, target: self, action: #selector(tap))
            item.accessibilityIdentifier = "pin-key-next"
            item.tintColor = UIColor(VoltPalette.accentText)
            return item
        }()

        override init() {
            super.init()
            toolbar.items = [UIBarButtonItem(systemItem: .flexibleSpace), key]
            toolbar.sizeToFit()
        }

        @objc private func tap() { action() }
    }

    final class Finder: UIView {
        weak var bar: UIToolbar?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
            // The field's own UIKit view may join the window after this one.
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        /// The nearest ancestor holding exactly one text field: that field is the PIN's.
        func attach() {
            guard window != nil, let bar else { return }
            var node = superview
            while let container = node {
                let fields = Self.fields(in: container)
                if fields.count == 1, let field = fields.first {
                    guard field.inputAccessoryView !== bar else { return }
                    field.inputAccessoryView = bar
                    if field.isFirstResponder { field.reloadInputViews() }
                    return
                }
                if fields.count > 1 { return }
                node = container.superview
            }
        }

        static func fields(in view: UIView) -> [UITextField] {
            (view as? UITextField).map { [$0] } ?? view.subviews.flatMap { fields(in: $0) }
        }
    }
}

/// One of the four boxes: whether a digit is typed (a dot), never which; the next one is ringed.
private struct PinBox: View {
    let filled: Bool
    let active: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised)
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(active ? VoltPalette.accent : VoltPalette.outline, lineWidth: active ? 1.5 : 1)
            if filled { Circle().fill(VoltPalette.text).frame(width: 12, height: 12) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(active ? VoltPalette.accent.opacity(0.27) : .clear, lineWidth: 3))
        .frame(height: 60)
        .frame(maxWidth: .infinity)
    }
}

/// MoreScreen.shake: a short sideways shake (skipped with Reduce Motion, as Android skips it with animations off).
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let t = amount - amount.rounded(.down)
        let d: CGFloat = 10
        let x = t == 0 ? 0 : d * sin(t * .pi * 6) * (1 - t)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// Unlock without phone (MoreScreen.pinGuide): "Scooter parked and locked.", the three numbered steps, the note, Got it.
/// Android draws the model's handlebar above the steps; the iPhone has no drawing yet (the steps carry it).
struct PinGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        NavigationStack {
            VoltPage(title: SecurityText.guideRow) {
                Text(SecurityText.guideBody)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                ForEach(Array(SecurityText.guideSteps.enumerated()), id: \.offset) { i, words in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(i + 1)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(VoltPalette.accent))
                            .accessibilityHidden(true)
                        Text(words)
                            .font(VoltType.body.font)
                            .foregroundStyle(VoltPalette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(SecurityText.guideStep(i + 1, words))
                    }
                    .padding(.vertical, 5)
                }
                Text(SecurityText.guideNote)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } bottom: {
                Button(SecurityText.gotIt) { dismiss() }
                    .buttonStyle(VoltPrimaryButtonStyle())
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}

#if DEBUG
/// Renders only (-voltSetPin "first|typed|error"): the sheet's state as given, so each step can be pictured. Never a real
/// PIN: the render's are synthetic.
enum SetPinRender {
    struct State { let first: String?; let typed: String; let error: String }
    static func state(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> State? {
        guard arguments.contains("-voltRender"), let at = arguments.firstIndex(of: "-voltSetPin"), at + 1 < arguments.count else { return nil }
        let parts = arguments[at + 1].split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let error: String
        switch parts.count > 2 ? parts[2] : "" {
        case "mismatch": error = SecurityText.pinMismatch
        case "digits": error = SecurityText.pinDigits
        default: error = ""
        }
        return State(first: parts[0].isEmpty ? nil : parts[0], typed: parts.count > 1 ? parts[1] : "", error: error)
    }
}
#endif
