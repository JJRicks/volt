// Setup's last two pages: Find your scooter (Android's connectScooter: the scan's scooters to pick from, then the
// four-row checklist while the connection's owner check runs) and You're connected (done). A made key is recorded
// (NewOwnerKey.recordNew) before its scooter is connected, and the connection ties it on disk before the owner check
// (ScooterConnection.madeKeyRefusal).

import SwiftUI
import VoltKit

/// The connect step's stage from the connection's phase, or the words it stopped with.
enum SetupConnectState: Equatable {
    case stage(SetupFlow.Stage)
    case stopped(String)

    static func of(_ phase: ScooterConnection.Phase?) -> SetupConnectState {
        guard let phase else { return .stage(.looking) }
        switch phase {
        case .idle, .waitingForBluetooth, .searching, .connecting, .reconnecting: return .stage(.connecting)
        case .checkingOwner: return .stage(.checking)
        case .opening: return .stage(.opening)
        case .ready: return .stage(.ready)
        case .stopped(let why): return .stopped(why)
        case .closed: return .stage(.looking)
        }
    }
}

struct SetupConnectView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared
    /// A saved scooter's key update that would replace a key still waiting for its owner check: shown first
    /// (KeySaveSheet.replacePending), as Add a scooter's key form did.
    @State private var pendingAtRisk: (sighting: ScanSighting, key: String)?

    private var connection: ScooterConnection? {
        guard let id = session.scooterID, let c = model.connection, c.scooterID == id else { return nil }
        return c
    }

    var body: some View {
        if let connection {
            SetupConnectAttempt(connection: connection, made: session.made, fromAccount: session.fromAccount, retry: retry, otherWay: otherWay,
                                numberWay: numberWay) {
                // Ready: on to You're connected, once.
                if router.path.last != .setup(.done) { router.path.append(.setup(.done)) }
            }
        } else {
            SetupPage(page: .connect, title: SetupText.connectTitle) {
                // Above the scan list, which at large text fills the screen: a refused pick is seen where it was made.
                if let error = session.error {
                    Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText).padding(.top, 10)
                    // The same key re-picked for another scooter while this setup's scooter holds it tied (accountTiedElsewhere):
                    // the way on keeps that scooter whole and lets the key start a scooter of its own (#989 F06).
                    if error == TextCatalog.string("ble_failed_new_key_elsewhere"), Self.tiedTypedKey(model: model, session: session) {
                        SetupLink(title: SetupText.otherWay, action: otherWay).accessibilityIdentifier("setup-other-way")
                    }
                }
                if session.scooterID == nil {
                    VStack(spacing: VoltMetrics.cardGap) { SetupScanList(pick: pick) }
                        .padding(.top, SetupLayout.checklistTop)
                }
            }
            .onAppear { if RenderMode.isOff, session.scooterID == nil { hub.startScan() } }
            .onDisappear { if RenderMode.isOff { hub.stopScan() } }
            .sheet(isPresented: Binding(get: { pendingAtRisk != nil }, set: { if !$0 { pendingAtRisk = nil } })) {
                if let risk = pendingAtRisk {
                    KeySaveSheet.replacePending(risk.key) { confirmed in
                        guard SetupConnectView.add(risk.sighting, model: model, session: session, pendingKeySaved: confirmed) != nil
                        else { return false }
                        hub.stopScan()
                        return true
                    }
                }
            }
        }
    }

    private func pick(_ s: ScanSighting) {
        // A shared rider's key for an owner's scooter is refused first, never behind the replace-waiting-key sheet.
        if session.key != nil, !session.made, SetupConnectView.savedElsewhere(s, model: model, session: session),
           let why = model.sharedOverOwner(s, role: session.givenRole) {
            session.error = why
            return
        }
        if let key = session.key, !session.made, SetupConnectView.savedElsewhere(s, model: model, session: session),
           let pending = model.pendingKeyAtRisk(s, keyText: key, role: session.givenRole) {
            pendingAtRisk = (s, pending)
            return
        }
        guard SetupConnectView.add(s, model: model, session: session) != nil else {
            // #773 r3 (11): a key update found a key waiting only once this setup's own scooter was set aside (it was
            // left out of the check above): the same confirmation, not a silent stop.
            if session.error == nil, let key = session.key, !session.made, let pending = model.pendingKeyAtRisk(s, keyText: key) {
                pendingAtRisk = (s, pending)
            }
            return
        }
        hub.stopScan()
    }

    /// The rider picked a scooter: it is saved with the key, then connected. A made key's record is written first,
    /// under the new scooter's ID, before the scooter exists (Android's recordMade before createMade). This setup's
    /// earlier scooter that no owner check accepted is reused for the same key, else released (releaseCreated). Nil,
    /// with the words in session.error, when nothing was saved.
    @discardableResult
    static func add(_ s: ScanSighting, model: AppModel, session: SetupSession, pendingKeySaved: Bool = false) -> SavedScooter? {
        guard let key = session.key else { return nil }
        session.error = nil
        session.notice = nil
        if let why = model.scooterChangeUnavailable() { session.error = why; return nil }
        // Nothing is added to a held list, and nothing is touched first: no record, no key, nothing sent (OnboardingScreen's
        // held check before saveIdentity and makeNewKey, #993 r1 F13).
        if let why = model.heldRefusal() { session.error = why; return nil }
        // A scooter already saved: a key Volt made never goes to it (it has an owner); a typed, scanned or file key
        // updates its key through Add a scooter's pending path (keyUpdate).
        session.keyUpdatePick = nil; session.keyUpdateRole = nil
        // A made key tied to the scooter it was offered (its reply may have been lost) goes to no other, a restored
        // scooter included: refused here, before its profile is pointed anywhere (BleController.mayOffer's ELSEWHERE,
        // said before the pick changes anything), so the first scooter stays matched and no two scooters get it.
        if tiedElsewhere(s, model: model, session: session) {
            session.error = TextCatalog.string("ble_failed_new_key_elsewhere")
            return nil
        }
        // The same for any other key of this setup tied to the scooter it went to (AccountKeyOffers), on any route.
        if accountTiedElsewhere(s, key: key, model: model, session: session) {
            session.error = TextCatalog.string("ble_failed_new_key_elsewhere")
            return nil
        }
        // The made key couldn't be taken back (the Keychain refused the delete): the restored profile keeps it, in the
        // owner's role, and the pick saves nothing (#789 r2).
        guard releaseMadeKeyless(s, model: model, session: session) else {
            session.error = SetupText.newSaveFailed
            return nil
        }
        if case .handled(let scooter) = toSaved(s, key: key, model: model, session: session, pendingKeySaved: pendingKeySaved) { return scooter }
        if let reused = reuseOrRelease(s, key: key, model: model, session: session) {
            if session.fromAccount { AppBackupStorage.keyRouteSaved(defaults: model.settings, reused.id, route: KeyRoute.ACCOUNT_ID) }
            session.scooterID = reused.id
            model.connect(reused.id, addPick: s.id, fresh: true)
            return reused
        }
        // This setup's released scooter may still claim the pick (a made key tied to it stays whole): then it is a
        // saved scooter like any other, on the key-update path, never a second entry for the same scooter.
        if case .handled(let scooter) = toSaved(s, key: key, model: model, session: session, pendingKeySaved: pendingKeySaved) { return scooter }
        let id = UUID()
        // Every key's record before the scooter exists: a made key's in its own store, any other key's (typed, pasted,
        // scanned, from a file or an account number) in AccountKeyOffers'. The connection ties it to the scooter before
        // the owner check, so a correction or retry knows whether that scooter may hold it: an unowned scooter takes the
        // first owner key it hears, and a mistyped key it took is one the rider doesn't know (#823 r1 F02).
        let records: NewOwnerKey.Records = session.made ? NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
            : AccountKeyOffers.Records(model.settings)
        if !NewOwnerKey.recordNew(records, profileId: id.uuidString) {
            session.error = SetupText.newSaveFailed
            return nil
        }
        let scooter: SavedScooter
        do { scooter = try model.add(s, keyText: key, name: session.name, id: id, role: session.givenRole) } catch {
            _ = try? records.write(NewOwnerKey.key(id.uuidString), nil)
            session.error = L.saveFailed
            return nil
        }
        // model.add matched a saved scooter after all: it took the key the pending way. It isn't this setup's own, and
        // the record written for the unused ID goes.
        if scooter.id != id {
            _ = try? records.write(NewOwnerKey.key(id.uuidString), nil)
            session.scooterID = scooter.id
            model.connect(scooter.id, addPick: s.id, fresh: true)
            return scooter
        }
        // How the key reached Volt (KeyRoute), for backups: only the account number route saves one on the iPhone so far.
        if session.fromAccount { AppBackupStorage.keyRouteSaved(defaults: model.settings, scooter.id, route: KeyRoute.ACCOUNT_ID) }
        session.createdID = scooter.id
        session.scooterID = scooter.id
        model.connect(scooter.id, addPick: s.id, fresh: true)
        return scooter
    }

    /// A pick another saved profile claims: the restored scooter this setup's made key went to, again with that key
    /// (Back, then Continue: earlierMadeKey gives the same key); a saved scooter with no key, for a made key; for any
    /// other key, the key update. `.notSaved` when the pick isn't a saved scooter; `.handled(nil)` when it was refused.
    enum SavedPick { case notSaved, handled(SavedScooter?) }
    static func toSaved(_ s: ScanSighting, key: String, model: AppModel, session: SetupSession, pendingKeySaved: Bool) -> SavedPick {
        guard savedElsewhere(s, model: model, session: session) else { return .notSaved }
        // The account number's key (AccountKeyPick): Volt already has it, has another accepted one, or the saved one never
        // passed (keyUpdate's pending way). Also for this setup's own scooter once released but kept (a key it went to may
        // be on the scooter): a saved scooter then, never adopted again as this setup's own (#773 r3).
        let own = unaccepted(session.createdID, model: model)?.id
        if session.fromAccount, let pick = AccountKeyPick.of(s, key: key, model: model, excluding: own) {
            return .handled(accountPick(s, pick, key: key, model: model, session: session, pendingKeySaved: pendingKeySaved))
        }
        guard session.made else { return .handled(keyUpdate(s, key: key, model: model, session: session, pendingKeySaved: pendingKeySaved)) }
        // Not while another key waits for it (#785 r1): the owner check would offer that one, not the made key.
        if let id = session.madeKeylessID, let p = model.store.scooter(id), model.keys.keyText(for: id) == key,
           !model.keys.hasPending(for: id), ScooterMatcher.match(s.candidate, among: [p]) != nil {
            release(model: model, session: session)
            session.scooterID = id
            model.connect(id, addPick: s.id, fresh: true)
            return .handled(p)
        }
        // A saved scooter with no key yet (a restored profile still to set up) may take a made key.
        guard let keyless = keylessClaimant(s, model: model, session: session) else { session.error = SetupText.pickSaved; return .handled(nil) }
        return .handled(madeForKeyless(s, keyless, key: key, model: model, session: session))
    }

    /// The key update for a saved scooter (iPhone only: Android's setup refuses a saved scooter, "already saved as",
    /// and has no way to change a saved profile's key short of Forget). Add a scooter's pending path (AppModel.add): the
    /// saved key stays until the scooter accepts the new one in the owner check, a refused one leaves it
    /// (keptPreviousKey), and a key already waiting is replaced only once the owner confirmed it saved (pendingKeyAtRisk,
    /// shown by the view first). The saved scooter is never this setup's created one, so nothing ever releases it.
    static func keyUpdate(_ s: ScanSighting, key: String, model: AppModel, session: SetupSession, pendingKeySaved: Bool,
                          role: Int? = nil) -> SavedScooter? {
        release(model: model, session: session)
        do {
            // The key waits with the role the rider gave (a backup line's), else the owner's or, typed again, its own
            // (AppModel.add); a shared rider's key never waits to replace an owner's (sharedOverOwner).
            let scooter = try model.add(s, keyText: key, name: session.name, pendingKeySaved: pendingKeySaved, role: role ?? session.givenRole)
            session.scooterID = scooter.id
            session.keyUpdatePick = s
            // The role this attempt went with (the one AppModel.add chose for bare bytes too): Try again repeats it.
            session.keyUpdateRole = model.keys.hasPending(for: scooter.id) ? AppBackupStorage.pendingRole(defaults: model.settings, scooter.id)
                : AppBackupStorage.profileRole(defaults: model.settings, scooter.id)
            model.connect(scooter.id, addPick: s.id, fresh: true)
            return scooter
        } catch AppModel.AddError.pendingKeyNotSaved {
            return nil
        } catch AppModel.AddError.sharedOverOwner(let why) {
            session.error = why
            return nil
        } catch AppModel.AddError.changeUnavailable(let why) {
            session.error = why
            return nil
        } catch {
            session.error = L.saveFailed
            return nil
        }
    }

    /// The saved scooter claiming this pick when it has no owner key yet (none saved, none waiting): a restored profile
    /// still to set up, which a made key may go to.
    static func keylessClaimant(_ s: ScanSighting, model: AppModel, session: SetupSession) -> SavedScooter? {
        let own = unaccepted(session.createdID, model: model)?.id
        guard let p = ScooterMatcher.match(s.candidate, among: model.store.scooters.filter { $0.id != own })?.scooter,
              !model.keys.hasKey(for: p.id), !model.keys.hasPending(for: p.id) else { return nil }
        return p
    }

    /// A saved scooter a made key may still go to: one with no key, or the restored scooter this setup's made key went to.
    static func madeKeyMayPick(_ s: ScanSighting, model: AppModel, session: SetupSession) -> Bool {
        if keylessClaimant(s, model: model, session: session) != nil { return true }
        guard let id = session.madeKeylessID, let p = model.store.scooter(id) else { return false }
        return ScooterMatcher.match(s.candidate, among: [p]) != nil
    }

    /// A made key for a saved scooter with no key: its record first, under that profile (NewOwnerKey.recordNew), then the
    /// key, then the connection, which ties the key before the owner check. The profile is never setup's to release.
    static func madeForKeyless(_ s: ScanSighting, _ p: SavedScooter, key: String, model: AppModel, session: SetupSession) -> SavedScooter? {
        release(model: model, session: session)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        guard NewOwnerKey.recordNew(records, profileId: p.id.uuidString) else { session.error = SetupText.newSaveFailed; return nil }
        // The profile may have held a made key before (its popup shown, its acceptance or serial kept from then): this
        // key's popup is due only once the scooter accepts this key (MadeKeyPromptHost.due).
        MadeKeyPromptHost.newKey(p.id, settings: model.settings)
        let priorRole = AppBackupStorage.profileRole(defaults: model.settings, p.id)
        do {
            // A key Volt made is always the owner's, whatever role the restored profile kept.
            let scooter = try model.add(s, keyText: key, name: session.name, role: 0)
            session.madeKeylessID = scooter.id
            session.madeKeylessPriorRole = priorRole
            session.scooterID = scooter.id
            model.connect(scooter.id, addPick: s.id, fresh: true)
            return scooter
        } catch AppModel.AddError.changeUnavailable(let why) {
            if !model.keys.hasKey(for: p.id) { _ = try? records.write(NewOwnerKey.key(p.id.uuidString), nil) }
            session.error = why
            return nil
        } catch {
            if !model.keys.hasKey(for: p.id) { _ = try? records.write(NewOwnerKey.key(p.id.uuidString), nil) }
            session.error = L.saveFailed
            return nil
        }
    }

    /// This setup's made key is tied to another scooter than the pick (offered there; the reply may have been lost).
    /// Both profiles that may hold this setup's made key count (#785 r1): the scooter it created, and the restored scooter
    /// it gave the key to (madeKeylessID), which earlierMadeKey reuses the key for.
    static func tiedElsewhere(_ s: ScanSighting, model: AppModel, session: SetupSession) -> Bool {
        guard session.made, let key = session.key else { return false }
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        let holders = [unaccepted(session.createdID, model: model)?.id, session.madeKeylessID].compactMap { $0 }
        return holders.contains { id in
            guard model.keys.keyText(for: id) == key else { return false }
            return tieElsewhere(records.get(NewOwnerKey.key(id.uuidString)), holder: id, s, model: model)
        }
    }

    /// Whether a key tied by `record` (the holder profile's) would go to a scooter other than the pick, by either form of
    /// the scooter (KeyTie: address or this phone's identifier, #831 r2): a tied scooter rescanned with no address, or
    /// tied by identifier and its address learned since, is still itself.
    static func tieElsewhere(_ record: String?, holder: UUID, _ s: ScanSighting, model: AppModel) -> Bool {
        let p = model.store.scooter(holder)
        let seen = KeyTie.Seen(advertised: s.address?.text, peripheral: s.id, savedPeripheral: p?.peripheralID, savedAddress: p?.hardwareAddress)
        return KeyTie.elsewhere(record: record, seen, tiedPeripheral: KeyTie.tiedPeripheral(defaults: model.settings, holder.uuidString),
                                tiedAddress: KeyTie.tiedAddress(defaults: model.settings, holder.uuidString))
    }

    /// The restored scooter this setup gave its made key to, when the pick is another scooter: a key never offered goes
    /// back (the profile is keyless again, as before), so no two scooters get one made key; an offered one stays (the
    /// scooter may hold it; tiedElsewhere refuses while it is tied). False only when the key couldn't be deleted: then
    /// nothing changed (the key, its record and the owner's role all stay), and the pick goes no further.
    @discardableResult
    static func releaseMadeKeyless(_ s: ScanSighting, model: AppModel, session: SetupSession) -> Bool {
        guard session.made, let id = session.madeKeylessID, let p = model.store.scooter(id),
              ScooterMatcher.match(s.candidate, among: [p]) == nil, model.keys.keyText(for: id) == session.key,
              !model.keys.hasPending(for: id) else { return true }
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        let record = records.get(NewOwnerKey.key(id.uuidString))
        guard NewOwnerKey.removable(offered: NewOwnerKey.offered(record), accepted: SetupAcceptance.accepted(id, settings: model.settings))
        else { return true }
        if model.connection?.scooterID == id { model.dropConnection() }
        // The role goes back only once the key is gone: a made owner key is never left labelled shared (#789 r2).
        do { try model.keys.remove(for: id) } catch { return false }
        _ = try? records.write(NewOwnerKey.key(id.uuidString), nil)
        MadeKeyPromptHost.accepted(id, settings: model.settings)
        // The profile is as it was before the made key: keyless, in the role it was restored with (#789 r1).
        AppBackupStorage.setProfileRole(defaults: model.settings, id, role: session.madeKeylessPriorRole)
        session.madeKeylessID = nil
        return true
    }

    /// A scooter another saved profile claims: setup gives it no new scooter entry (keyUpdate, or refused for a made
    /// key). This setup's own scooter that no owner check accepted isn't one: it can be picked again, with a corrected
    /// key or after another route.
    static func savedElsewhere(_ s: ScanSighting, model: AppModel, session: SetupSession) -> Bool {
        let own = unaccepted(session.createdID, model: model)?.id
        return FindNearbyModel.claimed(s.candidate, by: model.saved.filter { $0.id != own })
    }

    /// Whether this setup's own scooter is one no owner check accepted yet (Android's created profile with no MAC).
    /// Not once its key passed an owner check (SetupAcceptance), even when the link ended before the serial was saved:
    /// the scooter may hold that key, so it is never removed or stripped (no owner-key lockout).
    static func unaccepted(_ id: UUID?, model: AppModel) -> SavedScooter? {
        guard let id, let p = model.store.scooter(id), (p.serial ?? "").isEmpty,
              !SetupAcceptance.accepted(id, settings: model.settings) else { return nil }
        return p
    }

    /// OnboardingScreen.saveIdentity / makeNewKey with mayRemoveCreated: this setup's earlier scooter, never accepted,
    /// is reused when the key is the same (pointed at the new pick); otherwise it goes, profile and key, unless it holds
    /// a made key that went to a scooter (NewOwnerKey.removable: it may be on one, so it stays, with no lockout, but
    /// no longer claims any scooter by the scan's address).
    static func reuseOrRelease(_ s: ScanSighting, key: String, model: AppModel, session: SetupSession) -> SavedScooter? {
        guard let created = unaccepted(session.createdID, model: model) else { return nil }
        if model.connection?.scooterID == created.id { model.dropConnection() }
        var p = created
        // saveIdentity reuses it only for the same key in the same role.
        if model.keys.keyText(for: created.id) == OwnerKeyText.normalize(key),
           AppBackupStorage.profileRole(defaults: model.settings, created.id) == session.role {
            // A rescan of the same peripheral that heard no address keeps the address the profile saved (#831 r2).
            if s.address != nil || p.peripheralID != s.id { p.hardwareAddress = s.address?.text }
            p.peripheralID = s.id
            if !session.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { p.name = session.name }
            model.store.put(p)
            return p
        }
        release(model: model, session: session)
        return nil
    }

    /// releaseCreated: this setup's scooter that no owner check accepted goes, profile and key, unless it holds a made
    /// key that went to a scooter. Then it stays: still tied to the scooter it was offered (the reply may have been
    /// lost, so that scooter may hold it), whole, identifiers and all, so Volt can still find it; untied (every scooter
    /// it went to refused it), it keeps the key but no longer claims the scan's scooter.
    static func release(model: AppModel, session: SetupSession) {
        // A held list keeps every record: its key stays with it (a key never goes while its record can't).
        guard !model.store.held, let created = unaccepted(session.createdID, model: model) else { return }
        if model.connection?.scooterID == created.id { model.dropConnection() }
        var p = created
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        let record = records.get(NewOwnerKey.key(created.id.uuidString))
        // A key that isn't a made one (AccountKeyOffers: typed, pasted, scanned, from a file or an account number): tied
        // to the scooter it went to, with no answer, that scooter may hold it (an unowned one takes the first owner key
        // it hears), so the scooter stays whole, key, identifier and address, and Volt can still reach it; never
        // offered, or refused by every scooter it went to, it goes (#823 r1 F02: a typed key too).
        // A restore can merge a typed key's tie and a made key's record onto one profile (#989 F03): it goes only when
        // both let it (Android's mayRemoveCreated), and both records go with it.
        let accountRecords = AccountKeyOffers.Records(model.settings)
        let accountRecord = accountRecords.get(NewOwnerKey.key(created.id.uuidString))
        if accountRecord != nil {
            if AccountKeyOffers.releasable(accountRecord, made: record) && !model.keys.hasPending(for: created.id) {
                try? model.keys.remove(for: created.id)
                model.store.remove(created.id)
                _ = try? accountRecords.write(NewOwnerKey.key(created.id.uuidString), nil)
                if record != nil { _ = try? records.write(NewOwnerKey.key(created.id.uuidString), nil) }
            }
            session.createdID = nil
            return
        }
        let removable = record == nil || NewOwnerKey.removable(offered: NewOwnerKey.offered(record), accepted: false)
        if removable && !model.keys.hasPending(for: created.id) {
            try? model.keys.remove(for: created.id)
            model.store.remove(created.id)
            _ = try? records.write(NewOwnerKey.key(created.id.uuidString), nil)
        } else if NewOwnerKey.tie(record).isEmpty {
            p.peripheralID = nil
            p.hardwareAddress = nil
            model.store.put(p)
        }
        session.createdID = nil
    }

    /// This setup's key (not a made one) would go to a scooter other than the one it is tied to: the same key re-picked
    /// for another scooter (reuse would point the profile there) while the first may hold it.
    static func accountTiedElsewhere(_ s: ScanSighting, key: String, model: AppModel, session: SetupSession) -> Bool {
        // Any route (#773 r3, 13): the official app's QR code carries the same account key.
        guard let created = unaccepted(session.createdID, model: model),
              model.keys.keyText(for: created.id) == OwnerKeyText.normalize(key) else { return false }
        return tieElsewhere(AccountKeyOffers.Records(model.settings).get(NewOwnerKey.key(created.id.uuidString)), holder: created.id,
                            s, model: model)
    }

    /// Android's tiedTypedKey (#989 F06): this setup's own scooter, which no owner check accepted, holds a key that isn't
    /// a made one (AccountKeyOffers) tied to the scooter it went to. `scooter`: the attempt's scooter must be that one
    /// (nil: the scan list, after the pick was refused). The caller says the attempt stopped.
    static func tiedTypedKey(model: AppModel, session: SetupSession, scooter: UUID? = nil, stopped: Bool = true) -> Bool {
        guard let created = unaccepted(session.createdID, model: model) else { return false }
        let record = AccountKeyOffers.Records(model.settings).get(NewOwnerKey.key(created.id.uuidString))
        return AccountKeyOffers.tiedTypedKey(stopped: stopped, unacceptedCreated: scooter.map { $0 == created.id } ?? true, record: record)
    }

    private func retry() { Self.tryAgain(model: model, session: session) }

    /// Try again: the same scooter; after a refused key update, with the new key again (the refusal kept the saved one,
    /// which stays saved until the new one passes).
    static func tryAgain(model: AppModel, session: SetupSession) {
        guard let id = session.scooterID else { return }
        // The update is the key and its role, as the first attempt sent them: either one not yet the saved one is offered
        // again (#777 r3, #789 r1).
        let role = session.keyUpdateRole
        let roleChange = role.map { $0 != AppBackupStorage.profileRole(defaults: model.settings, id) } ?? false
        if let pick = session.keyUpdatePick, let key = session.key, model.keys.keyText(for: id) != key || roleChange,
           !model.keys.hasPending(for: id),
           keyUpdate(pick, key: key, model: model, session: session, pendingKeySaved: false, role: role) != nil { return }
        model.connect(id, fresh: true)
    }

    /// "Set up another way": back to the ways, re-ranked (#994 F06: after a refused made key the copy route leads and a
    /// new key is no longer recommended), its questions behind it. This setup's scooter stays until the next pick decides
    /// (reuseOrRelease); the scan can offer it again. For a typed key tied to a scooter that may hold it (tiedTypedKey,
    /// #989 F06) only setup's pointer to that scooter goes: it stays in My scooters, whole (key, tie, identifiers), and
    /// the same key picked next gets a scooter and a record of its own. Nothing is released or deleted.
    private func otherWay() { Self.anotherWay(model: model, session: session, router: router) }

    static func anotherWay(model: AppModel, session: SetupSession, router: Router) {
        // The attempts on the scooters let go of here were made during setup: its report keeps saying so (#1016 r2).
        session.keepReport()
        if tiedTypedKey(model: model, session: session) { session.createdID = nil }
        model.disconnect()
        session.scooterID = nil
        session.notice = nil
        session.error = nil
        // Back from the first question still returns where setup was opened (My scooters, Settings), as Cancel does.
        session.showWays(router: router)
    }

    private func numberWay() { Self.accountAnotherWay(model: model, session: session, router: router) }

    /// "Set up another way" after a refused account number (#994 F07, accountAnotherWay): back to the ways with the
    /// account number still chosen, so Continue opens the number page again. Setup keeps its pointers to the refused
    /// key's scooter, as Back does, so a corrected number replaces it (reuseOrRelease) instead of leaving it saved.
    static func accountAnotherWay(model: AppModel, session: SetupSession, router: Router) {
        SetupBack.stopConnecting(model: model, session: session)
        session.path = .account
        router.path = session.returnPath + session.questionStack
    }
}

/// The scan's scooters, closest first, as Add a scooter lists them. A scooter already saved can be picked for a key
/// update (SetupConnectView.keyUpdate), never with a key Volt made.
struct SetupScanList: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @ObservedObject private var session = SetupSession.shared
    let pick: (ScanSighting) -> Void

    var body: some View {
        switch hub.availability {
        case .off: SetupNotice(text: L.bluetoothOff)
        case .unauthorized: SetupNotice(text: L.bluetoothDenied)
        case .unsupported: SetupNotice(text: L.bluetoothUnsupported)
        case .unknown, .ready:
            if hub.sightings.isEmpty {
                VoltCard {
                    HStack(spacing: 14) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(SetupText.looking).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                            Text(SetupText.isItOn).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                        }
                    }
                }
            }
            ForEach(hub.sightings) { s in
                let saved = SetupConnectView.savedElsewhere(s, model: model, session: session)
                Button { pick(s) } label: { SightingCard(sighting: s, saved: SetupScanList.chip(s, saved: saved, model: model, session: session)) }
                    .buttonStyle(.voltRow)
                    .disabled(saved && session.made && !SetupConnectView.madeKeyMayPick(s, model: model, session: session))
                    .accessibilityHint(saved && session.made && !SetupConnectView.madeKeyMayPick(s, model: model, session: session) ? SetupText.pickSaved : "")
            }
        }
    }
}

extension SetupScanList {
    /// The chip on a saved scooter in the list (MainActivity.scanOption): "Yours" for the active scooter, else "Saved".
    static func chip(_ s: ScanSighting, saved: Bool, model: AppModel, session: SetupSession) -> SightingCard.Saved {
        guard saved else { return .no }
        let own = SetupConnectView.unaccepted(session.createdID, model: model)?.id
        return chip(s.candidate, among: model.saved.filter { $0.id != own }, active: model.activeScooter)
    }

    /// The chip for the strongest match over every other profile at once (ScooterMatcher.match, as Add a scooter's list
    /// reads it), never the first profile that matches at all (#975 F07).
    static func chip(_ candidate: ScooterCandidate, among others: [SavedScooter], active: SavedScooter?) -> SightingCard.Saved {
        SightingCard.Saved.of(ScooterMatcher.match(candidate, among: others)?.scooter, active: active)
    }
}

struct SetupNotice: View {
    let text: String

    var body: some View {
        VoltCard {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.text)
        }
    }
}

/// connectScooter once a scooter was picked: the heading says "Connecting to <name>" while it tries, the four-row
/// checklist, the problem in the 12 sp status line, then Try again; Cancel while it tries; Set up another way only
/// after a scooter refused a key Volt made (SetupLayout.connectFooter).
struct SetupConnectAttempt: View {
    @ObservedObject var connection: ScooterConnection
    let made: Bool
    var fromAccount = false
    let retry: () -> Void
    let otherWay: () -> Void
    var numberWay: () -> Void = {}
    let ready: () -> Void
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        let state = SetupConnectState.of(connection.phase)
        let busy = Self.busy(state)
        let why: String? = { if case .stopped(let w) = state { return w } else { return nil } }()
        let refused = made && why == L.failure(.ownerRejected(1))
        // A typed key tied to a scooter that may hold it, once the attempt stopped (#989 F06).
        let tied = !busy && SetupConnectView.tiedTypedKey(model: model, session: session, scooter: connection.scooterID)
        // OnboardingScreen: after an attempt, a WAITING controller's message is the problem to show ("Timed out ·
        // retrying") while Cancel stays.
        let problem = why.map { Self.stoppedText($0, made: made, fromAccount: fromAccount) } ?? connection.retryNote
        let shown = Self.shownWord(why, made: made, fromAccount: fromAccount)
        let footer = SetupLayout.connectFooter(busy: busy, tried: true, refusedMadeKey: refused, tiedTypedKey: tied,
                                               refusedAccountKey: shown == SetupWays.SHOWN_ACCOUNT_REFUSED)
        SetupPage(page: .connect, title: Self.title(state, connection: connection), reveal: problem) {
            // "Volt already has this key for <name>" (the account number route's pick of a saved scooter).
            if let notice = session.notice {
                Text(notice).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.text).padding(.top, 10)
            }
            SetupConnectProgress(connection: connection).padding(.top, SetupLayout.checklistTop)
            if let problem {
                Text(problem)
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.statusSize), .footnote).font)
                    .lineSpacing(2)
                    .foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, SetupLayout.statusTop)
                    .accessibilityIdentifier("setup-connect-status")
                    .id(SetupReveal.id)
                    .voltRevealed()
            }
        } bottom: {
            if footer.connect {
                Button(footer.tryAgain ? SetupText.tryAgain : SetupText.connect, action: retry)
                    .buttonStyle(SetupPrimaryButtonStyle())
                    .accessibilityIdentifier("setup-connect-retry")
                    .voltRevealed()
            }
            if footer.cancel {
                SetupLink(title: SetupText.cancel) { SetupBack.stopConnecting(model: model, session: session) }
                    .accessibilityIdentifier("setup-connect-cancel")
                    .voltRevealed()
            }
            if footer.otherWay {
                SetupLink(title: SetupText.otherWay, action: otherWay).accessibilityIdentifier("setup-other-way")
                    .voltRevealed()
            }
            if footer.numberWay {
                SetupLink(title: SetupText.otherWay, action: numberWay).accessibilityIdentifier("setup_account_other_way")
                    .voltRevealed()
            }
        }
        // OnboardingScreen (:2305-2315): the problem line, Connect, Cancel and the other ways fade in and out while the
        // rest of the page glides (D5).
        .voltReveals([problem != nil, footer.connect, footer.cancel, footer.otherWay, footer.numberWay])
        .onChange(of: connection.phase, initial: true) { _, phase in if phase == .ready { ready() } }
        // The connection report says which refusal line the rider saw (never the key).
        .onChange(of: shown, initial: true) { _, word in session.recordRefusal(word) }
    }

    /// Which refusal line the stop shows, for the connection report (SetupWays.SHOWN_*; OnboardingScreen.refusalShown):
    /// a refused made key, a refused key from an account number (a refused pending key on that route too), any other
    /// owner refusal; nil for a stop that isn't one.
    static func shownWord(_ why: String?, made: Bool, fromAccount: Bool) -> String? {
        guard let why else { return nil }
        let rejected = why == L.failure(.ownerRejected(1))
        if made && rejected { return SetupWays.SHOWN_NEW_KEY_REFUSED }
        if fromAccount && (rejected || why == L.keptPreviousKey) { return SetupWays.SHOWN_ACCOUNT_REFUSED }
        return rejected || why == L.keptPreviousKey ? SetupWays.SHOWN_OWNER_REJECTED : nil
    }

    /// The stop's words: a refused made key says the scooter has an owner; a refused key from an account number says
    /// nothing changed on the scooter and to check the number; anything else as the connection says it.
    static func stoppedText(_ why: String, made: Bool, fromAccount: Bool) -> String {
        // A refused pending key on the account route: the earlier key never passed either (#773 r3, 9).
        if fromAccount && why == L.keptPreviousKey { return SetupText.accountRefused }
        guard why == L.failure(.ownerRejected(1)) else { return why }
        if made { return SetupText.newRefused }
        return fromAccount ? SetupText.accountRefused : why
    }

    /// Android's busy: not ready, and connecting or linked. A stopped or closed attempt isn't.
    static func busy(_ state: SetupConnectState) -> Bool {
        guard case .stage(let s) = state else { return false }
        return s != .looking && s != .ready
    }

    /// "Connecting to <name>" from the first connecting row on (progress 1 and up), "Find your scooter" otherwise.
    static func title(_ state: SetupConnectState, connection: ScooterConnection) -> String {
        guard case .stage(let s) = state else { return SetupText.connectTitle }
        return SetupLayout.connectRetitled(progress: s.rawValue, hasScooter: true) ? SetupText.connecting(connection.title) : SetupText.connectTitle
    }
}

/// Android's checklist: Found your scooter, Bluetooth connected, Checking owner key, Saving this scooter, in one card.
struct SetupConnectProgress: View {
    @ObservedObject var connection: ScooterConnection

    var body: some View {
        let state = SetupConnectState.of(connection.phase)
        let stage: SetupFlow.Stage = { if case .stage(let s) = state { return s } else { return .checking } }()
        let busy = SetupConnectAttempt.busy(state)
        VStack(alignment: .leading, spacing: 0) {
            let states = SetupFlow.rows(stage)
            ForEach(SetupFlow.Row.allCases, id: \.self) { row in
                if row != .found { VoltDivider() }
                SetupChecklistRow(title: Self.title(row), state: Self.shownRow(busy: busy, states[row.rawValue]))
            }
        }
        .padding(.horizontal, SetupLayout.checklistPaddingH).padding(.vertical, SetupLayout.checklistPaddingV)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface))
    }

    /// The row an attempt is on spins only while it tries (StateDot.ACTIVE needs busy): stopped or closed, it waits.
    static func shownRow(busy: Bool, _ s: SetupFlow.RowState) -> SetupFlow.RowState {
        if !busy, s == .inProgress { return .notYet }
        return s
    }

    static func title(_ row: SetupFlow.Row) -> String {
        switch row {
        case .found: return SetupText.rowFound
        case .bluetooth: return SetupText.rowBluetooth
        case .checking: return SetupText.rowChecking
        case .saving: return SetupText.rowSaving
        }
    }
}

/// One checklist row: a grey ring, a red spinner, or a green check (OnboardingScreen's indicator).
struct SetupChecklistRow: View {
    let title: String
    let state: SetupFlow.RowState
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = CGFloat(SetupLayout.checklistDot)

    var body: some View {
        // connectScooter's row: the 22 dp dot, 14 dp to the 15 sp label, 10 dp above and below, 56 dp at least (the
        // card's 16 dp sides are its own).
        HStack(spacing: CGFloat(SetupLayout.checklistLabelLead)) {
            SetupStateDot(state: state)
                .frame(width: side, height: side)
            Text(title)
                .font(VoltTypeSpec(state == .inProgress ? .semibold : .regular, CGFloat(SetupLayout.checklistLabel), .body).font)
                .foregroundStyle(state == .notYet ? VoltPalette.muted : VoltPalette.text)
            Spacer(minLength: 0)
        }
        .padding(.vertical, CGFloat(SetupLayout.checklistRowPadding))
        .frame(minHeight: CGFloat(SetupLayout.checklistRowMin))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(title, state))
    }

    static func spoken(_ title: String, _ state: SetupFlow.RowState) -> String {
        switch state {
        case .done: return SetupText.rowDone(title)
        case .inProgress: return SetupText.rowInProgress(title)
        case .notYet: return SetupText.rowNotYet(title)
        }
    }
}

/// OnboardingScreen.StateDot (:3325-3351, D17): waiting, a 2.2 pt ring in the outline colour; trying, the ring in the
/// raised colour with a 100° red arc going round once a second (still, from the top, with Reduce Motion, as
/// EndlessMotion.allowed); done, a 2.8 pt green check with round ends and no ring.
struct SetupStateDot: View {
    let state: SetupFlow.RowState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// StateDot's strokes, its ring's inset from the edge, and the arc's sweep and turn time.
    static let ringStroke: CGFloat = 2.2, checkStroke: CGFloat = 2.8, ringInset: CGFloat = 1
    static let arcSweep: Double = 100, turnMs: Double = 1000

    /// The arc's start in degrees from the top, at `ms` since some start (StateDot: (uptime % 1000) × 0.36 − 90, from 3
    /// o'clock); 0 when still.
    static func arcStart(ms: Double, moving: Bool) -> Double {
        moving ? ms.truncatingRemainder(dividingBy: turnMs) * 360 / turnMs : 0
    }

    /// The check's three points as fractions of the side (StateDot's 0.16/0.52, 0.4/0.75, 0.86/0.27).
    static let check: [CGPoint] = [CGPoint(x: 0.16, y: 0.52), CGPoint(x: 0.4, y: 0.75), CGPoint(x: 0.86, y: 0.27)]

    var body: some View {
        if state == .inProgress, !reduceMotion {
            TimelineView(.animation) { context in
                dot(start: Self.arcStart(ms: context.date.timeIntervalSinceReferenceDate * 1000, moving: true))
            }
        } else {
            dot(start: 0)
        }
    }

    private func dot(start: Double) -> some View {
        Canvas { context, size in
            let s = min(size.width, size.height)
            switch state {
            case .done:
                var path = Path()
                path.addLines(Self.check.map { CGPoint(x: $0.x * s, y: $0.y * s) })
                context.stroke(path, with: .color(VoltPalette.ok),
                               style: StrokeStyle(lineWidth: Self.checkStroke, lineCap: .round, lineJoin: .round))
            case .notYet, .inProgress:
                let inset = Self.ringStroke + Self.ringInset
                let ring = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
                let style = StrokeStyle(lineWidth: Self.ringStroke, lineCap: .round, lineJoin: .round)
                context.stroke(Path(ellipseIn: ring), with: .color(state == .inProgress ? VoltPalette.raised : VoltPalette.outline),
                               style: style)
                if state == .inProgress {
                    var arc = Path()
                    arc.addArc(center: CGPoint(x: ring.midX, y: ring.midY), radius: ring.width / 2,
                               startAngle: .degrees(start - 90), endAngle: .degrees(start - 90 + Self.arcSweep), clockwise: false)
                    context.stroke(arc, with: .color(VoltPalette.accent), style: style)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: You're connected

struct SetupDoneView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared
    @State private var windowHeight: CGFloat = 0

    var body: some View {
        let scooter = session.scooterID.flatMap { id in model.saved.first { $0.id == id } }
        let configured = scooter.map { model.keys.hasKey(for: $0.id) } ?? false
        let place = SetupLayout.backupPlace(madeKey: session.made && configured, configured: configured)
        let hero = SetupLayout.heroHeight(madeKey: place == .footer, screenHeight: Double(windowHeight))
        SetupPage(page: .done) {
            SetupHero(badge: true, descriptor: scooter.map(Self.descriptor))
                .frame(height: CGFloat(hero))
            SetupHeading(text: SetupText.doneTitle, big: true, centred: true)
                .padding(.top, SetupLayout.heroGap)
            SetupParagraph(text: scooter.map { SetupText.ready(model.displayName($0)) } ?? SetupText.readyDefault, centred: true)
            if place == .content {
                backup.padding(.top, SetupLayout.backupGroupTop).padding(.bottom, SetupLayout.backupBelow)
            }
            if place == .footer {
                // A key Volt made exists only on this phone: why the backup matters. Android pins it in the footer
                // above Back up Volt; here it ends the scrolling content, so at the largest text sizes it can always
                // be scrolled into view while Back up Volt and Go to Home stay pinned.
                Text(SetupText.madeKeyNote)
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.madeNoteSize), .subheadline).font)
                    .lineSpacing(2)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, SetupLayout.madeNoteTop)
                    .accessibilityIdentifier("setup-made-key-note")
            }
            homeStyleChoice
        } bottom: {
            if place == .footer {
                backup.padding(.top, SetupLayout.madeNoteBelow).padding(.bottom, SetupLayout.backupBelow)
            }
            Button(SetupText.goHome) { Self.goHome(style: shownStyle, model: model, router: router, session: session) }
                .buttonStyle(SetupPrimaryButtonStyle())
                .accessibilityIdentifier("setup-go-home")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        // Android's Back here is Go to Home (back(): DONE → home()); no swipe back into the connect step.
        .navigationBarBackButtonHidden(true)
    }

    /// The style this step shows (OnboardingScreen.homeStyle): the one picked here, else the current one on a rerun or
    /// a style already stored (an earlier owner's, restored during setup), else Clean. A new iPhone installation has
    /// Clean stored by the launch seed (HomeStyleChoice.seed), so it shows Clean too.
    private var shownStyle: String {
        HomeStyleChoice.setupChoice(pending: session.homeStylePick, rerun: session.rerun,
                                    stored: model.settings.string(forKey: HomeStyleChoice.key))
    }

    /// homeStyleChoice(): the title, one line and the two styles, 24 above and 8 below. A pick is held until Go to Home.
    private var homeStyleChoice: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(TextCatalog.string("home_setup_style_title"))
                .font(VoltTypeSpec(.bold, 20, .title3).font)
                .foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(TextCatalog.string("home_setup_style_body"))
                .font(VoltTypeSpec(.regular, 13.5, .footnote).font)
                .foregroundStyle(VoltPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6).padding(.bottom, 12)
            HomeStylePicker(widgets: shownStyle == HomeStyleChoice.widgets) { widgets in
                session.homeStylePick = widgets ? HomeStyleChoice.widgets : HomeStyleChoice.clean
            }
        }
        .padding(.top, 24).padding(.bottom, 8)
        .accessibilityIdentifier("onboarding-home-style")
    }

    /// Go to Home (OnboardingScreen.finish(false)): finishing is an explicit Home style choice, the one this step shows
    /// (HomeStylePrefs.markChosen: the style, chosen, and the origin when none is stored). Skip chooses nothing.
    /// Back up Volt from this page, once the backup page opens. On Android setup waits behind the backup screen and comes
    /// back to this step with its pick; here closing the backup reopens the app on Home, so a style picked on this page
    /// is stored as the backup starts, as the owner's choice. With nothing picked, nothing is stored (as Skip); a
    /// cancelled prompt stores nothing.
    static func beforeBackup(model: AppModel, session: SetupSession) {
        guard let pick = session.homeStylePick else { return }
        model.setWidgetsHome(pick == HomeStyleChoice.widgets)
    }

    static func goHome(style: String, model: AppModel, router: Router, session: SetupSession) {
        model.setWidgetsHome(style == HomeStyleChoice.widgets)
        SetupBack.finish(router: router, session: session)
    }

    /// Back up Volt (Ui.secondaryButton with the shield): the backup screens' Back up, nothing chosen ahead.
    private var backup: some View {
        Button(SetupText.backupVolt) {
            // Stored only once the backup page opens (Continue), never on Cancel.
            AppSession.current?.askBackup(restore: false) { [model, session] in Self.beforeBackup(model: model, session: session) }
        }
            .buttonStyle(SetupSecondaryButtonStyle(icon: "shield", minHeight: CGFloat(SetupLayout.backupMinHeight)))
            .accessibilityLabel(SetupText.backupVoltSpoken)
            .accessibilityIdentifier("onboarding-create-backup")
    }

    /// The scooter's model, as Home reads a saved one (AppModel.homeDescriptor).
    static func descriptor(_ s: SavedScooter) -> DeviceDescriptor { s.descriptor }
}

/// The scooters whose key passed an owner check on this phone (Android's authenticated, before the serial and status are
/// saved). Setup's recovery (SetupConnectView.reuseOrRelease) treats them as accepted: never removed, never stripped.
enum SetupAcceptance {
    static let key = "setup_owner_accepted"

    static func record(_ id: UUID, settings: UserDefaults) {
        var ids = settings.stringArray(forKey: key) ?? []
        guard !ids.contains(id.uuidString) else { return }
        ids.append(id.uuidString)
        settings.set(ids, forKey: key)
    }

    static func accepted(_ id: UUID, settings: UserDefaults) -> Bool {
        (settings.stringArray(forKey: key) ?? []).contains(id.uuidString)
    }
}
