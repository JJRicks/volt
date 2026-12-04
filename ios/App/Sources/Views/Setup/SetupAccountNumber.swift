// Use your NAVEE account number (iPhone only): the rider types their own NAVEE account number, and Volt makes the owner
// key NAVEE's app sends from it (AccountNumberKey), so the NAVEE app keeps working beside Volt. Then the same path a
// typed key takes: Find your scooter, the owner check, saving.
//
// Apple's App Review Guidelines (2.4.4: no encouraging changes to security settings; 5.1.1(vi); 5.2.2): the app says in
// one sentence how the number is read and links to the guide in Volt's docs, which has the steps. Volt itself runs no
// VPN, installs no certificate or profile, and makes no network call. The number is key material: never logged, never
// kept once the key is made (only the key goes to the Keychain, at the connect step), shown only in its own field.

import SwiftUI
import VoltKit

struct SetupAccountNumberView: View {
    @EnvironmentObject private var router: Router
    @Environment(\.openURL) private var openURL
    @ObservedObject private var session = SetupSession.shared
    @State private var number = ""
    @FocusState private var focused: Bool

    var body: some View {
        let result = AccountNumberKey.key(number)
        VoltPage(title: SetupText.accountTitle, subtitle: SetupText.accountBody) {
            Text(SetupText.accountHow)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.text)
                .padding(.horizontal, 4)
            SetupTextLink(text: SetupText.accountGuide, symbol: "arrow.up.right.square") {
                if let url = URL(string: AccountNumberKey.guideURL) { openURL(url) }
            }
            SetupAccountField(number: $number, focused: $focused, refused: Self.shownRefusal(number, result))
            Text(SetupText.accountPrivacy)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 4)
            SetupNameField(name: $session.name)
        } bottom: {
            Button(SetupText.saveContinue) {
                guard let key = result.key else { return }
                session.useAccount(key)
                // Only the key goes on; the number isn't kept.
                number = ""
                session.scooterID = nil
                session.notice = nil
                router.path.append(.setup(.connect))
            }
            .buttonStyle(VoltPrimaryButtonStyle())
            .disabled(result.key == nil)
        }
        .navigationTitle("")
        .onAppear {
            #if DEBUG
            if let text = SetupRenders.accountText, number.isEmpty { number = text; return }
            #endif
            if RenderMode.isOff { focused = true }
        }
    }

    /// The refusal shown under the field: none while it's empty (Save is off); "Enter your account number." for text that
    /// is only spaces; the others as they come.
    static func shownRefusal(_ text: String, _ result: AccountNumberKey.Result) -> String? {
        guard !text.isEmpty, let refusal = result.refusal else { return nil }
        return TextCatalog.string(refusal.textKey)
    }
}

/// The account number's field: digits on the number pad (a paste may bring spaces), its label, and the refusal.
private struct SetupAccountField: View {
    @Binding var number: String
    var focused: FocusState<Bool>.Binding
    let refused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SetupText.accountLabel)
                .font(VoltType.rowValue.font)
                .foregroundStyle(VoltPalette.muted)
            TextField(SetupText.accountLabel, text: $number, prompt: Text(SetupText.accountLabel).foregroundStyle(VoltPalette.muted))
                .focused(focused)
                .keyboardType(.numberPad)
                .textContentType(nil)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(VoltType.body.font)
                .monospacedDigit()
                .foregroundStyle(VoltPalette.text)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                    .strokeBorder(refused == nil ? VoltPalette.outline : VoltPalette.accent, lineWidth: refused == nil ? 1.5 : 2))
                .accessibilityIdentifier("setup-account-number")
            if let refused {
                Text(refused)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.top, 4)
    }
}

/// A centred text link, full width and at least 44 pt tall (SetupCopyInsteadLink's look), with an optional trailing symbol.
struct SetupTextLink: View {
    let text: String
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(text)
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            }
            .font(VoltType.body.font)
            .foregroundStyle(VoltPalette.accentText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
    }
}
