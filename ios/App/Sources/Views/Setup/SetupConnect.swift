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

    private var connection: ScooterConnection? {
        guard let id = session.scooterID, let c = model.connection, c.scooterID == id else { return nil }
        return c
    }

    var body: some View {
        VoltPage(title: SetupText.connectTitle) {
            if let notice = session.notice {
                Text(notice).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.text)
            }
            // Above the scan list, which at large text fills the screen: a refused pick is seen where it was made.
            if session.scooterID == nil, let error = session.error {
                Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText)
            }
            if session.scooterID == nil {
                SetupScanList(pick: pick)
            } else if let connection {
                SetupConnectProgress(connection: connection, made: session.made, fromAccount: session.fromAccount,
                                     retry: retry, otherWay: otherWay) {
                    // Ready: on to You're connected, once.
                    if router.path.last != .setup(.done) { router.path.append(.setup(.done)) }
                }
            }
            if session.scooterID != nil, let error = session.error {
                Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText)
            }
        }
        .navigationTitle("")
        .onAppear { if RenderMode.isOff, session.scooterID == nil { hub.startScan() } }
        .onDisappear { if RenderMode.isOff { hub.stopScan() } }
    }

    private func pick(_ s: ScanSighting) {
        guard SetupConnectView.add(s, model: model, session: session) != nil else { return }
        hub.stopScan()
    }

    /// The rider picked a scooter: it is saved with the key, then connected. A made key's record is written first,
    /// under the new scooter's ID, before the scooter exists (Android's recordMade before createMade). This setup's
    /// earlier scooter that no owner check accepted is reused for the same key, else released (releaseCreated). Nil,
    /// with the words in session.error, when nothing was saved.
    @discardableResult
    static func add(_ s: ScanSighting, model: AppModel, session: SetupSession) -> SavedScooter? {
        guard let key = session.key else { return nil }
        session.error = nil
        session.notice = nil
        if let why = model.scooterChangeUnavailable() { session.error = why; return nil }
        // A scooter already saved is decided before this setup's own earlier scooter is reused or released, so that
        // one is never pointed at a saved scooter. The account number's key: AccountKeyPick (this setup's own scooter
        // goes on below: reused for the same key, else kept aside by reuseOrRelease).
        let own = unaccepted(session.createdID, model: model)?.id
        if session.fromAccount, let pick = AccountKeyPick.of(s, key: key, model: model, excluding: own) {
            return accountPick(s, pick, key: key, model: model, session: session)
        }
        // Setup never adds a key to a scooter someone already saved (the list greys those out).
        guard !savedElsewhere(s, model: model, session: session) else {
            session.error = SetupText.pickSaved
            return nil
        }
        // An account number's key tied to the scooter it went to (its reply may have been lost) goes to no other: said
        // before this setup's scooter is pointed anywhere, so the first scooter stays matched (as #756 does for made keys).
        if accountTiedElsewhere(s, key: key, model: model, session: session) {
            session.error = TextCatalog.string("ble_failed_new_key_elsewhere")
            return nil
        }
        if let reused = reuseOrRelease(s, key: key, model: model, session: session) {
            if session.fromAccount { AppBackupStorage.keyRouteSaved(defaults: model.settings, reused.id, route: KeyRoute.ACCOUNT_ID) }
            session.scooterID = reused.id
            model.connect(reused.id, addPick: s.id, fresh: true)
            return reused
        }
        let id = UUID()
        // A made key's record, or an account key's (AccountKeyOffers), before the scooter exists: the connection ties it
        // to the scooter before the owner check, so a retry knows whether that scooter may hold it.
        let records: NewOwnerKey.Records = session.made ? NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
            : AccountKeyOffers.Records(model.settings)
        let recorded = session.made || session.fromAccount
        if recorded, !NewOwnerKey.recordNew(records, profileId: id.uuidString) {
            session.error = SetupText.newSaveFailed
            return nil
        }
        let scooter: SavedScooter
        do { scooter = try model.add(s, keyText: key, name: session.name, id: id) } catch {
            if recorded { _ = try? records.write(NewOwnerKey.key(id.uuidString), nil) }
            session.error = L.saveFailed
            return nil
        }
        // How the key reached Volt (KeyRoute), for backups: only the account number route saves one on the iPhone so far.
        if session.fromAccount { AppBackupStorage.keyRouteSaved(defaults: model.settings, scooter.id, route: KeyRoute.ACCOUNT_ID) }
        session.createdID = scooter.id
        session.scooterID = scooter.id
        model.connect(scooter.id, addPick: s.id, fresh: true)
        return scooter
    }

    /// A scooter another saved profile claims (setup never adds a key to it). This setup's own scooter that no owner
    /// check accepted isn't one: it can be picked again, with a corrected key or after another route.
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
        if model.keys.keyText(for: created.id) == OwnerKeyText.normalize(key) {
            p.peripheralID = s.id
            p.hardwareAddress = s.address?.text
            if !session.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { p.name = session.name }
            model.store.put(p)
            return p
        }
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        let record = records.get(NewOwnerKey.key(created.id.uuidString))
        // A key from an account number (AccountKeyOffers): tied to the scooter it went to, with no answer, that scooter
        // may hold it (an unowned one takes the first owner key it hears), so the scooter stays whole, key, identifier
        // and address, and Volt can still reach it; never offered, or refused by every scooter it went to, it goes.
        let accountRecords = AccountKeyOffers.Records(model.settings)
        let accountRecord = accountRecords.get(NewOwnerKey.key(created.id.uuidString))
        if accountRecord != nil {
            if AccountKeyOffers.releasable(accountRecord) && !model.keys.hasPending(for: created.id) {
                try? model.keys.remove(for: created.id)
                model.store.remove(created.id)
                _ = try? accountRecords.write(NewOwnerKey.key(created.id.uuidString), nil)
            }
            session.createdID = nil
            return nil
        }
        let removable = record == nil || NewOwnerKey.removable(offered: NewOwnerKey.offered(record), accepted: false)
        if removable && !model.keys.hasPending(for: created.id) {
            try? model.keys.remove(for: created.id)
            model.store.remove(created.id)
            _ = try? records.write(NewOwnerKey.key(created.id.uuidString), nil)
        } else {
            p.peripheralID = nil
            p.hardwareAddress = nil
            model.store.put(p)
        }
        session.createdID = nil
        return nil
    }

    /// This setup's account key would go to a scooter other than the one it is tied to: the same key re-picked for
    /// another scooter (reuse would point the profile there) while the first may hold it.
    static func accountTiedElsewhere(_ s: ScanSighting, key: String, model: AppModel, session: SetupSession) -> Bool {
        guard session.fromAccount, let created = unaccepted(session.createdID, model: model),
              model.keys.keyText(for: created.id) == OwnerKeyText.normalize(key) else { return false }
        let tie = NewOwnerKey.tie(AccountKeyOffers.Records(model.settings).get(NewOwnerKey.key(created.id.uuidString)))
        let address = s.address?.text ?? NewOwnerKey.peripheralAddress(s.id.uuidString)
        return !tie.isEmpty && !FindNearby.sameAddress(tie, address)
    }

    private func retry() {
        guard let id = session.scooterID else { return }
        model.connect(id, fresh: true)
    }

    /// "Set up another way": back to the path page. This setup's scooter stays until the next pick decides
    /// (reuseOrRelease); the scan can offer it again.
    private func otherWay() {
        model.disconnect()
        session.scooterID = nil
        session.notice = nil
        router.path = [.setup(.path)]
    }
}

/// The scan's scooters, closest first, as Add a scooter lists them; a scooter already saved can't be picked here.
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
                // The account number route may pick a saved scooter: the pick says whether Volt has this key for it.
                let blocked = saved && !session.fromAccount
                Button { pick(s) } label: { SightingCard(sighting: s, saved: saved) }
                    .buttonStyle(.plain)
                    .disabled(blocked)
                    .accessibilityHint(blocked ? SetupText.pickSaved : "")
            }
        }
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

/// Android's checklist while connecting: Found your scooter, Bluetooth connected, Checking owner key, Saving this
/// scooter; then the stop's words with Try again and Set up another way.
struct SetupConnectProgress: View {
    @ObservedObject var connection: ScooterConnection
    let made: Bool
    var fromAccount = false
    let retry: () -> Void
    let otherWay: () -> Void
    let ready: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) { content }
            .onChange(of: connection.phase, initial: true) { _, phase in if phase == .ready { ready() } }
    }

    @ViewBuilder private var content: some View {
        let state = SetupConnectState.of(connection.phase)
        let stage: SetupFlow.Stage = { if case .stage(let s) = state { return s } else { return .checking } }()
        if case .stage = state {
            Text(SetupText.connecting(connection.title))
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.muted)
        }
        VStack(alignment: .leading, spacing: 0) {
            let states = SetupFlow.rows(stage)
            ForEach(SetupFlow.Row.allCases, id: \.self) { row in
                if row != .found { Divider().overlay(VoltPalette.outline).padding(.horizontal, VoltMetrics.cardPadding) }
                SetupChecklistRow(title: Self.title(row), state: Self.stoppedRow(state, row, states[row.rawValue]))
            }
        }
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
        if case .stopped(let why) = state {
            Text(Self.stoppedText(why, made: made, fromAccount: fromAccount))
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.accentText)
            Button(SetupText.connect, action: retry).buttonStyle(VoltPrimaryButtonStyle())
            Button(SetupText.otherWay, action: otherWay)
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.accentText)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    /// The stop's words: a refused made key says the scooter has an owner; a refused key from an account number says
    /// nothing changed on the scooter and to check the number; anything else as the connection says it.
    static func stoppedText(_ why: String, made: Bool, fromAccount: Bool) -> String {
        guard why == L.failure(.ownerRejected(1)) else { return why }
        if made { return SetupText.newRefused }
        return fromAccount ? SetupText.accountRefused : why
    }

    /// A stopped connection leaves the row it stopped at not done (no spinner).
    static func stoppedRow(_ state: SetupConnectState, _ row: SetupFlow.Row, _ s: SetupFlow.RowState) -> SetupFlow.RowState {
        if case .stopped = state, s == .inProgress { return .notYet }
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
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 24

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").resizable().foregroundStyle(VoltPalette.ok)
                case .inProgress: ProgressView().tint(VoltPalette.accent)
                case .notYet: Circle().strokeBorder(VoltPalette.outline, lineWidth: 2)
                }
            }
            .frame(width: side, height: side)
            Text(title)
                .font(VoltType.body.weight(state == .notYet ? .regular : .semibold).font)
                .foregroundStyle(state == .notYet ? VoltPalette.muted : VoltPalette.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VoltMetrics.cardPadding).padding(.vertical, 12)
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

// MARK: You're connected

struct SetupDoneView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        let scooter = session.scooterID.flatMap { id in model.saved.first { $0.id == id } }
        VoltPage(title: "") {
            // Android's hero (the scooter with a green check); the iPhone has no scooter picture yet, so its symbol.
            ZStack(alignment: .topTrailing) {
                Image(systemName: "scooter")
                    .voltSymbol(120, weight: .light)
                    .foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                Image(systemName: "checkmark.circle.fill")
                    .voltSymbol(48)
                    .foregroundStyle(VoltPalette.ok)
                    .padding(.trailing, 40)
            }
            .accessibilityHidden(true)
            Text(SetupText.doneTitle)
                .font(VoltType.pageTitle.font)
                .foregroundStyle(VoltPalette.text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Text(scooter.map { SetupText.ready(model.displayName($0)) } ?? SetupText.readyDefault)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            if session.made {
                Text(SetupText.madeKeyNote)
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            // Android's Home style choice goes here; it belongs to the Widgets Home lane.
        } bottom: {
            Button(SetupText.goHome) {
                session.reset()
                router.path = []
            }
            .buttonStyle(VoltPrimaryButtonStyle())
        }
        .navigationTitle("")
        .navigationBarBackButtonHidden(true)
    }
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
