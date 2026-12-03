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
            if session.scooterID == nil {
                SetupScanList(pick: pick)
            } else if let connection {
                SetupConnectProgress(connection: connection, made: session.made, retry: retry, otherWay: otherWay) {
                    // Ready: on to You're connected, once.
                    if router.path.last != .setup(.done) { router.path.append(.setup(.done)) }
                }
            }
            if let error = session.error {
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

    /// The rider picked a scooter: it is saved with the key (a made key's record written first, before any owner
    /// check), then connected. Nil, with the words in session.error, when nothing was saved.
    @discardableResult
    static func add(_ s: ScanSighting, model: AppModel, session: SetupSession) -> SavedScooter? {
        guard let key = session.key else { return nil }
        session.error = nil
        if let why = model.scooterChangeUnavailable() { session.error = why; return nil }
        let scooter: SavedScooter
        do { scooter = try model.add(s, keyText: key, name: session.name) } catch { session.error = L.saveFailed; return nil }
        if session.made {
            let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
            guard NewOwnerKey.recordNew(records, profileId: scooter.id.uuidString) else {
                // Never offered to any scooter, accepted by none: the key is on no scooter, so setup takes the profile
                // back without a backup (NewOwnerKey.removable, OnboardingScreen.mayRemoveCreated). No lockout possible.
                if NewOwnerKey.removable(offered: false, accepted: false) {
                    try? model.keys.remove(for: scooter.id)
                    model.store.remove(scooter.id)
                }
                session.error = SetupText.newSaveFailed
                return nil
            }
        }
        session.scooterID = scooter.id
        model.connect(scooter.id, addPick: s.id, fresh: true)
        return scooter
    }

    private func retry() {
        guard let id = session.scooterID else { return }
        model.connect(id, fresh: true)
    }

    /// "Set up another way": back to the path page. The saved scooter stays (its key may be on the scooter).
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
                let saved = ScooterMatcher.match(s.candidate, among: model.saved) != nil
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

/// Android's checklist while connecting: Found your scooter, Bluetooth connected, Checking owner key, Saving this
/// scooter; then the stop's words with Try again and Set up another way.
struct SetupConnectProgress: View {
    @ObservedObject var connection: ScooterConnection
    let made: Bool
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
            Text(made && why == L.failure(.ownerRejected(1)) ? SetupText.newRefused : why)
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.accentText)
            Button(SetupText.connect, action: retry).buttonStyle(VoltPrimaryButtonStyle())
            Button(SetupText.otherWay, action: otherWay)
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.accentText)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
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
