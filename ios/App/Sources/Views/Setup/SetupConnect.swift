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
        if let connection {
            SetupConnectAttempt(connection: connection, made: session.made, retry: retry, otherWay: otherWay) {
                // Ready: on to You're connected, once.
                if router.path.last != .setup(.done) { router.path.append(.setup(.done)) }
            }
        } else {
            SetupPage(page: .connect, title: SetupText.connectTitle) {
                if session.scooterID == nil {
                    VStack(spacing: VoltMetrics.cardGap) { SetupScanList(pick: pick) }
                        .padding(.top, SetupLayout.checklistTop)
                }
                if let error = session.error {
                    Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText).padding(.top, 10)
                }
            }
            .onAppear { if RenderMode.isOff, session.scooterID == nil { hub.startScan() } }
            .onDisappear { if RenderMode.isOff { hub.stopScan() } }
        }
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
        if let why = model.scooterChangeUnavailable() { session.error = why; return nil }
        if let reused = reuseOrRelease(s, key: key, model: model, session: session) {
            session.scooterID = reused.id
            model.connect(reused.id, addPick: s.id, fresh: true)
            return reused
        }
        // Setup never adds a key to a scooter someone already saved (the list greys those out).
        guard !savedElsewhere(s, model: model, session: session) else {
            session.error = SetupText.pickSaved
            return nil
        }
        let id = UUID()
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        if session.made, !NewOwnerKey.recordNew(records, profileId: id.uuidString) {
            session.error = SetupText.newSaveFailed
            return nil
        }
        let scooter: SavedScooter
        do { scooter = try model.add(s, keyText: key, name: session.name, id: id) } catch {
            if session.made { _ = try? records.write(NewOwnerKey.key(id.uuidString), nil) }
            session.error = L.saveFailed
            return nil
        }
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

    private func retry() {
        guard let id = session.scooterID else { return }
        model.connect(id, fresh: true)
    }

    /// "Set up another way": back to the path page. This setup's scooter stays until the next pick decides
    /// (reuseOrRelease); the scan can offer it again.
    private func otherWay() {
        model.disconnect()
        session.scooterID = nil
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
                Button { pick(s) } label: { SightingCard(sighting: s, saved: saved) }
                    .buttonStyle(.plain)
                    .disabled(saved)
                    .accessibilityHint(saved ? SetupText.pickSaved : "")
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

/// connectScooter once a scooter was picked: the heading says "Connecting to <name>" while it tries, the four-row
/// checklist, the problem in the 12 sp status line, then Try again; Cancel while it tries; Set up another way only
/// after a scooter refused a key Volt made (SetupLayout.connectFooter).
struct SetupConnectAttempt: View {
    @ObservedObject var connection: ScooterConnection
    let made: Bool
    let retry: () -> Void
    let otherWay: () -> Void
    let ready: () -> Void
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        let state = SetupConnectState.of(connection.phase)
        let busy = Self.busy(state)
        let why: String? = { if case .stopped(let w) = state { return w } else { return nil } }()
        let refused = made && why == L.failure(.ownerRejected(1))
        let footer = SetupLayout.connectFooter(busy: busy, tried: true, refusedMadeKey: refused)
        SetupPage(page: .connect, title: Self.title(state, connection: connection)) {
            SetupConnectProgress(connection: connection).padding(.top, SetupLayout.checklistTop)
            if let why {
                Text(refused ? SetupText.newRefused : why)
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.statusSize), .footnote).font)
                    .lineSpacing(2)
                    .foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, SetupLayout.statusTop)
                    .accessibilityIdentifier("setup-connect-status")
            }
        } bottom: {
            if footer.connect {
                Button(footer.tryAgain ? SetupText.tryAgain : SetupText.connect, action: retry)
                    .buttonStyle(SetupPrimaryButtonStyle())
                    .accessibilityIdentifier("setup-connect-retry")
            }
            if footer.cancel {
                SetupLink(title: SetupText.cancel) { SetupBack.stopConnecting(model: model, session: session) }
                    .accessibilityIdentifier("setup-connect-cancel")
            }
            if footer.otherWay {
                SetupLink(title: SetupText.otherWay, action: otherWay).accessibilityIdentifier("setup-other-way")
            }
        }
        .onChange(of: connection.phase, initial: true) { _, phase in if phase == .ready { ready() } }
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
                if row != .found { Divider().overlay(VoltPalette.outline) }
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
            ZStack {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").resizable().foregroundStyle(VoltPalette.ok)
                case .inProgress: ProgressView().tint(VoltPalette.accent)
                case .notYet: Circle().strokeBorder(VoltPalette.outline, lineWidth: 2)
                }
            }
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
            // Android's Home style choice (homeStyleChoice) comes here once the iPhone has the Widgets style (PHASE39).
        } bottom: {
            if place == .footer {
                // A key Volt made exists only on this phone: why the backup matters, then Back up Volt, both pinned.
                Text(SetupText.madeKeyNote)
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.madeNoteSize), .subheadline).font)
                    .lineSpacing(2)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, SetupLayout.madeNoteTop).padding(.bottom, SetupLayout.madeNoteBelow)
                backup.padding(.bottom, SetupLayout.backupBelow)
            }
            Button(SetupText.goHome) { SetupBack.finish(router: router, session: session) }
                .buttonStyle(SetupPrimaryButtonStyle())
                .accessibilityIdentifier("setup-go-home")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        // Android's Back here is Go to Home (back(): DONE → home()); no swipe back into the connect step.
        .navigationBarBackButtonHidden(true)
    }

    /// Back up Volt (Ui.secondaryButton with the shield): the backup screens' Back up, nothing chosen ahead.
    private var backup: some View {
        Button(SetupText.backupVolt) { AppSession.current?.askBackup(restore: false) }
            .buttonStyle(SetupSecondaryButtonStyle(icon: "shield", minHeight: CGFloat(SetupLayout.backupMinHeight)))
            .accessibilityLabel(SetupText.backupVoltSpoken)
            .accessibilityIdentifier("onboarding-create-backup")
    }

    /// The scooter's model, as Home reads a saved one (AppModel.homeDescriptor).
    static func descriptor(_ s: SavedScooter) -> DeviceDescriptor {
        DeviceDescriptor.of(serial: s.serial, advertisedPid: s.advertisedPid, advertisedWallMs: s.advertisedPid.isEmpty ? 0 : 1)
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
