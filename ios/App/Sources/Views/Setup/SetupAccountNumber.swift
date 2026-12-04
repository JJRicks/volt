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
    /// Add a scooter's route (My scooters › Add a scooter › a picked scooter's owner key): the scooter is known, so the
    /// page says at once whether Volt already has this key for it, and Save connects it. Nil: first-run setup, which
    /// goes on to Find your scooter.
    var sightingID: UUID?
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @EnvironmentObject private var router: Router
    @Environment(\.openURL) private var openURL
    @ObservedObject private var session = SetupSession.shared
    @State private var number = ""
    @State private var addName = ""
    @State private var addError: String?
    @FocusState private var focused: Bool

    private var sighting: ScanSighting? { sightingID.flatMap { id in hub.sightings.first { $0.id == id } ?? hub.lastSighting(id) } }

    var body: some View {
        let result = AccountNumberKey.key(number)
        let pick = sighting.flatMap { s in result.key.flatMap { AccountKeyPick.of(s, key: $0, model: model) } }
        VoltPage(title: SetupText.accountTitle, subtitle: SetupText.accountBody) {
            if let s = sighting { SightingCard(sighting: s, saved: false, chevron: false) }
            Text(SetupText.accountHow)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.text)
                .padding(.horizontal, 4)
            SetupTextLink(text: SetupText.accountGuide, symbol: "arrow.up.right.square") {
                if let url = URL(string: AccountNumberKey.guideURL) { openURL(url) }
            }
            SetupAccountField(number: $number, focused: $focused, refused: Self.shownRefusal(number, result))
            // The NAVEE ID from the NAVEE app's Settings: the guide shows which number it is instead.
            if !number.isEmpty, result.refusal == .naveeID {
                SetupTextLink(text: SetupText.accountGuide, symbol: "arrow.up.right.square") {
                    if let url = URL(string: AccountNumberKey.guideURL) { openURL(url) }
                }
            }
            if let line = pick.flatMap({ $0.line(model) }) {
                Text(line.text)
                    .font(VoltType.body.weight(.semibold).font)
                    .foregroundStyle(line.ok ? VoltPalette.ok : VoltPalette.accentText)
                    .padding(.horizontal, 4)
            }
            Text(SetupText.accountPrivacy)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 4)
            if sightingID == nil { SetupNameField(name: $session.name) } else { SetupNameField(name: $addName) }
            if let addError {
                Text(addError).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText)
            }
        } bottom: {
            Button(SetupText.saveContinue) { save(result.key) }
                .buttonStyle(VoltPrimaryButtonStyle())
                .disabled(result.key == nil || (sightingID != nil && (sighting == nil || pick?.refused == true)))
        }
        .navigationTitle("")
        .onAppear {
            #if DEBUG
            if let text = SetupRenders.accountText, number.isEmpty { number = text; return }
            #endif
            if RenderMode.isOff { focused = true }
        }
    }

    private func save(_ key: String?) {
        guard let key else { return }
        guard sightingID != nil else {
            session.useAccount(key)
            // Only the key goes on; the number isn't kept.
            number = ""
            session.scooterID = nil
            router.path.append(.setup(.connect))
            return
        }
        guard let s = sighting else { return }
        switch AccountKeyPick.add(s, key: key, name: addName, model: model) {
        case .success(let scooter):
            number = ""
            model.connect(scooter.id, addPick: s.id, fresh: true)
            // As Add a scooter's typed key: the scooter is the active one and Add ends on Home.
            router.path = []
        case .failure(let why):
            addError = why.text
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

extension Route {
    /// Add a scooter's account number page for a picked scooter (SetupArea registers it).
    static func addAccount(_ sighting: UUID) -> Route { Route("settings.scooters.add.account", item: sighting.uuidString) }
}

/// What the account number's key means for a picked scooter that Volt already has saved.
enum AccountKeyPick {
    /// Volt has this very key for it: connect it, saving nothing.
    case same(SavedScooter)
    /// Its saved key passed an owner check and is another one: nothing is saved or sent.
    case different(SavedScooter)
    /// It has no key (a profile restored without one) or a key that never passed an owner check (a mistyped number,
    /// say): the new key goes Add a scooter's pending way (AppModel.add), so the old one stays until the scooter accepts
    /// the new one, and nothing is ever deleted.
    case unfinished(SavedScooter)

    /// The saved scooter this sighting is (never `excluding`, setup's own unfinished one), and what the key means for it.
    static func of(_ s: ScanSighting, key: String, model: AppModel, excluding: UUID? = nil) -> AccountKeyPick? {
        guard let saved = model.saved.first(where: { $0.id != excluding && ScooterMatcher.match(s.candidate, among: [$0]) != nil })
        else { return nil }
        let have = model.keys.keyText(for: saved.id)
        if have == OwnerKeyText.normalize(key) { return .same(saved) }
        if have == nil || !accepted(saved, model: model) { return .unfinished(saved) }
        return .different(saved)
    }

    /// An owner check passed with this scooter's key: its serial is saved, or setup saw it accepted.
    static func accepted(_ saved: SavedScooter, model: AppModel) -> Bool {
        !(saved.serial ?? "").isEmpty || SetupAcceptance.accepted(saved.id, settings: model.settings)
    }

    var scooter: SavedScooter {
        switch self { case .same(let s), .different(let s), .unfinished(let s): return s }
    }
    var refused: Bool { if case .different = self { return true } else { return false } }

    /// The line the account page shows for it, if any.
    func line(_ model: AppModel) -> (text: String, ok: Bool)? {
        let name = model.displayName(scooter)
        switch self {
        case .same: return (SetupText.accountAlready(name), true)
        case .different: return (SetupText.accountOtherKey(name), false)
        case .unfinished: return nil
        }
    }

    struct Refusal: Error, Equatable { let text: String }

    /// The picked scooter is one Volt has this key for: its identifier, address and model ID as picked (#773 r3, 3: a
    /// scooter seen under a new identifier is sought there), and a waiting key the owner confirmed saving goes (8).
    static func samePicked(_ s: ScanSighting, _ saved: SavedScooter, model: AppModel, pendingKeySaved: Bool) {
        model.store.record(saved.id, peripheralID: s.id, address: s.address, advertisedPid: s.advertisedPid)
        if pendingKeySaved { model.keys.discardPending(for: saved.id) }
    }

    /// The route word, once the account's key is the scooter's saved key (#773 r3, 6): saved now, or when the pending
    /// key is promoted (AccountKeyOffers.pendingRoute), never while it waits, which would label the earlier key.
    static func route(_ id: UUID, key: String, model: AppModel) {
        let k = OwnerKeyText.normalize(key)
        if model.keys.keyText(for: id) == k {
            AppBackupStorage.keyRouteSaved(defaults: model.settings, id, route: KeyRoute.ACCOUNT_ID)
        } else if let k, model.keys.pendingKeyText(for: id) == k {
            AccountKeyOffers.pendingRoute(defaults: model.settings, id, key: k, route: KeyRoute.ACCOUNT_ID)
        }
    }

    /// Add a scooter's save with the key (AppModel.add, its pending rule for a saved scooter), then the route word. The
    /// same key Volt has is no change; a different accepted key is refused, nothing saved.
    static func add(_ s: ScanSighting, key: String, name: String, model: AppModel, excluding: UUID? = nil) -> Result<SavedScooter, Refusal> {
        if let why = model.scooterChangeUnavailable() { return .failure(Refusal(text: why)) }
        let pick = of(s, key: key, model: model, excluding: excluding)
        switch pick {
        case .same(let saved)?:
            samePicked(s, saved, model: model, pendingKeySaved: false)
            return .success(saved)
        case .different(let saved)?: return .failure(Refusal(text: SetupText.accountOtherKey(model.displayName(saved))))
        case .unfinished?, nil: break
        }
        do {
            let scooter = try model.add(s, keyText: key, name: name, role: 0) // the account's own key: the owner's
            route(scooter.id, key: key, model: model)
            return .success(scooter)
        } catch AppModel.AddError.changeUnavailable(let why) {
            return .failure(Refusal(text: why))
        } catch AppModel.AddError.pendingKeyNotSaved {
            // Another new key already waits for this scooter's owner check: never replaced unseen.
            return .failure(Refusal(text: SetupText.accountOtherKey(pick.map { model.displayName($0.scooter) } ?? L.genericScooter)))
        } catch {
            return .failure(Refusal(text: L.saveFailed))
        }
    }
}

extension SetupConnectView {
    /// Setup's pick, on the account number route, of a scooter Volt already has saved (AccountKeyPick): the same key
    /// says so and connects it; a different accepted key is refused with words; one that never passed (or none) takes
    /// the key through keyUpdate's pending way (#756: this setup's own scooter released, Try again offers the key
    /// again, a key already waiting replaced only once the owner confirmed it saved). Nil, with the words in
    /// session.error, when nothing connects.
    static func accountPick(_ s: ScanSighting, _ pick: AccountKeyPick, key: String, model: AppModel, session: SetupSession,
                            pendingKeySaved: Bool) -> SavedScooter? {
        switch pick {
        case .same(let saved):
            release(model: model, session: session)
            AccountKeyPick.samePicked(s, saved, model: model, pendingKeySaved: pendingKeySaved)
            session.notice = SetupText.accountAlready(model.displayName(saved))
            session.scooterID = saved.id
            model.connect(saved.id, addPick: s.id, fresh: true)
            return saved
        case .different(let saved):
            session.error = SetupText.accountOtherKey(model.displayName(saved))
            return nil
        case .unfinished:
            guard let scooter = keyUpdate(s, key: key, model: model, session: session, pendingKeySaved: pendingKeySaved) else { return nil }
            AccountKeyPick.route(scooter.id, key: key, model: model)
            return scooter
        }
    }
}
