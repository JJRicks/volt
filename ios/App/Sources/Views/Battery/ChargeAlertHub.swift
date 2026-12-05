// Android's battery alerts in ScooterService (ensureAlertPolicy to chargeAlarmPlaying, updateChargeAlerts,
// deliverChargeAlert, alertNotice, alertPausedNotice, startChargeAlarm, stopChargeAlarm), driving VoltKit's
// ChargeAlertPolicy for the selected scooter. Nothing here sends anything to a scooter: it reads the session's charging
// state and battery percentage with their own freshness and the link, and posts notices 76 and 77 through Notices.
//
// Saved per scooter under Android's names: `charge_alerts_<id>` (the choices, carried by a backup) and
// `charge_alert_state_<id>` (the charge in progress, this phone only). A simulation never alerts or saves anything.
//
// iPhone differences (IOS-ANDROID-DIFFERENCES.md): the alarm is a time-sensitive notification with the default sound,
// posted again every ALARM_REPEAT_MS while it sounds (Android loops the alarm tone for ALARM_MS); iOS runs no timers
// in the background, so out of sight the watch, the repeats and the timeout run on each wake (a charging scooter's own
// reports wake Volt about once a second while the link is up). Because a suspended Volt can't post the paused notice at
// the reconnect window's end, it is planned with iOS for that moment and taken back when the link returns. A watch's
// start is saved beside Android's state (`charge_alert_watch_<id>`, this phone only), so a relaunch keeps its 12 hours.
// Out of sight with notifications off, an alert waits for Volt's next visit as its dialog (iOS would show and play
// nothing). Volt counts as in sight while inactive (Control Center over it), as Android's activity stays started.

import Combine
import Foundation
import UIKit
import VoltKit

final class ChargeAlertHub: ObservableObject {
    /// ScooterService.ALARM_MS: the alarm sounds for at most a minute.
    static let ALARM_MS: Int64 = 60_000
    /// How often the sounding alarm's notice sounds again (iOS plays a notification's sound once).
    static let ALARM_REPEAT_MS: Int64 = 10_000

    /// An alert as it fired (ScooterService.AlertShown): its words render when shown.
    struct Shown: Equatable {
        let event: ChargeAlertPolicy.Event
        let level: Int
        let percent: Int
        let scooter: String
        let scope: String
        /// When it fired (session clock), so a dialog closing clears only its own alert.
        var firedMono: Int64 = 0
        var title: String { ChargeAlertPolicy.alertTitle(event, level) }
        var text: String { ChargeAlertPolicy.alertText(event, scooter, percent) }
    }

    /// The selected scooter's choices (Settings.OFF without one).
    @Published private(set) var settings = ChargeAlertPolicy.Settings.OFF
    /// The sheet's choices while simulating (ChargeBar.simulatedAlert): kept in memory, never the real scooter's saved
    /// alerts; gone when the simulation ends.
    private var simulatedSettings: ChargeAlertPolicy.Settings?
    /// A charge alert is armed for this charge (chargeAlertWatching).
    @Published private(set) var watching = false
    /// The alarm sounds now (chargeAlarmPlaying).
    @Published private(set) var sounding = false
    /// An alert that fired in sight, for the root's dialog (pendingChargeAlert); the dialog clears it.
    @Published private(set) var pending: Shown?
    /// The alerts sheet, presented from the app's root over whatever shows (MainActivity.showChargeAlerts): from the
    /// Battery page's rows and from Home's Alerts quick action.
    @Published var sheetShown = false

    private weak var model: AppModel?
    private let defaults: UserDefaults
    private var policy: ChargeAlertPolicy?
    private var policyScope = ""
    private var updating = false
    /// chargeAlertHold() as the work policy last saw it.
    private(set) var held = false
    /// The last alert (alertShown) and whether Notify me keeps its notice after the alarm (alertNoticeKept).
    private(set) var shown: Shown?
    private var noticeKept = false
    /// When the alarm ends, and when its notice last sounded, on the session clock; 0 when silent.
    private var alarmEndMono: Int64 = 0
    private var alarmSoundedMono: Int64 = 0
    private var connectionWatch: AnyCancellable?, modelWatch: AnyCancellable?, noticeWatch: AnyCancellable?
    private var liveWatch: AnyCancellable?
    private var timer: Timer?
    private var lastVisible: Bool?
    /// The saved watch start as this process last saw the policy's (0: none seen yet, so a relaunch keeps the saved one).
    private var lastWatchWall: Int64 = 0
    /// The paused notice planned with iOS for this watch's reconnect deadline (monotonic), 0 for none.
    private var pausedPlanned: Int64 = 0
    /// Tests: the zone a planned notice's local time is in.
    var zoneSource: () -> TimeZone = { TimeZone.current }
    private var observers: [NSObjectProtocol] = []

    /// Tests: "Volt is on screen" (UIApplication's active state otherwise), and the clocks.
    var visibleSource: (() -> Bool)?
    var monoSource: (() -> Int64)?
    var wallSource: (() -> Int64)?

    init(model: AppModel, defaults: UserDefaults) {
        self.model = model
        self.defaults = defaults
        model.notices.alarmAction = { [weak self] scope, dismissed in self?.alarmAction(scope, dismissed) }
        // The Live Activity follows the watch and the alarm (its facts read them). Wired here, not in NoticeWiring: the
        // notices are built before this hub, and building it from there would build the notices again.
        liveWatch = objectWillChange.sink { [weak model] _ in model?.notices.live?.changed() }
        modelWatch = model.$connection.sink { [weak self] next in DispatchQueue.main.async { self?.attach(next) } }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.visibleChanged(true)
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.visibleChanged(false)
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: what the page, the root and the work policy read

    var visible: Bool { visibleSource?() ?? ChargeAlertHub.inSight(UIApplication.shared.applicationState) }
    /// Android's setVisible follows the activity's start and stop, so the notification shade over it leaves Volt in sight:
    /// here only the background is out of sight (inactive, under Control Center or a call banner, is in sight).
    static func inSight(_ state: UIApplication.State) -> Bool { state != .background }
    private var notices: Notices? { model?.notices }
    private var connection: ScooterConnection? { model?.connection }

    /// Android's chargeAlertsOffered(): the selected scooter's model has no charge limit of its own, judged on the live
    /// model while connected to it, else its saved model.
    var offered: Bool { ChargeAlertPolicy.offered(descriptor()) }
    /// The scooter they're for: the selected saved scooter (never a simulation).
    func scope() -> String { model?.activeScooter?.id.uuidString ?? "" }

    /// The live model while this scooter is connected (or the simulation's), else the saved scooter's.
    func descriptor() -> DeviceDescriptor? {
        if let c = connection, c.isSimulated { return c.session?.descriptor }
        guard let saved = model?.activeScooter else { return nil }
        if let c = connection, c.scooterID == saved.id, c.phase == .ready, let s = c.session, s.state == .ready { return s.descriptor }
        return DeviceDescriptor.of(serial: saved.serial, advertisedPid: saved.advertisedPid)
    }

    private var simulating: Bool { connection?.isSimulated == true }
    /// Android's alertNotificationsAllowed() / alertWatchAllowed(): Volt's notifications allowed.
    var notificationsAllowed: Bool { notices?.allowed ?? false }

    /// Android's chargeAlertHold(): a watched charge (bounded by the policy) or a sounding alarm keeps the connection.
    var hold: Bool {
        guard !simulating, let policy else { return false }
        return sounding || policy.watching() && notificationsAllowed
    }

    func nowMono() -> Int64 { monoSource?() ?? connection?.nowMs ?? SessionClock.continuousMs() }
    func nowWall() -> Int64 { wallSource?() ?? Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

    /// The battery percentage the watch last saw and whether it is fresh (the Live Activity's watch words).
    var watchPercent: (percent: Int?, fresh: Bool) { (policy?.percent(), policy?.percentFresh() ?? false) }

    /// The notices the sheet's permission line follows.
    var noticesForSheet: Notices? { notices }

    /// MainActivity.chargeAlertsShortcut and showChargeAlerts (Home's Alerts quick action, the rows): opens the sheet,
    /// or returns why not in Android's words (no scooter chosen; the resolver's reason where the model has its own
    /// charge limit or isn't identified).
    @discardableResult
    func showSheet() -> String? {
        guard model?.activeScooter != nil else { return L.alertChooseScooter }
        if let reason = missing() { return CapabilityResolver.text(reason) }
        sheetShown = true
        return nil
    }

    /// ChargeAlertPolicy.missing on this scooter's descriptor (ScooterService.chargeAlertsMissing); nil when offered.
    func missing() -> CapabilityResolver.Reason? {
        guard let d = descriptor() else { return .notConnected }
        if !d.simulated && d.pidSource == .none { return .modelNotIdentified }
        return ChargeAlertPolicy.offered(d) ? nil : .modelExcluded
    }

    // MARK: the owner's choices

    /// setChargeAlerts: saved per scooter at once; a level already passed this charge never alerts on saving.
    @discardableResult
    func set(_ next: ChargeAlertPolicy.Settings) -> Bool {
        // A simulated model with no charge limit offers the sheet: what it sets stays with the simulation (ChargeBar's
        // simulatedAlert), and the selected scooter's saved alerts are left as they are.
        if simulating {
            simulatedSettings = next
            update()
            return true
        }
        let here = scope()
        guard !here.isEmpty else { return false }
        ensurePolicy()
        if let pref = PrefsRegistry.App.chargeAlerts(here) { prefs.set(pref, next.encode()) }
        policy?.settings(next)
        // The charge alert off: a paused notice planned for its watch (by this run or an earlier one) goes too.
        if !next.charge { notices?.withdrawPlanned(.alertPaused, here) }
        saveState()
        if !next.alarm { stopAlarm() }
        update()
        return true
    }

    /// The simulation ended or changed model: its in-memory choices go with it (a new model starts from the selected
    /// scooter's, as ChargeBar's simulatedAlert is cleared when simulation stops).
    func simulationEnded() {
        guard simulatedSettings != nil else { return }
        simulatedSettings = nil
        update()
    }

    /// skipChargeAlert: no charge alert for the rest of this charge; the alert stays on for the next one.
    func skip() {
        ensurePolicy()
        guard let policy else { return }
        policy.skip()
        // A paused notice planned for this watch goes with it, also one an earlier run planned (#751 F07).
        notices?.withdrawPlanned(.alertPaused, policyScope)
        saveState()
        update()
    }

    /// Stop watching from the Live Activity after iOS ended Volt (a cold launch, before the watch has reattached): the
    /// skip goes on the saved charge, as Stop recording ends a recovered ride. False when no charge alert is due on it.
    func skipSaved() -> Bool {
        ensurePolicy()
        guard let policy, !simulating, policy.chargePending() else { return false }
        skip()
        return true
    }

    /// A watch of the saved charge may come back with the link (the Live Activity an earlier run left is kept for it):
    /// a charge alert due on it, on a model that offers alerts, notifications allowed (or not yet known at launch).
    var watchMayResume: Bool {
        ensurePolicy()
        guard let policy, !simulating, offered else { return false }
        let allowed = notices.map { !$0.known || $0.allowed } ?? false
        return allowed && policy.chargePending()
    }

    // MARK: following the connection

    private func attach(_ next: ScooterConnection?) {
        // Home's time to the alert level (ScooterService.chargeAlertEstimate), for the selected scooter's own choices.
        next?.chargeAlertLevel = { [weak self] soc in
            guard let self, !self.simulating else { return nil }
            return ChargeAlertPolicy.countdownLevel(self.offered, self.settings, soc)
        }
        connectionWatch = next?.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
        timer?.invalidate()
        timer = next == nil ? nil : Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.update() }
        update()
    }

    private var prefs: Prefs { Prefs(UserDefaultsPrefStorage(defaults)) }

    /// ensureAlertPolicy: the selected scooter's policy, from its saved choices and charge state.
    private func ensurePolicy() {
        let id = scope()
        if id == policyScope && (policy != nil || id.isEmpty) { return }
        policyScope = id
        guard !id.isEmpty else { policy = nil; return }
        let choices = PrefsRegistry.App.chargeAlerts(id).flatMap { prefs.get($0) }
        let state = PrefsRegistry.App.chargeAlertState(id).flatMap { prefs.get($0) }
        let made = ChargeAlertPolicy(ChargeAlertPolicy.Settings.decode(choices), ChargeAlertPolicy.State.decode(state))
        // The saved watch start, only for the charge it was saved with (its start level); anything else is dropped.
        // A start saved by an earlier build as a bare number belonged to the charge then in progress: it's read as that
        // charge's (the saved state's start level), and saved again in today's form when the watch takes it up.
        if let saved = ChargeAlertHub.savedWatch(defaults.object(forKey: ChargeAlertHub.watchKey(id)), legacyStart: made.sessionStart) {
            made.restoreWatch(sinceWall: saved.since, sessionStart: saved.start)
        }
        policy = made
        lastWatchWall = 0
        pausedPlanned = 0
        // An alert kept for this visit (out of sight with notifications off) outlives the process that fired it.
        if pending == nil, let kept = ChargeAlertHub.savedPending(defaults.string(forKey: ChargeAlertHub.pendingKey(id)), scope: id) {
            pending = kept
        }
    }

    /// iPhone only: when the watch of the charge in progress began (wall ms) and that charge's start level
    /// ("<since>;<start>"), beside Android's charge_alert_state.
    static func watchKey(_ id: String) -> String { "charge_alert_watch_" + id }
    static func savedWatch(_ text: String?) -> (since: Int64, start: Int)? {
        guard let parts = text?.split(separator: ";"), parts.count == 2, let since = Int64(parts[0]), let start = Int(parts[1]),
              since > 0 else { return nil }
        return (since, start)
    }
    /// The stored value as saved by this build ("<since>;<start>"), or by an earlier one (a bare wall-ms number, saved as
    /// a number or as text), which is taken as the charge in progress's (`legacyStart`; none without one).
    static func savedWatch(_ stored: Any?, legacyStart: Int?) -> (since: Int64, start: Int)? {
        if let text = stored as? String, text.contains(";") { return savedWatch(text) }
        guard let legacyStart else { return nil }
        let since: Int64?
        if let number = stored as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { since = number.int64Value }
        else if let text = stored as? String { since = Int64(text) }
        else { since = nil }
        guard let since, since > 0 else { return nil }
        return (since, legacyStart)
    }

    /// iPhone only: the alert kept for Volt's next visit (out of sight with notifications off), until its dialog closes.
    static func pendingKey(_ id: String) -> String { "charge_alert_pending_" + id }
    static func encodePending(_ a: Shown) -> String {
        let fields: [String: Any] = ["event": a.event.rawValue, "level": a.level, "percent": a.percent, "scooter": a.scooter]
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    static func savedPending(_ text: String?, scope: String) -> Shown? {
        guard let data = text?.data(using: .utf8), let f = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = f["event"] as? String, let event = ChargeAlertPolicy.Event(rawValue: raw),
              let level = f["level"] as? Int, let percent = f["percent"] as? Int, let scooter = f["scooter"] as? String else { return nil }
        return Shown(event: event, level: level, percent: percent, scooter: scooter, scope: scope)
    }

    private func saveState() {
        guard let policy, !policyScope.isEmpty else { return }
        // The watch's start, with its charge: saved when a watch begins; removed when it ends, and whenever no watch
        // holds and no restored start waits (Stop watching, an alert, the alert off, the charge's end: #751 F04/F10/F11).
        let wall = policy.watchWall, key = ChargeAlertHub.watchKey(policyScope)
        if wall != 0 {
            if wall != lastWatchWall, let start = policy.sessionStart { defaults.set("\(wall);\(start)", forKey: key) }
        } else if !policy.watchRestorePending && defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
        lastWatchWall = wall
        guard policy.takeDirty(), let pref = PrefsRegistry.App.chargeAlertState(policyScope) else { return }
        prefs.set(pref, policy.state.encode())
    }

    /// The link as the policy sees it (ScooterService.updateChargeAlerts): CONNECTED to this scooter, RECONNECTING after a
    /// loss being retried, else LOST.
    private func link(_ here: String) -> ChargeAlertPolicy.Link {
        guard let c = connection, c.scooterID?.uuidString == here else { return .lost }
        switch c.phase {
        case .ready: return c.session?.state == .ready ? .connected : .reconnecting
        case .searching, .connecting, .reconnecting, .checkingOwner, .opening: return .reconnecting
        default: return .lost
        }
    }

    /// updateChargeAlerts: every reading, connection change and two-second tick (each wake out of sight).
    func update() {
        guard !updating, let model else { return }
        updating = true
        defer { updating = false }
        ensurePolicy()
        let here = scope()
        if let policy {
            let offered = self.offered
            if model.activeScooter == nil || simulating || !policy.settings.any() || !offered {
                policy.idle()
            } else {
                let l = link(here)
                // This scooter's readings, live or not: each carries its own time, and the policy judges freshness.
                let t = connection?.scooterID?.uuidString == here ? connection?.session?.telemetry : nil
                let state = t?.metric("charging_state"), soc = t?.metric("battery_percent")
                let event = policy.step(nowMono(), nowWall(), true, visible || notificationsAllowed, l,
                                        state?.numericValue, state?.updatedMs ?? 0, soc?.numericValue, soc?.updatedMs ?? 0)
                saveState()
                if event != .none { deliver(event, here) }
                planPaused(here, event: event)
            }
        }
        // The alarm's timeout and its repeats run here (each wake).
        if sounding {
            let now = nowMono()
            if now >= alarmEndMono { stopAlarm() }
            else if now - alarmSoundedMono >= ChargeAlertHub.ALARM_REPEAT_MS { soundAgain(now) }
        }
        if !simulating { simulatedSettings = nil }
        let nextSettings = (simulating ? simulatedSettings : nil) ?? policy?.settings ?? .OFF
        if settings != nextSettings { settings = nextSettings }
        let nextWatching = !simulating && (policy?.watching() ?? false)
        if watching != nextWatching { watching = nextWatching }
        let nextHeld = hold
        if nextHeld != held {
            held = nextHeld
            if nextHeld { notices?.withdraw(.alertPaused, here) }
            model.applyWorkPolicy()
        }
    }

    /// deliverChargeAlert: in sight a dialog (and the alarm, if chosen); out of sight the alert notice and/or the alarm.
    private func deliver(_ event: ChargeAlertPolicy.Event, _ here: String) {
        // The scooter's name as Volt shows it (Android's profile name, or its default name's words).
        let name = model.flatMap { m in m.activeScooter.map(m.displayName) } ?? ""
        if event == .paused || event == .timeLimit {
            // A paused notice planned for this moment is iOS's to show (it may have already): not posted twice. A
            // definite loss before then (Bluetooth off) is posted now, in place of the planned one (#751 F05).
            if event == .paused && pausedPlanned > 0 {
                if nowMono() >= pausedPlanned { return }
                notices?.withdrawPlanned(.alertPaused, here)
            }
            // The time limit reached in the reconnect window: the planned paused notice goes first, and the time-limit
            // notice posted in its place stays (planPaused leaves it: #753 r1 F03).
            if event == .timeLimit && pausedPlanned > 0 { notices?.withdrawPlanned(.alertPaused, here) }
            if !visible {
                notices?.post(NoticeRequest(kind: .alertPaused, scope: here, title: ChargeAlertPolicy.alertTitle(event, 0),
                                            body: ChargeAlertPolicy.alertText(event, name, 0)))
            }
            return
        }
        guard let policy else { return }
        let choice = policy.settings
        let level = event == .low ? choice.lowBelow : event == .full ? 100 : choice.chargeAt
        let alert = Shown(event: event, level: level, percent: policy.percent() ?? level, scooter: name, scope: here,
                          firedMono: nowMono())
        shown = alert
        // Out of sight with Volt's notifications off, neither the notice nor the alarm (a notification here) reaches the
        // rider: the alert waits for Volt's next visit, as its dialog, instead of being spent.
        if !visible && !notificationsAllowed {
            pending = alert
            // Kept until its dialog closes, even if iOS ends Volt first (#751 F06).
            defaults.set(ChargeAlertHub.encodePending(alert), forKey: ChargeAlertHub.pendingKey(here))
            return
        }
        if choice.alarm { startAlarm() }
        // In sight: Volt's dialog; the alarm is the sounding notice's sound alone (the system center shows no banner
        // for it while Volt is in front), taken back when the alarm ends.
        if visible {
            pending = alert
            // Riding mode open: its banner takes the alert instead of the dialog (MainActivity.maybeShowChargeAlert).
            if ridingOpen() { _ = showInRiding() }
            if sounding { alertNotice(keep: false) }
            return
        }
        if choice.notify || sounding { alertNotice(keep: choice.notify) }
    }

    /// Notice 77 planned with iOS for the reconnect window's end while out of sight (a suspended Volt can't post it
    /// then), and taken back when the link returns or the watch ends some other way. Volt posts nothing more at that
    /// moment (deliver). In sight nothing is planned: the paused notice is for when Volt isn't on screen.
    private func planPaused(_ here: String, event: ChargeAlertPolicy.Event) {
        let deadline: Int64 = !visible ? (policy?.pausedDeadline() ?? 0) : 0
        guard deadline != pausedPlanned else { return }
        if deadline > 0 {
            // A deadline already due isn't planned: the policy's paused event posts it at once.
            let wall: Int64 = nowWall() + (deadline - nowMono())
            guard wall > nowWall(), notificationsAllowed else { return }
            let name = model.flatMap { m in m.activeScooter.map(m.displayName) } ?? ""
            var r = NoticeRequest(kind: .alertPaused, scope: here, title: ChargeAlertPolicy.alertTitle(.paused, 0),
                                  body: ChargeAlertPolicy.alertText(.paused, name, 0))
            r.at = MaintenanceNotices.fields(wall, zone: zoneSource())
            notices?.plan(r)
        } else if event == .timeLimit && !visible {
            // The time-limit notice deliver() has just posted carries the paused notice's id, and deliver() took the
            // planned one back first: the posted one stays (#753 r1 F03).
        } else if event != .paused {
            // The link came back (or the watch ended otherwise): the planned notice goes, and one iOS already showed
            // for a reconnect after the deadline goes too (#751 F08).
            notices?.withdraw(.alertPaused, here)
        }
        pausedPlanned = deadline
    }

    /// alertNotice: notice 76, time-sensitive with the sound while the alarm sounds (carrying Stop), else active and
    /// silent; with Notify me off it is only the alarm's and goes when the alarm ends.
    private func alertNotice(keep: Bool) {
        noticeKept = keep
        guard let alert = shown, keep || sounding else { return }
        var r = NoticeRequest(kind: .chargeAlert, scope: alert.scope, title: alert.title, body: alert.text)
        r.level = sounding ? .timeSensitive : .active
        r.sound = sounding
        notices?.post(r)
        if sounding { alarmSoundedMono = nowMono() }
    }

    /// The sounding alarm's notice again, so it sounds again (posting the same request twice is a no-op).
    private func soundAgain(_ now: Int64) {
        guard let alert = shown else { return }
        notices?.withdrawShowing(.chargeAlert, alert.scope)
        alertNotice(keep: noticeKept)
        alarmSoundedMono = now
    }

    /// startChargeAlarm: for at most ALARM_MS; never twice at once.
    private func startAlarm() {
        guard !sounding else { return }
        sounding = true
        let now = nowMono()
        alarmEndMono = now + ChargeAlertHub.ALARM_MS
        alarmSoundedMono = now
    }

    /// stopChargeAlarm: Stop, the timeout, the swipe, Volt coming to the front, the in-app dialog or the alarm switched
    /// off. Notify me keeps the notice, silent, if it still shows; alarm only removes it.
    func stopAlarm() {
        guard sounding else { return }
        sounding = false
        alarmEndMono = 0
        alarmSoundedMono = 0
        if let alert = shown, notices?.showing[NoticeRequest.id(.chargeAlert, alert.scope)] != nil {
            if noticeKept { alertNotice(keep: true) } else { notices?.withdraw(.chargeAlert, alert.scope) }
        }
        update()
    }

    /// The notice's Stop (dismissed false) or its swipe (dismissChargeAlert: gone, kept or not).
    private func alarmAction(_ scope: String, _ dismissed: Bool) {
        if dismissed {
            noticeKept = false
            notices?.withdraw(.chargeAlert, scope)
        }
        stopAlarm()
    }

    /// The in-app dialog closed (MainActivity.maybeShowChargeAlert's dismiss): the alert is shown and the alarm ends.
    /// Only the alert that dialog showed: a newer one waiting behind it stays, with its alarm (nil: whatever waits).
    func dialogClosed(_ alert: Shown? = nil) {
        guard alert == nil || pending == alert else { return }
        if let closed = pending { defaults.removeObject(forKey: ChargeAlertHub.pendingKey(closed.scope)) }
        pending = nil
        stopAlarm()
    }

    /// Volt came to the front (ScooterService.setVisible): the alarm ends, a paused or timed-out watch may hold again,
    /// and the paused notice goes.
    func visibleChanged(_ nowVisible: Bool) {
        defer { lastVisible = nowVisible }
        guard nowVisible, lastVisible != true else { update(); return }
        stopAlarm()
        policy?.resume()
        let here = scope()
        if !here.isEmpty { notices?.withdraw(.alertPaused, here) }
        update()
    }

    // MARK: riding mode's banner (ScooterService.showChargeAlertInRiding, ridingAlert, closeRidingAlert, ridingModeClosed)

    /// Whether riding mode is open now (RidingHost sets it).
    var ridingOpen: () -> Bool = { false }
    private var riding: Shown?
    private var ridingSeen = RidingAlert.Seen()
    private var ridingSounded = false, ridingOnScreen = false
    private(set) var ridingAlertId: Int64 = 0

    /// Riding mode takes the pending alert as its banner instead of a dialog; a newer alert replaces the one showing.
    /// False with none pending.
    @discardableResult
    func showInRiding() -> Bool {
        guard let alert = pending else { return false }
        pending = nil
        riding = alert
        ridingSeen = RidingAlert.Seen()
        ridingSounded = sounding
        ridingOnScreen = false
        ridingAlertId += 1
        return true
    }

    /// The banner put this alert on screen: from now on leaving riding mode counts it as shown.
    func ridingAlertOnScreen(_ id: Int64) { if riding != nil && id == ridingAlertId { ridingOnScreen = true } }

    /// The banner's alert while it shows, else nil; one whose time has passed is dropped, so it never shows again.
    /// inView: no sheet of Volt's covers riding mode; only that time counts toward a silent banner's ten seconds.
    func ridingAlert(_ nowMs: Int64, inView: Bool) -> RidingAlert? {
        guard let alert = riding else { return nil }
        let shown = RidingAlert(event: alert.event, level: alert.level, id: ridingAlertId, seenMs: ridingSeen.tick(nowMs, inView: inView),
                                sounded: ridingSounded, text: alert.text)
        if shown.shown(sounding: sounding) { return shown }
        riding = nil
        return nil
    }

    /// Stop sound or close: the banner goes and the alarm ends; a close meant for an older banner leaves a newer one.
    func closeRidingAlert(_ id: Int64) {
        guard riding != nil, id == ridingAlertId else { return }
        riding = nil
        stopAlarm()
    }

    /// Riding mode closed with its banner up (RidingAlert.leave): a sounding alarm keeps its timeout with Stop on its
    /// notice (or stops where notices aren't allowed); a silent alert the banner showed counts as shown; one never seen
    /// goes back to Volt's usual path, the dialog in view or the alert notice out of view.
    func ridingModeClosed() {
        let held = riding
        let unseen = held != nil && !ridingOnScreen
        riding = nil
        let leave = RidingAlert.leave(held: held != nil, unseen: unseen, sounding: sounding, visible: visible, notify: settings.notify,
                                      noticesAllowed: notices?.allowed ?? false)
        switch leave {
        case .NOTICE: alertNotice(keep: false)
        case .STOP: stopAlarm()
        case .POST where held == shown: alertNotice(keep: true)
        case .NOTHING: break
        default: if pending == nil { pending = held }
        }
    }

    #if DEBUG
    /// Renders: an alert firing in sight while riding mode is open (its banner), silent or with the alarm sounding (no
    /// notice, no sound).
    func renderRidingAlert(_ event: ChargeAlertPolicy.Event, level: Int, sounding: Bool) {
        pending = Shown(event: event, level: level, percent: level, scooter: "", scope: scope(), firedMono: nowMono())
        if sounding { startAlarm() } else { stopAlarm() }
    }

    /// Renders: the alert at the chosen level as it fires in sight, the alarm sounding (no notice, no sound).
    func renderAlert(name: String) {
        let here = scope()
        pending = Shown(event: .charge, level: settings.chargeAt, percent: settings.chargeAt, scooter: name, scope: here,
                        firedMono: nowMono() + 1)
        sounding = settings.alarm
    }
    #endif

    /// The rider tapped Notify me on: iOS's prompt, the first time only (as Android's alerts ask).
    func askForNotifications() { notices?.askFromTap { [weak self] _ in self?.update() } }
}
