// Keep the scooter on while charging: Android's ScooterService keep-on section (keepOn to keepOnLockHours), driving
// VoltKit's KeepOnCharging for the connected scooter. A locked scooter switches itself off when its lock duration runs
// out, mid-charge; with the switch on, Volt raises a locked, charging scooter's lock duration to 24 h once per charge
// and puts the rider's own value back when the charge ends (unplugged, full, the switch off), at the next connection
// if Volt was ended first.
//
// The only write: the lock duration (`lock_expiry`), through ScooterConnection.change with origin AUTOMATIC_KEEP_ON, so
// MutationGate admits it only on a model where that control is confirmed, and the Controls page's own path and gate
// decide as for the rider's tap. Nothing else is ever written. A simulation keeps its own scope ("simulation"),
// forgotten whenever a simulation starts or ends, so a simulated raise never becomes a real scooter's restore.
//
// Saved under Android's names: the switch `keep_on_charging` (backed up), each scooter's note
// `keep_on_restore<id>` and the suggestion's answer `keep_on_tip` (this phone only).
//
// iPhone differences (IOS-ANDROID-DIFFERENCES.md): the events Android logs under Service › Diagnostics (raised,
// restored, kept the rider's, restore failed, gave up) aren't logged: that log isn't on the iPhone yet.

import Combine
import Foundation
import VoltKit

final class KeepOnHub: ObservableObject {
    /// KeepOnCharging.SIMULATION: the simulator's notes have their own scope.
    static let simulationScope = "simulation"
    /// The switch as last saved, for the row.
    @Published private(set) var enabled = false

    private weak var model: AppModel?
    private let defaults: UserDefaults
    private(set) lazy var keepOn = KeepOnCharging(store: NoteStore(defaults))
    private var stepping = false
    /// The suggestion is on screen in this run, for this scope's charge (KeepOnCharging.tipMayShow).
    private var tipShowing = false
    private var tipScope = ""
    /// Each new session the hub sees gets the next number (BleController.connectionGeneration).
    private var connectionNumber = 0
    private weak var lastSession: Session?
    /// The write in flight: its session, the action and the value asked for.
    private var flight: (session: Session, action: KeepOnCharging.Action, target: Int, connection: Int)?
    private var connectionWatch: AnyCancellable?, modelWatch: AnyCancellable?
    private var timer: Timer?

    /// Tests: the clocks (the work policy's clock, which the background stop also uses; the wall clock).
    var monoSource: (() -> Int64)?
    var wallSource: (() -> Int64)?
    /// Tests: every write asked for, in order ("raise 3", "restore 1").
    private(set) var log: [String] = []
    /// Tests: stands in for the connection's change (the lock duration's value asked for).
    var changeSource: ((ScooterConnection, Int) -> ChangeRequest)?

    init(model: AppModel, defaults: UserDefaults) {
        self.model = model
        self.defaults = defaults
        enabled = prefs.get(PrefsRegistry.App.keepOnCharging) ?? false
        modelWatch = model.$connection.sink { [weak self] next in DispatchQueue.main.async { self?.attach(next) } }
    }

    /// The notes in app_settings, never backed up (KeepOnCharging.RESTORE_PREFIX and the scope).
    private final class NoteStore: KeepOnCharging.Store {
        let defaults: UserDefaults
        init(_ defaults: UserDefaults) { self.defaults = defaults }
        private var prefs: Prefs { Prefs(UserDefaultsPrefStorage(defaults)) }
        func read(_ profile: String) -> KeepOnCharging.Note? {
            guard let pref = PrefsRegistry.App.keepOnRestore(profile) else { return nil }
            return KeepOnCharging.Note.decode(prefs.get(pref).map { Array($0) })
        }
        func write(_ profile: String, _ note: KeepOnCharging.Note?) {
            guard let pref = PrefsRegistry.App.keepOnRestore(profile) else { return }
            if let note { prefs.set(pref, Set(note.encode())) } else { prefs.remove(pref) }
        }
    }

    private var prefs: Prefs { Prefs(UserDefaultsPrefStorage(defaults)) }
    private var connection: ScooterConnection? { model?.connection }
    func nowMono() -> Int64 { monoSource?() ?? model?.policyNowMs ?? SessionClock.continuousMs() }
    func nowWall() -> Int64 { wallSource?() ?? Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

    // MARK: the switch and the row

    /// setKeepOnEnabled: saved at once; turned off mid-charge, the next step restores the rider's value.
    func setEnabled(_ on: Bool) {
        prefs.set(PrefsRegistry.App.keepOnCharging, on)
        enabled = on
        observe()
    }

    /// keepOnOffered: the selected scooter's model (live while connected to it, saved offline) has the control.
    var offered: Bool {
        guard let d = model?.chargeAlerts.descriptor() else { return false }
        let decision = CapabilityResolver.decide(KeepOnCharging.feature, d, StatusFields.empty, nil)
        return KeepOnCharging.offered(decision, ModelRegistry.unconfirmed(d, KeepOnCharging.feature))
    }

    /// The simulation's own scope, else the connected scooter's id ("" with none).
    func scope() -> String {
        guard let c = connection else { return "" }
        if c.isSimulated { return KeepOnHub.simulationScope }
        return c.scooterID?.uuidString ?? ""
    }

    // MARK: following the connection

    private func attach(_ next: ScooterConnection?) {
        next?.onKeepOnFinished = { [weak self] session, outcome in self?.finished(session, outcome) }
        next?.onRiderChange = { [weak self] feature in self?.riderChanged(feature) }
        connectionWatch = next?.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.observe() } }
        timer?.invalidate()
        timer = next == nil ? nil : Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.observe() }
        observe()
    }

    /// The connected scooter's open session, nil otherwise.
    private func liveSession() -> Session? {
        guard let c = connection, c.phase == .ready, let s = c.session, s.state == .ready else { return nil }
        return s
    }

    /// A reading live by its own rule (BleController.liveNumber), else nil.
    private func live(_ s: Session, _ key: String) -> Double? {
        guard let m = s.telemetry.metric(key), let v = m.numericValue, v.isFinite,
              ReadingFreshness.live(m, linkUp: true, nowMs: s.runtime.nowMs) else { return nil }
        return v
    }

    /// keepOnCharging(): TRUE charging, FALSE not, nil while unknown or stale.
    private func charging(_ s: Session) -> Bool? {
        guard let v = live(s, "charging_state") else { return nil }
        return v == 1 ? true : v == 0 ? false : nil
    }

    /// keepOnValue(): the lock duration from a fresh status (any status while simulating), or nil.
    private func value(_ s: Session, simulated: Bool) -> Int? {
        let status = s.status
        let age = status.observedMs < 0 ? Int64.max : s.runtime.nowMs - status.observedMs
        if !simulated && age > CapabilityResolver.statusMaxAgeMs { return nil }
        return s.decision(KeepOnCharging.feature).current
    }

    /// BleController.locked(), by the newest lock report: the status read (0x70) or the scooter's push (0x90), whichever
    /// came last, as the lock bar shows it (#753 r1 F05; Android's reads the status only).
    private func locked(_ s: Session) -> Bool? { s.lastReported("lock", s.decision("lock")).map { $0 != 0 } }

    /// keepOnPercent and keepOnLimit, for KeepOnCharging.finished.
    private func finished(_ s: Session, _ charging: Bool?) -> Bool {
        // Java's Math.round: floor(x + 0.5).
        let level = live(s, "battery_percent").flatMap { $0 >= 0 && $0 <= 100 ? Int(($0 + 0.5).rounded(.down)) : nil }
        var limit: Int?
        if let l = live(s, "charge_limit_percent"), l >= 1, l <= 100, !ChargeAlertPolicy.offered(s.descriptor) {
            limit = Int((l + 0.5).rounded(.down))
        }
        return KeepOnCharging.finished(charging, level, limit)
    }

    /// keepOnConfirmed(): the connected scooter's lock duration control, as the write would be judged.
    private func confirmed(_ s: Session) -> Bool {
        KeepOnCharging.confirmed(s.decision(KeepOnCharging.feature), ModelRegistry.unconfirmed(s.descriptor, KeepOnCharging.feature))
    }

    /// observeKeepOn: every connection change and tick; raises, restores and settles notes for the connected scooter.
    func observe() {
        guard !stepping, let model, !model.stoppedForBackup else { return }
        stepping = true
        defer { stepping = false }
        var f = KeepOnCharging.Facts()
        f.profile = scope()
        let s = f.profile?.isEmpty == false ? liveSession() : nil
        if let s, s !== lastSession { lastSession = s; connectionNumber += 1 }
        f.connected = s != nil
        f.connection = connectionNumber
        f.enabled = enabled
        if let s, let c = connection {
            f.confirmed = confirmed(s)
            let admit = CapabilityResolver.admit(KeepOnCharging.feature, KeepOnCharging.raisedValue, s.descriptor, s.status, s.runtime)
            f.writable = s.pendingChange == nil && admit.available
            f.charging = charging(s)
            f.locked = locked(s)
            f.value = value(s, simulated: c.isSimulated)
            f.finished = finished(s, f.charging)
        }
        let step = keepOn.step(f, nowMono(), nowWall())
        if step.action != .none, let s, let c = connection { write(step.action, step.target, c, s) }
        objectWillChange.send()
    }

    /// BleController.setKeepOn: the lock duration only, origin AUTOMATIC_KEEP_ON, through the connection's gated change;
    /// confirmed only once the scooter's readback shows the value (or it already read so).
    private func write(_ action: KeepOnCharging.Action, _ target: Int, _ c: ScooterConnection, _ s: Session) {
        log.append((action == .raise ? "raise " : "restore ") + String(target))
        let connection = connectionNumber
        // In flight before the call: a change the session cancels inside it (its pump re-checks the gate) reaches
        // finished() before change returns, and is settled there (#753 r1 F06).
        flight = (s, action, target, connection)
        let request = changeSource?(c, target) ?? c.change(KeepOnCharging.feature, to: target, origin: .automaticKeepOn)
        switch request {
        case .sent: break
        case .alreadySet: flight = nil; completed(action, true, connection)
        case .refused, .invalid: flight = nil; completed(action, false, connection)
        }
    }

    /// A change of this connection's sessions finished: ours when it is the lock duration on the session we wrote to.
    private func finished(_ session: Session, _ outcome: ChangeOutcome) {
        guard let f = flight, f.session === session else { return }
        let feature: String?
        var confirmed = false
        switch outcome {
        case .confirmed(let name, let value): feature = name; confirmed = value == f.target
        case .rejected(let name, _), .acceptedUnreadable(let name), .notConfirmed(let name, _, _), .cancelled(let name, _): feature = name
        // A release (#744) is never the lock duration's.
        case .clockAccepted, .release: feature = nil
        }
        guard feature == KeepOnCharging.feature else { return }
        flight = nil
        // Cut by the link's end (Volt's own close or a loss): no answer from the scooter, not a failed try
        // (BleController's keepOnCut, KeepOnCharging.dropped).
        if session.state.isTerminal { keepOn.dropped(); observe(); return }
        completed(f.action, confirmed, f.connection)
    }

    private func completed(_ action: KeepOnCharging.Action, _ confirmed: Bool, _ connection: Int) {
        if action == .raise { keepOn.raised(confirmed) } else { keepOn.restored(confirmed, connection, nowMono(), nowWall()) }
        DispatchQueue.main.async { [weak self] in self?.observe() }
    }

    /// The rider changed the lock duration (Controls): their value wins for the rest of this charge.
    private func riderChanged(_ feature: String) {
        guard feature == KeepOnCharging.feature else { return }
        let here = scope()
        guard !here.isEmpty, let s = liveSession() else { return }
        keepOn.riderChanged(here, charging(s), nowWall())
        objectWillChange.send()
    }

    /// A scooter forgotten (or the simulation's scope): its note and its state go.
    func forget(_ scope: String) {
        if flight != nil && scope == self.scope() { flight = nil }
        keepOn.forget(scope)
        objectWillChange.send()
    }

    // MARK: the background stop (keepOnHolds)

    /// keepOnHolds: the restore after a complete charge is due or in flight on a link that's up, with no backup or
    /// restore running. A link that's up means Bluetooth is allowed on the iPhone.
    var holds: Bool {
        guard let model, !model.stoppedForBackup else { return false }
        let here = scope()
        guard !here.isEmpty else { return false }
        let linkUp = liveSession() != nil
        return KeepOnCharging.defersStop(keepOn.holdsSleep(here, connectionNumber, nowMono()), linkUp, linkUp, model.stoppedForBackup)
    }

    /// The hold's end on the work policy's clock (KeepOnCharging.holdEnd), 0 for none.
    var holdEnd: Int64 {
        let here = scope()
        return here.isEmpty ? 0 : keepOn.holdEnd(here)
    }

    // MARK: Home: the line and the suggestion

    /// keepOnBackToHours: while the selected scooter's raise is the pending restore, the hours Volt puts back.
    var backToHours: Int? {
        guard let model, let c = connection else { return nil }
        let here = c.isSimulated ? KeepOnHub.simulationScope : (model.activeScooter?.id.uuidString ?? "")
        guard !here.isEmpty, let rider = keepOn.riderValue(here) else { return nil }
        return KeepOnCharging.hours(rider)
    }

    /// keepOnSuggested: Home may show the one-time suggestion now.
    func suggested(minutesLeft: Double?) -> Bool {
        guard let s = liveSession(), let c = connection else { return false }
        let here = scope()
        let now = charging(s)
        let showing = tipShowing && here == tipScope && !enabled && now != false
        if !KeepOnCharging.tipMayShow(prefs.get(PrefsRegistry.App.keepOnTip), showing) { tipShowing = false; return false }
        if showing { return true }
        return KeepOnCharging.suggest(false, enabled, confirmed(s), now, locked(s), value(s, simulated: c.isSimulated), minutesLeft)
    }

    /// Home put the suggestion on screen: it has shown, once ever; it stays for this charge until it is answered.
    func tipOnScreen() {
        guard !tipShowing else { return }
        tipShowing = true
        tipScope = scope()
        if prefs.get(PrefsRegistry.App.keepOnTip) == nil { prefs.set(PrefsRegistry.App.keepOnTip, KeepOnCharging.tipShown) }
    }

    /// The suggestion answered (Turn on, or Not now): never again. Turn on flips the switch, which acts on this charge.
    func tipAnswered(turnOn: Bool) {
        prefs.set(PrefsRegistry.App.keepOnTip, KeepOnCharging.tipAnswered)
        tipShowing = false
        if turnOn { setEnabled(true) } else { objectWillChange.send() }
    }

    /// keepOnLockHours: the connected scooter's lock duration in hours, 0 while unknown.
    var lockHours: Int {
        guard let s = liveSession(), let c = connection, let v = value(s, simulated: c.isSimulated) else { return 0 }
        return KeepOnCharging.hours(v)
    }
}
