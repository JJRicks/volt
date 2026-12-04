// Android's ongoing notice 71 as a Live Activity (work/ios-port/live-activity-STATE.md). One activity, keyed by the
// scooter it holds ("volt:<scooter id>"), says what Volt is holding out of sight, in VoltKit's OngoingNotice words:
// a ride being recorded (active, needs attention), Charge done by measuring, the schedule test, a connection kept in
// the background. Its one button is notice 71's action, run through the app's existing paths.
//
// - Starting: iOS starts one only while Volt is in front: when the rider starts a recording by hand, and when Volt is
//   about to leave the screen (willResignActive) with a hold active. A hold that begins out of sight gets none.
// - Updating: on every change the app hears (the scooter's reports wake Volt about once a second while the link is up),
//   paced: a change of state (title, action, kind) goes out at once; readings alone at most every `gapMs`. Each update
//   carries a stale date `staleMs` ahead, so when Volt stops running iOS draws the stale form: what is known ("last
//   seen 9:41 PM", "Disconnected" only once the link really dropped), no reading as current. A ride keeps its title,
//   running clock and Stop recording there, as Android's notice does whatever the link does; only its distance shows
//   as last seen. Elapsed time is a timer text from the ride's start.
// - Ending: at once when the hold ends; at launch an earlier run's activity is kept if its hold is still going (a
//   recovered ride) and ended if not; one iOS ended or the rider dismissed is forgotten, so the next hold gets a new
//   one. A simulation never starts one. A watched charge's activity is kept at launch while its watch may come back
//   (ChargeAlertHub.watchMayResume): a background relaunch reattaches the watch after launch, and iOS doesn't let a
//   background app start an activity, so the kept one is taken up again then (or ended once the watch can't return).

import Combine
import Foundation
import UIKit
import VoltKit

final class LiveActivities {
    static let gapMs: Int64 = 10_000
    /// Live charging's form (ChargeLiveHub.Card): its kind in the state.
    static let chargeKind = "chargeLive"
    /// The card the last state was built from, and the pacing of its reposts (ChargeLiveState.Reposts).
    private var shownCard: ChargeLiveHub.Card?
    private var chargeReposts = ChargeLiveState.Reposts()
    static let staleMs: Int64 = 30_000

    let center: LiveActivityCenter
    private weak var model: AppModel?
    /// The activity up now: its key and the last state sent, and when.
    private(set) var current: (key: String, state: VoltLiveAttributes.ContentState)?
    private var lastSentMs: Int64 = 0
    /// Tests: the clock (wall ms) and "Volt is in front".
    var now: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    var visible: () -> Bool = { UIApplication.shared.applicationState == .active }
    /// The running automatic end's deadline (wall ms) of the ride being recorded, nil with none (RideNotices).
    lazy var plannedEndWall: () -> Int64? = { [weak self] in self?.model?.notices.rides?.deadlineWall }
    /// The recorded ride's last reading from the scooter (wall ms), nil with none: when the scooter was last heard after
    /// a relaunch that recovered a ride with the link still down. Heartbeat and gap rows don't count (#739 r1 F03).
    lazy var lastRideRowWall: () -> Int64? = { [weak self] in self?.model?.rides.active.map { $0.lastReadingWallMs }.flatMap { $0 > 0 ? $0 : nil } }
    /// Tests: every call that reached the center.
    private(set) var log: [String] = []
    private var watches: [AnyCancellable] = []
    private var refreshQueued = false
    /// One tap, at most one write: an action in flight ignores more taps until the hold's state answers.
    private var actionInFlight: String?
    private var actionAtMs: Int64 = 0
    static let actionSettleMs: Int64 = 5_000
    /// When the scooter's link was last up as a state was made: the stale form's "last seen" time.
    private var lastHeardMs: Int64 = 0
    /// An earlier run's activity kept at launch for a watched charge that may reattach (taken up by refresh).
    private(set) var awaitingWatch: String?

    init(center: LiveActivityCenter, model: AppModel) {
        self.center = center
        self.model = model
        center.onEnded = { [weak self] key in self?.endedOutside(key) }
    }

    /// iOS ended the activity (eight hours) or the rider dismissed it: it is no longer up, so the next hold starts one.
    func endedOutside(_ key: String) {
        // The card kept at launch for a watch, dismissed before the watch came back: nothing to take up (#751 F01).
        if awaitingWatch == key { awaitingWatch = nil; log.append("gone " + key) }
        guard current?.key == key else { return }
        log.append("gone " + key)
        current = nil
        actionInFlight = nil
    }

    /// At launch: an earlier run's activity stays only if its hold is still going (after ride recovery: `recovered`).
    func launched() {
        let keepForWatch = model?.chargeAlerts.watchMayResume ?? false
        for key in center.running() where key != holdKey() || facts() == nil && !keepForWatch { end(key) }
        if let key = center.running().first, key == holdKey() {
            if let f = facts() {
                current = (key, state(f))
                send(force: true)
            } else {
                awaitingWatch = key
                log.append("await " + key)
            }
        }
    }

    /// The model changed (a reading, a ride, the schedule, the connection): the activity follows, paced.
    func changed() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in self?.refreshQueued = false; self?.refresh() }
    }

    /// The rider started a recording by hand (Volt is in front): its activity starts now.
    func riderStartedRecording() { startIfHolding() }
    /// Volt is about to leave the screen, still in front: a hold active now gets its activity. Live charging arms
    /// here first (ScooterService.armChargeLive runs as Volt leaves), so its card can start while iOS still allows it.
    func leaving() { model?.chargeLive.leaving(); startIfHolding() }

    func refresh() {
        if current == nil, let key = awaitingWatch { takeUpWatch(key) }
        guard let cur = current else { return }
        guard let f = facts(), holdKey() == cur.key else { end(cur.key); return }
        let next = state(f)
        var changedState = next.kind != cur.state.kind || next.title != cur.state.title || next.actionLabel != cur.state.actionLabel
            || next.action != cur.state.action || next.saving != cur.state.saving || next.text != cur.state.text && cur.state.reading == nil
            || next.linkDown != cur.state.linkDown || next.endedTitle != cur.state.endedTitle
            || (next.plannedEnd == nil) != (cur.state.plannedEnd == nil)
            // With the link down nothing else renews it, so a planned end that moved goes out; linked, with the readings,
            // except one that moved later while the card holds an end due before its next stale date (#739 r1 F04): that
            // card would turn ended there if Volt stopped running first.
            || next.linkDown && abs((next.plannedEnd?.timeIntervalSince1970 ?? 0) - (cur.state.plannedEnd?.timeIntervalSince1970 ?? 0)) > 1
            || LiveActivities.endMovedLater(cur.state.plannedEnd, next.plannedEnd, now())
        if next.kind != cur.state.kind || next.actionLabel != cur.state.actionLabel { actionInFlight = nil }
        // Live charging: what the card shows changed (ChargeLiveState.Reposts: a whole percent, the finish time, the
        // state, the power by 10 W and 10 % at most every 30 s) goes out at once; the rest renews it every gapMs.
        if next.kind == LiveActivities.chargeKind, let card = shownCard, chargeReposts.due(card.live, now()) { changedState = true }
        current = (cur.key, next)
        // The link dropping is a change of state, sent at once (the stale form, a ride's clock and Stop kept). With the
        // link down nothing else is renewed, so a reading the scooter no longer confirms never stays drawn as current.
        if !f.linked && !changedState { return }
        send(force: changedState)
    }

    /// The activity kept at launch for a watch: taken up once the watch holds again (its card current at once), ended
    /// when the watch can no longer come back or another scooter is chosen.
    private func takeUpWatch(_ key: String) {
        guard key == holdKey() else { awaitingWatch = nil; end(key); return }
        // Gone already (iOS ended it, or the rider dismissed it): never taken up as a phantom.
        guard center.running().contains(key) else { awaitingWatch = nil; return }
        if let f = facts() {
            awaitingWatch = nil
            log.append("resume " + key)
            current = (key, state(f))
            send(force: true)
        } else if !(model?.chargeAlerts.watchMayResume ?? false) {
            awaitingWatch = nil
            end(key)
        }
    }

    private func startIfHolding() {
        guard current == nil, let f = facts(), let key = holdKey() else { return }
        let s = state(f)
        guard center.enabled else { return }
        let stale = LiveActivities.staleDate(s, now())
        log.append("start " + key + " " + s.kind)
        if center.start(key: key, state: s, staleDate: stale) {
            current = (key, s)
            lastSentMs = now()
            if s.kind == LiveActivities.chargeKind, let card = shownCard { chargeReposts.posted(card.live, lastSentMs) }
        }
    }

    private func send(force: Bool) {
        guard let cur = current else { return }
        let t = now()
        guard force || t - lastSentMs >= LiveActivities.gapMs else { return }
        lastSentMs = t
        if cur.state.kind == LiveActivities.chargeKind, let card = shownCard { chargeReposts.posted(card.live, t) } else { chargeReposts.reset() }
        log.append("update " + cur.key + " " + cur.state.kind)
        center.update(key: cur.key, state: cur.state, staleDate: LiveActivities.staleDate(cur.state, t))
    }

    /// 30 s ahead; for a ride whose link is down with its automatic end planned, that end: the card keeps the ride
    /// (clock, Stop) until then, and then shows it ended, whether or not Volt runs again.
    /// The button's narrower words on the lock screen, in order (the narrow-label ladder). Only the charge recording's
    /// "Stop charge recording" has one, "Stop recording" (never a bare "Stop": the card is titled with the charge, so it
    /// could read as stop charging): with a 12-hour clock it made the card too tall (Dec 3 2026). Every other card fits
    /// with its full words; a battery watch's "Stop watching" is safety text, never reworded to fit a layout.
    static func narrowLabels(_ action: OngoingNotice.Action) -> [String]? {
        action == .stopChargeRecording ? [TextCatalog.string("service_action_stop_recording")] : nil
    }

    static func staleDate(_ s: VoltLiveAttributes.ContentState, _ t: Int64) -> Date {
        let soon = Date(timeIntervalSince1970: Double(t + LiveActivities.staleMs) / 1000)
        guard s.endedTitle != nil, let end = s.plannedEnd else { return soon }
        // Link down: nothing renews it, so the planned end is when the card turns. Linked: renewed as usual, and turned
        // at the end if that comes first.
        return s.linkDown ? end : Swift.min(soon, end)
    }

    /// The planned end moved more than a second later while the one shown is due before the card's next stale date.
    static func endMovedLater(_ shown: Date?, _ next: Date?, _ t: Int64) -> Bool {
        guard let shown, let next, next.timeIntervalSince(shown) > 1 else { return false }
        return shown.timeIntervalSince1970 * 1000 <= Double(t + LiveActivities.staleMs)
    }

    private func end(_ key: String) {
        log.append("end " + key)
        center.end(key: key)
        if current?.key == key { current = nil }
        if awaitingWatch == key { awaitingWatch = nil }
        actionInFlight = nil
    }

    // MARK: the hold and its words

    /// The selected scooter's key; nil with none, or in a simulation (which never gets one).
    func holdKey() -> String? {
        guard let model, model.connection?.isSimulated != true, let id = model.activeScooter?.id else { return nil }
        return "volt:" + id.uuidString
    }

    /// The holds Volt has now, as OngoingNotice's facts; nil when nothing holds the scooter (no activity).
    func facts() -> OngoingNotice.Facts? {
        guard let model, holdKey() != nil else { return nil }
        let hub = model.chargeSchedule
        let rides = model.rides
        let connection = model.connection
        let linked = connection?.phase == .ready
        var f = OngoingNotice.Facts()
        f.recording = rides.recording
        f.recordingError = rides.recordingError
        f.rideDistanceKm = rides.active?.distanceKm
        f.rideStartWallMs = rides.active?.startWallMs ?? 0
        f.units = Prefs(UserDefaultsPrefStorage(model.settings)).get(PrefsRegistry.App.units) ?? "mi"
        f.measureActive = hub.measuring
        f.measureArming = hub.arming
        f.measureMinutesLeft = hub.measureMinutes
        if let v = hub.view, let phase = v.testPhase {
            f.testStatus = L.testStatus(phase, leftMs: v.testStartWallMs - hub.nowWall())
            f.testEnding = phase == .ending
        }
        f.linked = linked
        f.scooterName = model.activeScooter.map(model.displayName) ?? ""
        if linked, let m = connection?.session?.telemetry.metric("battery_percent"), let v = m.numericValue, m.updatedMs > 0,
           let nowMs = connection?.nowMs, nowMs - m.updatedMs <= ChargeScheduleHub.readingFreshMs { f.battery = v }
        // Battery alerts (ScooterService.alarmPlaying, alertWatchShown): the sounding alarm, else a watched charge that
        // holds the connection, each with Stop.
        let alerts = model.chargeAlerts
        f.alarming = alerts.sounding
        f.alarmTitle = alerts.shown?.title ?? ""
        f.alarmText = alerts.shown?.text ?? ""
        f.watching = alerts.hold && alerts.watching && !alerts.sounding
        f.watchTitle = ChargeAlertPolicy.watchTitle(alerts.settings.chargeAt)
        f.watchText = ChargeAlertPolicy.watchText(alerts.watchPercent.percent, alerts.watchPercent.fresh, alerts.settings.chargeAt)
        // A charge recording (isChargeRecording) and Live charging's hold (chargeLiveHold).
        let charges = model.charges
        f.chargeRecording = charges.recording
        f.chargeReconnecting = charges.active?.recovering ?? false
        f.chargeStatus = charges.recording ? charges.statusLine() : nil
        let charging = model.chargeLive.holding
        // Android holds (reasons()): a recording, measuring, a test, the battery alerts, or the background connection while
        // linked.
        let kept = model.backgroundConnection && linked
        guard f.recording || f.measureActive || f.testStatus != nil || f.alarming || f.watching || kept || f.chargeRecording || charging
        else { return nil }
        return f
    }

    func state(_ f: OngoingNotice.Facts) -> VoltLiveAttributes.ContentState {
        shownCard = model?.chargeLive.card()
        if let card = shownCard { return chargeState(card, linked: f.linked) }
        let c = OngoingNotice.content(f)
        let symbol: String
        switch c.kind {
        case .rideActive: symbol = "scooter"
        case .rideAttention, .sensorsAttention, .alarm: symbol = "exclamationmark.triangle.fill"
        case .savingRide: symbol = "square.and.arrow.down"
        case .measuring: symbol = "bolt.batteryblock"
        case .testing: symbol = "clock.badge.checkmark"
        case .chargeRecording, .watching: symbol = "battery.75percent"
        case .connected, .scooterOff, .idle: symbol = "antenna.radiowaves.left.and.right"
        }
        var reading: String?
        if c.kind == .rideActive { reading = OngoingNotice.distanceText(f.rideDistanceKm, units: f.units) }
        else if c.kind == .connected, let b = f.battery { reading = L.percentText(String(Int((b + 0.5).rounded(.down)))) }
        // The stale form says what is known: the text as last seen at the last update while the link was up (Volt
        // asleep), "Disconnected" once the link really dropped. A ride's distance is always the last seen one: its
        // recording goes on whatever the link does.
        let t = now()
        if f.linked { lastHeardMs = t }
        else if lastHeardMs == 0 { lastHeardMs = Swift.min(lastRideRowWall() ?? t, t) }
        let heard = L.clock(lastHeardMs)
        var staleTextShort: String?
        // A ride, or a watched charge (its Stop watching stays through the reconnect window), keeps the card as it was.
        // Only a ride's own words stay as they are; a watch's reading ("62% now") is given as last seen, never as current.
        let keeps = f.recording || f.watching
        let staleText: String
        if !f.linked && !keeps { staleText = TextCatalog.string("ble_status_disconnected") }
        else if c.kind == .watching, let model {
            // A watch's own words for a reading not vouched for ("Last seen 62% · alert at 80%"), never "now", and not
            // wrapped in a second last-seen (#751 F02).
            let alerts = model.chargeAlerts
            staleText = ChargeAlertPolicy.watchText(alerts.watchPercent.percent, false, alerts.settings.chargeAt)
        }
        else if keeps && c.kind != .rideActive, let text = c.text { staleText = text }
        else if let text = c.text {
            staleText = TextCatalog.string("main_status_last_seen", text, heard)
            staleTextShort = TextCatalog.string("main_status_last_seen_short", text, heard)
        }
        else { staleText = TextCatalog.string("dashboard_last_seen", heard) }
        // VoiceOver: the ride's elapsed time as the Ride page says it, after the title.
        let elapsed = c.clockStartWallMs.map { L.rideElapsedSpoken(RideFormat.duration(t - $0)) }
        let spoken = [c.title, elapsed, c.text].compactMap { $0 }.joined(separator: ", ")
        let staleSpoken = [c.title, keeps ? elapsed : nil, staleText].compactMap { $0 }.joined(separator: ", ")
        // The same around the running time, for the view's timer text: the Ride page's "Elapsed %1$s" split at the time.
        let marker = "\u{1}"
        let elapsedParts = L.rideElapsedSpoken(marker).components(separatedBy: marker)
        let split = c.clockStartWallMs != nil && elapsedParts.count == 2
        let spokenBefore = split ? c.title + ", " + elapsedParts[0] : nil
        let spokenAfter = split ? elapsedParts[1] + (c.text.map { ", " + $0 } ?? "") : nil
        let staleSpokenAfter = split ? elapsedParts[1] + ", " + staleText : nil
        // An automatic end counting down (the link lost, no motion, a switch-off): the clock stops there and the card
        // shows the ride ended once it comes (Volt may be suspended by then; the notice fires on its own). #731 r3 F04:
        // whatever the link, as RideAutoStopPolicy.nextDeadline has one.
        // Only one still ahead (#739 r1 F06): a deadline already past but held (a reconnect's carry) isn't an end yet.
        let plannedEnd: Date? = keeps && c.clockStartWallMs != nil
            ? plannedEndWall().flatMap { $0 > t ? Date(timeIntervalSince1970: Double($0) / 1000) : nil } : nil
        return VoltLiveAttributes.ContentState(
            kind: c.kind.rawValue, symbol: symbol, title: c.title, text: c.text,
            clockStart: c.clockStartWallMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
            saving: c.progressIndeterminate, reading: reading, action: c.action.rawValue, actionLabel: c.actionLabel,
            actionLabelNarrow: c.actionLabel == nil ? nil : LiveActivities.narrowLabels(c.action),
            actionAccessibility: c.actionLabel.map { $0 + ", " + c.title },
            staleTitle: c.title, staleText: staleText, staleTextShort: staleTextShort, staleKeeps: keeps, linkDown: !f.linked, plannedEnd: plannedEnd,
            endedTitle: plannedEnd == nil ? nil : L.rideEndedAutoTitle, scooterName: f.scooterName,
            accessibility: spoken, staleAccessibility: staleSpoken, spokenBefore: spokenBefore, spokenAfter: spokenAfter,
            staleSpokenAfter: staleSpokenAfter)
    }

    /// Live charging's form (ScooterService.chargeLiveCard): the card's words as the lock screen choice gives them
    /// (Details, Level without the name and the power, Hidden with only Volt's name), the bar, the dial and the island's
    /// chip. Its button: Disconnect, or a charge recording's Stop. Stale (Volt not running): the level as last seen.
    func chargeState(_ card: ChargeLiveHub.Card, linked: Bool = true) -> VoltLiveAttributes.ContentState {
        let t = now()
        let live = card.live
        let hidden = card.words.publicTitle == nil
        let title = card.words.publicTitle ?? TextCatalog.string("app_name")
        let text: String? = hidden ? nil : card.words.publicText
        let name = live.publicSubText ?? ""
        if linked { lastHeardMs = t } else if lastHeardMs == 0 { lastHeardMs = t }
        let heard = L.clock(lastHeardMs)
        let staleTitle = hidden ? title : live.percent.map { TextCatalog.string("charge_live_title_last_seen", String($0)) } ?? title
        let staleText = TextCatalog.string("dashboard_last_seen", heard)
        let action = card.recording ? OngoingNotice.Action.stopChargeRecording.rawValue : ChargeLiveHub.stopAction
        let label = card.recording ? TextCatalog.string("service_action_stop_charge") : ChargeLiveState.actionLabel()
        let shown = !hidden
        let points = card.bar.points
        let spoken = [title, text, name.isEmpty ? nil : name].compactMap { $0 }.joined(separator: ", ")
        return VoltLiveAttributes.ContentState(
            kind: LiveActivities.chargeKind, symbol: "bolt.fill", title: title, text: text, clockStart: nil, saving: false,
            reading: shown ? card.bar.shortCritical : nil, action: action, actionLabel: label,
            actionLabelNarrow: card.recording ? LiveActivities.narrowLabels(.stopChargeRecording) : nil, actionAccessibility: label + ", " + title,
            staleTitle: staleTitle, staleText: staleText, staleTextShort: nil, staleKeeps: true, linkDown: false, plannedEnd: nil,
            endedTitle: nil, scooterName: name, accessibility: spoken, staleAccessibility: [staleTitle, staleText].joined(separator: ", "),
            spokenBefore: nil, spokenAfter: nil, staleSpokenAfter: nil,
            barLevel: shown && !card.bar.indeterminate ? card.bar.progress : nil,
            // A level no reading confirms now (the dial gone) is drawn grey, as the out-of-reach bar.
            barRole: live.percent != nil && live.dialPercent == nil ? ChargeLiveUpdate.Role.stale.rawValue : card.bar.segments.first?.role.rawValue,
            barLimit: points.first { $0.role == .limit }?.position,
            barAlert: points.first { $0.role == .alert }?.position,
            dialPercent: shown ? live.dialPercent : nil,
            dialText: live.dialPercent.map { TextCatalog.string("fmt_percent", String($0)) })
    }

    // MARK: the button (VoltLiveActionIntent)

    /// The intent's entry: iOS keeps a background launch alive until it returns. Stop recording after iOS ended Volt
    /// launches it in the background with the ride library not yet open: it is opened first (recovering the ride, as a
    /// launch in front does), then the ride is stopped as the Ride page's End stops it; no link is needed (Android's
    /// notice stops a ride whatever the link does). The activity then ends with its hold.
    @MainActor
    func run(action raw: String, key: String) async -> String? {
        if raw == OngoingNotice.Action.stopRecording.rawValue, let rides = model?.rides, !rides.storageReady {
            // An open already under way answers when it completes (RideController.open's waiters).
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in rides.open { done.resume() } }
        }
        return perform(action: raw, key: key)
    }

    /// Runs notice 71's action for the activity `key`, through the same entry point as the app's own button, only if
    /// that hold is the one up now and offers that action right now; otherwise it refuses with the app's own words and
    /// the activity shows them. A cold launch has no link: everything that needs the scooter refuses, nothing waits.
    @MainActor
    func perform(action raw: String, key: String) -> String? {
        let refuse: (String) -> String = { [weak self] words in self?.showRefusal(words, key: key); return words }
        if raw == ChargeLiveHub.stopAction, let model {
            // Disconnect on the live charging card (ScooterService.stopChargeLive): Volt's hold ends, nothing is sent to
            // the scooter; it works whatever the link (after a cold launch it stores the Disconnect for this charge).
            guard key == holdKey() || current == nil else { return refuse(L.scheduleConnectYourScooter) }
            model.chargeLive.stop()
            // Background connection on (owner, 2026-11-06, Option A): Disconnect also drops the link, as the plain
            // notice's does (ScooterService's STOP_CHARGE_LIVE: noticeDisconnect).
            if model.backgroundConnection { model.disconnect() }
            refresh()
            if current == nil { center.end(key: key) }
            return nil
        }
        guard let model, let action = OngoingNotice.Action(rawValue: raw) else { return nil }
        // A charge recording's card left from a process iOS ended: that recording was ended at launch (INTERRUPTED),
        // so Stop has nothing to stop: the card goes.
        if action == .stopChargeRecording, !model.charges.recording, key == holdKey() {
            if current?.key == key { end(key) } else { center.end(key: key) }
            return nil
        }
        // Stop watching on a card whose watch hasn't reattached (iOS ended Volt; this launch is for the tap): the skip goes
        // on the saved charge, as Stop recording ends a recovered ride, and the card ends with the watch.
        if action == .stopAlertWatch, key == holdKey(), facts()?.watching != true {
            guard model.chargeAlerts.skipSaved() else { return refuse(L.scheduleConnectYourScooter) }
            log.append("skipped " + key)
            // As the warm path: the card follows what still holds (a ride being recorded takes it over), else it ends
            // (#751 F03).
            if current == nil && awaitingWatch == nil && center.running().contains(key) { awaitingWatch = key }
            refresh()
            return nil
        }
        guard key == holdKey(), let f = facts() else { return refuse(L.scheduleConnectYourScooter) }
        let offered = OngoingNotice.content(f)
        guard offered.action == action, offered.actionLabel != nil else { return refuse(L.scheduleConnectYourScooter) }
        if actionInFlight != nil && now() - actionAtMs < LiveActivities.actionSettleMs { return nil }
        actionInFlight = raw
        actionAtMs = now()
        let hub = model.chargeSchedule
        switch action {
        case .stopRecording:
            // The Ride page's End: RideController.stop, its rules and words.
            if model.rides.stop() == .notStopped { actionInFlight = nil; return model.rides.recordingError ?? L.rideCouldNotStop }
        case .disconnect:
            model.disconnect()
        case .scheduleChargeNow:
            // The measuring dialog's Schedule now (ChargeScheduleHub.scheduleNow), only on this scooter's live session.
            guard hub.liveSession() != nil, hub.measuring, !hub.arming else { actionInFlight = nil; return refuse(L.scheduleConnectYourScooter) }
            hub.scheduleNow()
        case .cancelScheduleTest:
            // The testing dialog's Cancel test (ChargeScheduleHub.cancelTest).
            guard hub.liveSession() != nil, hub.controller.testing() else { actionInFlight = nil; return refuse(L.scheduleConnectTheScooter) }
            hub.cancelTest()
        case .stopChargeAlarm:
            // The alarm notice's Stop (ChargeAlertHub.stopAlarm).
            model.chargeAlerts.stopAlarm()
        case .stopAlertWatch:
            // Stop watching: no charge alert for the rest of this charge (ChargeAlertHub.skip, Android's skipChargeAlert).
            model.chargeAlerts.skip()
        case .stopChargeRecording:
            // The notice's Stop charge recording (ScooterService.stopChargeCapture): the page's own Stop.
            model.charges.stop()
        }
        refresh()
        return nil
    }

    /// The refusal's words on the activity tapped. With no activity of Volt's up in this process (a cold launch for
    /// the tap), the one on screen is updated as it stands, its button gone: this process cannot act for it.
    private func showRefusal(_ words: String, key: String) {
        if var cur = current, cur.key == key {
            cur.state.text = words
            cur.state.staleText = words
            cur.state.staleTextShort = nil
            cur.state.accessibility = [cur.state.title, words].joined(separator: ", ")
            cur.state.staleAccessibility = cur.state.accessibility
            cur.state.spokenBefore = nil
            current = cur
            send(force: true)
            return
        }
        // Its reading is no longer vouched for either (r2 F07): drawn lost at once, with no reading and no planned end.
        guard var shown = center.shown(key: key) else { return }
        shown.text = words
        shown.staleText = words
        shown.staleTextShort = nil
        shown.reading = nil
        shown.linkDown = true
        shown.plannedEnd = nil
        shown.endedTitle = nil
        shown.spokenBefore = nil
        shown.staleKeeps = false
        shown.actionLabel = nil
        shown.actionAccessibility = nil
        shown.accessibility = [shown.title, words].joined(separator: ", ")
        shown.staleAccessibility = shown.accessibility
        log.append("refused " + key)
        center.update(key: key, state: shown, staleDate: Date(timeIntervalSince1970: Double(now() + LiveActivities.staleMs) / 1000))
    }
}
