// Android's ongoing notice 71 as a Live Activity (work/ios-port/live-activity-STATE.md). One activity, keyed by the
// scooter it holds ("volt:<scooter id>"), says what Volt is holding out of sight, in VoltKit's OngoingNotice words:
// a ride being recorded (active, needs attention), Charge done by measuring, the schedule test, a connection kept in
// the background. Its one button is notice 71's action, run through the app's existing paths.
//
// - Starting: iOS starts one only while Volt is in front: when the rider starts a recording by hand, and when Volt is
//   about to leave the screen (willResignActive) with a hold active. A hold that begins out of sight gets none.
// - Updating: on every change the app hears (the scooter's reports wake Volt about once a second while the link is up),
//   paced: a change of state (title, action, kind) goes out at once; readings alone at most every `gapMs`. Each update
//   carries a stale date `staleMs` ahead, so when Volt stops running iOS draws the stale form (Android's lost-link
//   words, no reading as current, the clock stopped). Elapsed time is a timer text from the ride's start.
// - Ending: at once when the hold ends; at launch an earlier run's activity is kept if its hold is still going (a
//   recovered ride) and ended if not. A simulation never starts one.

import Combine
import Foundation
import UIKit
import VoltKit

final class LiveActivities {
    static let gapMs: Int64 = 10_000
    static let staleMs: Int64 = 30_000

    let center: LiveActivityCenter
    private weak var model: AppModel?
    /// The activity up now: its key and the last state sent, and when.
    private(set) var current: (key: String, state: VoltLiveAttributes.ContentState)?
    private var lastSentMs: Int64 = 0
    /// Tests: the clock (wall ms) and "Volt is in front".
    var now: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    var visible: () -> Bool = { UIApplication.shared.applicationState == .active }
    /// Tests: every call that reached the center.
    private(set) var log: [String] = []
    private var watches: [AnyCancellable] = []
    private var refreshQueued = false
    /// One tap, at most one write: an action in flight ignores more taps until the hold's state answers.
    private var actionInFlight: String?
    private var actionAtMs: Int64 = 0
    static let actionSettleMs: Int64 = 5_000

    init(center: LiveActivityCenter, model: AppModel) {
        self.center = center
        self.model = model
    }

    /// At launch: an earlier run's activity stays only if its hold is still going (after ride recovery: `recovered`).
    func launched() {
        for key in center.running() where key != holdKey() || facts() == nil { end(key) }
        if let key = center.running().first, key == holdKey(), let f = facts() {
            current = (key, state(f))
            send(force: true)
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
    /// Volt is about to leave the screen, still in front: a hold active now gets its activity.
    func leaving() { startIfHolding() }

    func refresh() {
        guard let cur = current else { return }
        guard let f = facts(), holdKey() == cur.key else { end(cur.key); return }
        let next = state(f)
        let changedState = next.kind != cur.state.kind || next.title != cur.state.title || next.actionLabel != cur.state.actionLabel
            || next.action != cur.state.action || next.saving != cur.state.saving || next.text != cur.state.text && cur.state.reading == nil
        if next.kind != cur.state.kind || next.actionLabel != cur.state.actionLabel { actionInFlight = nil }
        current = (cur.key, next)
        // With the link down nothing is renewed but a change of state: the stale date runs out and iOS draws the lost
        // link's words, so a reading the scooter no longer confirms never stays drawn as current.
        if !f.linked && !changedState { return }
        send(force: changedState)
    }

    private func startIfHolding() {
        guard current == nil, let f = facts(), let key = holdKey() else { return }
        let s = state(f)
        guard center.enabled else { return }
        let stale = Date(timeIntervalSince1970: Double(now() + LiveActivities.staleMs) / 1000)
        log.append("start " + key + " " + s.kind)
        if center.start(key: key, state: s, staleDate: stale) {
            current = (key, s)
            lastSentMs = now()
        }
    }

    private func send(force: Bool) {
        guard let cur = current else { return }
        let t = now()
        guard force || t - lastSentMs >= LiveActivities.gapMs else { return }
        lastSentMs = t
        log.append("update " + cur.key + " " + cur.state.kind)
        center.update(key: cur.key, state: cur.state, staleDate: Date(timeIntervalSince1970: Double(t + LiveActivities.staleMs) / 1000))
    }

    private func end(_ key: String) {
        log.append("end " + key)
        center.end(key: key)
        if current?.key == key { current = nil }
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
        // Android holds (reasons()): a recording, measuring, a test, or the background connection while linked.
        let kept = model.backgroundConnection && linked
        guard f.recording || f.measureActive || f.testStatus != nil || kept else { return nil }
        return f
    }

    func state(_ f: OngoingNotice.Facts) -> VoltLiveAttributes.ContentState {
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
        else if c.kind == .connected, let b = f.battery { reading = String(Int((b + 0.5).rounded(.down))) + "%" }
        let lost = TextCatalog.string("ble_status_disconnected")
        let spoken = [c.title, c.text].compactMap { $0 }.joined(separator: ", ")
        return VoltLiveAttributes.ContentState(
            kind: c.kind.rawValue, symbol: symbol, title: c.title, text: c.text,
            clockStart: c.clockStartWallMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
            saving: c.progressIndeterminate, reading: reading, action: c.action.rawValue, actionLabel: c.actionLabel,
            actionAccessibility: c.actionLabel.map { $0 + ", " + c.title },
            staleTitle: c.title, staleText: lost, scooterName: f.scooterName, accessibility: spoken)
    }

    // MARK: the button (VoltLiveActionIntent)

    /// Runs notice 71's action for the activity `key`, through the same entry point as the app's own button, only if
    /// that hold is the one up now and offers that action right now; otherwise it refuses with the app's own words and
    /// the activity shows them. A cold launch has no link: everything that needs the scooter refuses, nothing waits.
    @MainActor
    func perform(action raw: String, key: String) -> String? {
        guard let model, let action = OngoingNotice.Action(rawValue: raw) else { return nil }
        let refuse: (String) -> String = { [weak self] words in self?.showRefusal(words); return words }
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
        case .stopChargeAlarm, .stopAlertWatch, .stopChargeRecording:
            actionInFlight = nil
            return nil
        }
        refresh()
        return nil
    }

    private func showRefusal(_ words: String) {
        guard var cur = current else { return }
        cur.state.text = words
        current = cur
        send(force: true)
    }
}
