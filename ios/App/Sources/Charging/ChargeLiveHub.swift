// Android's Live charging in ScooterService (chargeLiveEnabled to chargeLiveDoneNotice: armChargeLive, chargeLiveOpened,
// restoreChargeLiveStopped, saveChargeLiveStopped, stopChargeLive, updateChargeLive, chargeLiveShown, chargeLiveState,
// chargeLiveStopped), driving VoltKit's ChargeLiveHold, ChargeLiveState and ChargeLiveUpdate for the selected scooter.
// The card itself is the Live Activity's charging form (LiveActivity/LiveActivities.swift reads `card()`).
//
// Nothing here sends anything to a scooter: holding only keeps the battery reads Volt already makes (the hold is one
// of WorkReasons, so the link stays up out of sight), and Disconnect only ends Volt's own hold.
//
// Saved under Android's keys: `charge_live_enabled` (on by default), `charge_live_lock_detail`, `charge_live_chip`
// (carried by a backup) and `charge_live_stopped` (this phone only: each scooter's Disconnect, JSON as Android's).
//
// iPhone differences (live-charging-STATE.md): the card shows only where iOS allows Volt's Live Activities (Android: where
// notifications are allowed); out of sight the hold steps on each wake (a charging scooter's own reports wake Volt about
// once a second while the link is up), and its time windows on a scheduled check that runs at the next wake.

import Combine
import Foundation
import UIKit
import VoltKit

final class ChargeLiveHub: ObservableObject {
    /// The card's one action (ScooterService.STOP_CHARGE_LIVE): Disconnect, Volt's hold ends; no scooter command.
    static let stopAction = "stop_charge_live"

    /// What the card shows now, as the Live Activity draws it.
    struct Card {
        let live: ChargeLiveState
        let words: ChargeLiveUpdate.Words
        let bar: ChargeLiveUpdate
        /// A charge recording's card (its action is the recording's Stop, not Disconnect).
        let recording: Bool
    }

    let hold = ChargeLiveHold()
    /// chargeLiveHold() as the work policy last saw it.
    @Published private(set) var held = false

    private weak var model: AppModel?
    private let defaults: UserDefaults
    private var updating = false
    private var restored = false
    private var savedKey: [String]?
    /// The last level and limit the card saw, for "Last seen" while out of reach, and the scooter they're from.
    private var cachePercent: Int?, cacheLimit: Int?
    private var cacheProfile: String?
    /// When the current hold armed, on the battery alerts' clock, to tell this charge's alert from an older one.
    private var armedAlertMono: Int64 = 0
    private var checkToken = 0
    private var watches: [AnyCancellable] = []
    private var connectionWatch: AnyCancellable?
    private var observer: NSObjectProtocol?
    /// Background time held while a short end (the 18 s reconnect window, the 5 s charger-off window) is pending out of
    /// sight; its release.
    private var releaseBackgroundTime: (() -> Void)?
    /// iOS's background time (AppModel.holdBackgroundTime, as a ride's countdown takes it): lets the check run while Volt
    /// would otherwise be suspended. Tests stand in for it.
    lazy var backgroundTime: () -> ((@escaping () -> Void) -> (() -> Void)?)? = { [weak self] in self?.model?.holdBackgroundTime }
    /// The longest a pending end may be ahead for background time to be taken for it (iOS gives about 30 s).
    static let backgroundWindowMs: Int64 = 30_000

    /// Tests: the clocks, "Volt is on screen", whether iOS allows Volt's Live Activities, and the delayed check.
    var monoSource: (() -> Int64)?
    var wallSource: (() -> Int64)?
    var visibleSource: (() -> Bool)?
    var allowedSource: (() -> Bool)?
    var after: ((Int64, @escaping () -> Void) -> Void)?

    init(model: AppModel, defaults: UserDefaults) {
        self.model = model
        self.defaults = defaults
        watches = [model.$connection.sink { [weak self] next in DispatchQueue.main.async { self?.attach(next) } },
                   model.chargeSchedule.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } },
                   objectWillChange.sink { [weak model] _ in model?.notices.live?.changed() }]
        // Volt in front (ScooterService.applyVisibility(true)): the hold ends and this scooter's Disconnect is over.
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                          queue: .main) { [weak self] _ in self?.opened() }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    // MARK: the owner's choices (Scooter › Battery › Live charging)

    private var prefs: Prefs { Prefs(UserDefaultsPrefStorage(defaults)) }

    /// On by default (owner, Q45 A).
    var enabled: Bool {
        get { prefs.get(PrefsRegistry.App.chargeLiveEnabled) ?? true }
        set {
            prefs.set(PrefsRegistry.App.chargeLiveEnabled, newValue)
            objectWillChange.send()
            update()
        }
    }
    /// How much of the card the lock screen shows (Details by default, Q46 B).
    var detail: ChargeLiveState.Detail {
        get { ChargeLiveState.Detail.of(prefs.get(PrefsRegistry.App.chargeLiveLockDetail)) }
        set { prefs.set(PrefsRegistry.App.chargeLiveLockDetail, newValue.id); objectWillChange.send() }
    }
    /// What the Dynamic Island's compact form shows (Android 16's chip): the level, or the finish time.
    var chip: ChargeLiveState.Chip {
        get { ChargeLiveState.Chip.of(prefs.get(PrefsRegistry.App.chargeLiveChip)) }
        set { prefs.set(PrefsRegistry.App.chargeLiveChip, newValue.id); objectWillChange.send() }
    }
    /// The card can show: iOS allows Volt's Live Activities (Android's liveNoticeAllowed: notifications on).
    var allowed: Bool { allowedSource?() ?? (model?.notices.live?.center.enabled ?? false) }

    // MARK: what the work policy and the card read

    private var connection: ScooterConnection? { model?.connection }
    private var simulating: Bool { connection?.isSimulated == true }
    var visible: Bool { visibleSource?() ?? (UIApplication.shared.applicationState == .active) }
    func nowMono() -> Int64 { monoSource?() ?? connection?.nowMs ?? SessionClock.continuousMs() }
    func nowWall() -> Int64 { wallSource?() ?? Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
    private var profileID: String? { model?.activeScooter?.id.uuidString }

    /// chargeLiveHold(): Live charging holds the connection now. Without a card nothing holds: the owner would have no
    /// Disconnect.
    var holding: Bool { !simulating && hold.active && allowed }

    /// chargeLiveFacts(): the battery reads Volt already makes, as the hold sees them: fresh and from the selected
    /// scooter, else nil.
    func facts() -> ChargeLiveHold.Facts {
        let profile = profileID
        var connected = false
        var charging: Bool?, percent: Int?, cap: Int?
        if let c = connection, !c.isSimulated, let p = profile, c.scooterID?.uuidString == p, c.phase == .ready, let s = c.session {
            connected = true
            let now = c.nowMs
            func live(_ key: String) -> Double? {
                guard let m = s.telemetry.metric(key), let v = m.numericValue, v.isFinite, m.updatedMs > 0, now >= m.updatedMs,
                      now - m.updatedMs <= ChargeAlertPolicy.FRESH_MS else { return nil }
                return v
            }
            let state = live("charging_state"), soc = live("battery_percent"), limitNow = live("charge_limit_percent")
            // A model without a native charge limit charges to full; its charge limit reading, if any, isn't one.
            let target: Double? = limitNow == nil || ChargeAlertPolicy.offered(s.descriptor) ? nil : limitNow
            if let state, state == 0 || state == 1 { charging = state == 1 }
            if let soc, soc >= 0, soc <= 100 { percent = Int((soc + 0.5).rounded(.down)) }
            if let target, target >= 1, target <= 100 { cap = Int((target + 0.5).rounded(.down)) }
        }
        return ChargeLiveHold.Facts(enabled: enabled, connected: connected, charging: charging, scheduled: scheduled(),
                                    percent: percent, limit: cap, profile: profile)
    }

    /// chargeLiveScheduled(): a Volt charge schedule starts within the hold limit, or just started.
    private func scheduled() -> Bool {
        guard let plan = model?.chargeSchedule.view else { return false }
        let now = nowWall()
        return (plan.doneByEnabled || plan.manualEnabled) && plan.startWallMs > 0
            && now < plan.startWallMs + ChargeScheduleController.START_GRACE_MS && plan.startWallMs - now <= ChargeLiveHold.HOLD_MS
    }

    // MARK: arming and ending

    /// armChargeLive: the owner is leaving Volt (still in front, so the card can start): the hold arms only now, and
    /// only from what is true now (owner, Q45 A and Q47).
    func leaving() {
        guard let model, !simulating else { hold.shown(); return }
        restoreStopped()
        let f = facts()
        if hold.leave(nowMono(), f) { armedAlertMono = model.chargeAlerts.nowMono() }
        saveStopped()
        update()
    }

    /// chargeLiveOpened: Volt is in front: the hold ends, and the selected scooter's Disconnect is over (owner, 2026-11-06).
    func opened() {
        guard !simulating else { hold.shown(); update(); return }
        restoreStopped()
        hold.opened(profileID)
        saveStopped()
        update()
    }

    /// stopChargeLive: Disconnect on the card. Volt's own hold and card end; nothing is sent to the scooter. It doesn't
    /// arm again for the rest of this charge, for this scooter (owner: until Volt is opened again).
    func stop() {
        restoreStopped()
        let f = facts()
        let pct: Int? = f.percent ?? (f.profile == cacheProfile ? cachePercent : nil)
        hold.stop(pct, profile: f.profile, nowMono: nowMono())
        saveStopped()
        update()
    }

    private func attach(_ next: ScooterConnection?) {
        connectionWatch = next?.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
        update()
    }

    /// updateChargeLive: every reading, connection change and scheduled check: steps the hold; the card follows.
    func update() {
        guard !updating, let model else { return }
        updating = true
        defer { updating = false }
        restoreStopped()
        let now = nowMono()
        let f = facts()
        if f.profile != cacheProfile { cacheProfile = f.profile; cachePercent = nil; cacheLimit = nil }
        if let p = f.percent { cachePercent = p }
        if f.connected { cacheLimit = f.limit }
        let end = hold.step(now, f)
        saveStopped()
        if end == .finished { doneNotice(f) }
        scheduleCheck(now)
        holdBackground(now)
        let next = holding
        if next != held {
            held = next
            model.applyWorkPolicy()
        }
        model.notices.live?.changed()
    }

    /// The reconnect window, the charger-off window and the hold limit pass without a new reading: a check then. Out
    /// of sight the check runs inside background time (holdBackground), so a scooter that switched itself off at full
    /// ends the card 18 s later (Android's updateChargeLive on its handler), not when Volt next wakes.
    private func scheduleCheck(_ now: Int64) {
        checkToken += 1
        let due = hold.nextCheck
        guard due > 0 else { return }
        let token = checkToken
        let wait = Swift.max(250, due - now)
        let run: () -> Void = { [weak self] in
            guard let self, self.checkToken == token else { return }
            self.update()
            // Out of sight nothing else drains the main queue for the card: it follows now.
            self.model?.notices.live?.refresh()
        }
        if let after { after(wait, run) } else { DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(wait)), execute: run) }
    }

    /// Takes background time while a short end is pending out of sight, and lets it go otherwise (or when iOS ends it:
    /// the check runs then, a little early, and nothing is left waiting).
    private func holdBackground(_ now: Int64) {
        let due = hold.nextCheck
        let want = hold.active && !visible && due > 0 && due - now <= ChargeLiveHub.backgroundWindowMs
        if want, releaseBackgroundTime == nil, let take = backgroundTime() {
            releaseBackgroundTime = take { [weak self] in
                self?.releaseBackgroundTime = nil
                self?.update()
            }
        } else if !want, let release = releaseBackgroundTime {
            releaseBackgroundTime = nil
            release()
        }
    }

    /// chargeLiveDoneNotice: charging finished at its target out of sight: one quiet notice (Android's 79), unless a
    /// battery alert already said so for this charge.
    private func doneNotice(_ f: ChargeLiveHold.Facts) {
        guard let model, !visible else { return }
        let level = f.limit.map { $0 < 100 ? $0 : 100 } ?? 100
        if announced(level, f.profile) { return }
        let title = level >= 100 ? TextCatalog.string("charging_alert_title_full")
            : TextCatalog.string("charging_alert_title_charged", String(level))
        let name = model.activeScooter.map(model.displayName) ?? TextCatalog.string("service_notice_scooter")
        // Each charge's notice posts, as Android's 79 posts again: the last one, still showing, is taken back first.
        model.notices.withdrawShowing(.chargeLive, f.profile)
        model.notices.post(NoticeRequest(kind: .chargeLive, scope: f.profile, title: title, body: name))
    }

    /// doneAnnounced: a battery alert for this scooter's finish, fired during this hold and still showing.
    private func announced(_ level: Int, _ profile: String) -> Bool {
        guard let model, let shown = model.chargeAlerts.shown else { return false }
        let showing = model.notices.showing[NoticeRequest.id(.chargeAlert, shown.scope)] != nil
        return ChargeLiveHold.alreadyAnnounced(fullAlert: shown.event == .full, chargeAlert: shown.event == .charge, alertLevel: shown.level,
                                               doneLevel: level, sameScooter: shown.scope == profile,
                                               thisCharge: armedAlertMono > 0 && shown.firedMono >= armedAlertMono, showing: showing)
    }

    // MARK: the Disconnects that still count, kept on this phone

    /// restoreChargeLiveStopped: once per run, the Stops an earlier run stored.
    private func restoreStopped() {
        guard !restored else { return }
        restored = true
        let nowWall = nowWall(), nowMono = nowMono()
        if let text = prefs.get(PrefsRegistry.App.chargeLiveStopped), let data = text.data(using: .utf8),
           let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (id, value) in stored {
                guard let stop = value as? [String: Any], let wall = (stop["wall"] as? NSNumber)?.int64Value else { continue }
                let best = (stop["best"] as? NSNumber)?.intValue ?? -1
                // A damaged wall time far from now never traps at launch: Java's subtraction wraps to an age
                // restoreStopped refuses, so an overflow is no Stop here either.
                let (age, overflow) = nowWall.subtractingReportingOverflow(wall)
                if overflow { continue }
                hold.restoreStopped(id, best: best, ageMs: age, nowMono: nowMono)
            }
        }
        saveStopped()
    }

    /// saveChargeLiveStopped: the Stops that still count, or none; written only when they changed.
    private func saveStopped() {
        guard restored else { return }
        let stopped = hold.stopped(nowMono())
        let key = stopped.flatMap { [$0.profile, String($0.best)] }
        if key == savedKey { return }
        savedKey = key
        guard !stopped.isEmpty else { defaults.removeObject(forKey: PrefsRegistry.App.chargeLiveStopped.name); return }
        let nowWall = nowWall()
        var out: [String: Any] = [:]
        for s in stopped { out[s.profile] = ["best": s.best, "wall": nowWall - s.ageMs] }
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        prefs.set(PrefsRegistry.App.chargeLiveStopped, text)
    }

    // MARK: the card

    /// alertWatchShown(): the connection notice is showing the watched charge (nothing higher-ranked is running).
    private func alertWatchShown(_ model: AppModel) -> Bool {
        let a = model.chargeAlerts
        return a.hold && a.watching && !a.sounding && !model.chargeSchedule.holding && !model.charges.recording && !model.rides.recording
    }

    /// chargeLiveShown(): the card is the activity's form: during a charge recording (owner, Q48 A), or while the hold
    /// runs and nothing ranked above it shows (a ride, measuring, a schedule test, a sounding alarm, a watched alert).
    func cardShown() -> Bool {
        guard let model, !simulating else { return false }
        return ChargeLiveHold.cardShown(chargeRecording: model.charges.recording, scheduleTest: model.chargeSchedule.view?.testPhase != nil,
                                        rideOrSaving: model.rides.recording, measuring: model.chargeSchedule.measuring,
                                        alarm: model.chargeAlerts.sounding, alertWatch: alertWatchShown(model), hold: holding)
    }

    /// The card now, or nil when it isn't the activity's form.
    func card() -> Card? {
        guard cardShown(), let model else { return nil }
        let live = state()
        let recording = model.charges.recording
        let a = model.charges.active
        let stopped = recording && ChargeLiveUpdate.recordingStopped(chargerPaused: a?.chargerPaused ?? false, schedulePaused: a?.paused ?? false,
                                                                    kind: live.kind)
        let title = TextCatalog.string(a?.recovering == true ? "service_notice_charge_reconnecting" : "service_notice_charge_active")
        let words = ChargeLiveUpdate.words(live, recordingStopped: stopped, recordingTitle: title,
                                           levelTitle: ChargeLiveUpdate.recordingLevelTitle,
                                           recordingStatus: stopped ? model.charges.statusLine() : "")
        let alerts = model.chargeAlerts.settings
        let bar = ChargeLiveUpdate.of(live, alertAt: alerts.charge ? alerts.chargeAt : nil, chip: chip)
        return Card(live: live, words: words, bar: bar, recording: recording)
    }

    /// chargeLiveState(): the card's facts, from the hold's facts, the cache, the schedule and the shown estimate.
    func state() -> ChargeLiveState {
        let f = facts()
        var input = ChargeLiveState.Input()
        input.scooter = model.flatMap { m in m.activeScooter.map(m.displayName) }
        input.detail = detail
        input.nowWall = nowWall()
        let cached = f.profile == cacheProfile
        input.percent = f.percent ?? (cached ? cachePercent : nil)
        input.percentStale = f.percent == nil
        input.limit = f.connected ? f.limit : (cached ? cacheLimit : nil)
        if let model, model.charges.recording { input.reconnecting = model.charges.active?.recovering ?? false }
        else { input.reconnecting = !f.connected }
        input.waiting = f.scheduled && f.charging != true
        if input.waiting, let plan = model?.chargeSchedule.view {
            input.startWallMs = plan.startWallMs
            input.doneByWallMs = plan.doneByEnabled ? plan.doneByWallMs : 0
        } else if f.connected, let e = connection?.shownEstimate, e.charging {
            let capped = input.limit.map { $0 < 100 } ?? false
            input.minutesLeft = capped ? e.remainingMinutesToLimit : e.remainingMinutesToFull
            input.watts = e.inputWatts
        }
        return ChargeLiveState.of(input, clock: { L.clock($0) })
    }
}
