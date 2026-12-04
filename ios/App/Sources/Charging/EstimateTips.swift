// Home's estimate tips (ChargeEstimateTip, DashboardScreen.ChargingHero.showTip): one small slot under the charging
// view's tiles suggesting how to make the charge time estimate better. Keep the scooter on's one-time suggestion first
// (KeepOnHub), then "Different charger? Record it" (this charge's power has been far off the only charger the scooter has
// recordings for: RecordChargerHint, fed the battery frames the recorder reads), then "Improve this estimate" (no charge
// recording saved for the scooter yet). A tip the owner hid with its sheet's Hide this tip stays hidden for good
// (PrefsRegistry.App.estimateTipHidden, backed up with App preferences).

import Combine
import Foundation
import VoltKit

final class EstimateTips: ObservableObject {
    typealias Store = ChargeSessionStore
    private weak var model: AppModel?
    /// The far-off run against the only learned curve (ScooterService.chargerHint).
    let hint = RecordChargerHint()
    /// Whether the active scooter has saved recordings where the snapshot can't tell: counted once per snapshot and
    /// scooter (ScooterService.savedChecked); nil saved while unreadable.
    @Published private(set) var counted: (profile: String, revision: Int, saved: Bool?)?
    private var counting: (profile: String, revision: Int)?
    /// Renders and tests (ScooterService.chargerTipForTest): the charger tip as if a far-off run named this charger (the
    /// simulation never runs the rule), and as if an automatic recording guessing the charger were running (KeepOnArea's
    /// estimate-tip scenes).
    var chargerForTest: Store.Charger?
    var filesForTest = false

    /// The tip sheet open on Home and what follows it once it has gone (EstimateTipSheetHost presents them).
    @Published var sheet: EstimateTipSheet?
    var after: EstimateTipAfter?

    init(model: AppModel) { self.model = model }

    /// Android's liveCharge: a battery reading counts while younger than its display freshness window
    /// (TelemetryHistory.freshnessMs, 15 s for the battery's), so a 10 s poll never blinks the tip between frames.
    static func live(_ value: Store.Value?, _ key: String, _ now: Int64) -> Bool {
        guard let value, let v = value.value, v.isFinite, value.mono > 0, now >= value.mono else { return false }
        return now - value.mono <= HistoryCatalog.freshnessMs(key)
    }

    // MARK: the charger tip's run (ScooterService.updateChargerDetection's chargerHint.observe)

    /// One look at the battery frames: a charge's power against the scooter's learned curves; nothing while simulating
    /// or without a scooter, and a link that dropped counts as one.
    func observe(_ f: ChargeRecordingController.Facts) {
        guard let profile = f.profile, !f.simulating else { hint.reset(); return }
        guard let frame = f.frame else { hint.disconnected(); return }
        // Only the active scooter's own ready link, with a live charging state (updateChargerDetection's early returns).
        let now = f.mono
        guard f.linkedToActive, Self.live(frame.state, "charging_state", now) else { return }
        // The battery's readings from one frame (voltage and current read together), live.
        let paired = Self.live(frame.soc, "battery_percent", now) && Self.live(frame.voltage, "voltage_v", now)
            && Self.live(frame.current, "current_a", now) && frame.voltage?.mono == frame.current?.mono
        let curves = model?.charges.snapshot?.curves
        hint.observe(profile: profile, charging: frame.state?.value == 1, soc: paired ? frame.soc?.value : nil,
                     volts: paired ? frame.voltage?.value : nil, amps: paired ? frame.current?.value : nil,
                     frameMs: paired ? frame.current?.mono ?? 0 : 0, nowMs: now,
                     stock: curves?[Store.key(profile, .stock)], fast: curves?[Store.key(profile, .highSpeed)])
    }

    private var now: Int64 { model?.charges.clock.nowMs ?? 0 }
    private var profile: String? { model?.activeScooter?.id.uuidString }
    private var simulating: Bool { model?.connection?.isSimulated == true }

    /// ScooterService.recordChargerHint: this charge's power far off the only recorded charger for a minute, below 90%,
    /// while charging, with no recording running (or an automatic one still guessing, which the tip files), no slowdown
    /// reported, and the battery where a high-speed charge learns.
    func chargerShows() -> Bool {
        guard let model, let profile else { return false }
        if simulating { return chargerForTest != nil && !model.charges.loading }
        // Held while the charges' answer is refreshed (a recording just stopped): no tip flashes in and out.
        if model.charges.loading { return false }
        let now = self.now
        let recording = model.charges.recording
        let a = model.charges.active
        let source = recording && a?.profile == profile && a?.automatic == true ? a?.labelSource : nil
        let slowed = model.connection?.chargeEstimator?.slowdownState(now).slowed ?? false
        return Self.shows(model.chargeFacts().frame, now: now, sustained: hint.sustained(profile, now), family: hint.otherFamily(profile, now),
                          recording: recording, source: source, slowed: slowed)
    }

    /// RecordChargerHint.show on this frame: charging and the battery's temperature by their display freshness (liveCharge).
    static func shows(_ frame: Store.Frame?, now: Int64, sustained: Bool, family: Store.Charger?, recording: Bool,
                      source: Store.LabelSource?, slowed: Bool) -> Bool {
        guard let frame else { return false }
        let charging = live(frame.state, "charging_state", now) && frame.state?.value == 1
        let batteryC = live(frame.temperature, "temperature_c", now) ? frame.temperature?.value : nil
        return RecordChargerHint.show(charging, sustained, recording, source, family, slowed, Store.learnsAtTemperature(.highSpeed, batteryC))
    }

    /// The charger the charger tip suggests (ScooterService.chargerTipFamily), or nil.
    func chargerFamily() -> Store.Charger? {
        guard profile != nil else { return nil }
        return simulating ? chargerForTest : hint.otherFamily(profile, now)
    }

    /// Whether the charger tip's action files the running automatic recording (a guess) rather than starting one.
    func chargerFiles() -> Bool {
        if simulating { return chargerForTest != nil && filesForTest }
        guard let a = model?.charges.active, a.profile == profile, a.automatic else { return false }
        return RecordChargerHint.fileable(a.labelSource, chargerFamily())
    }

    // MARK: the record tip's answer (ScooterService.chargeRecordingsSaved)

    /// Whether the active scooter has a saved recording: from the snapshot when it can tell, else counted once; nil while
    /// that isn't known yet (no tip then: one that showed and went at once would only flicker).
    func recordingsSaved() -> Bool? {
        guard let model, let profile, let snapshot = model.charges.snapshot, !model.charges.loading else { return nil }
        let evidence = snapshot.gaugeCharge[profile] != nil || snapshot.curves.values.contains { $0.profile == profile }
        if let known = ChargeEstimateTip.savedFromSnapshot(snapshot.sessions, evidence) { return known }
        let revision = model.charges.snapshotRevision
        if let c = counted, c.profile == profile, c.revision == revision { return c.saved }
        if counting?.profile != profile || counting?.revision != revision {
            counting = (profile, revision)
            model.charges.loadHistory(profile: profile, full: 0) { [weak self] list in
                guard let self, self.counting?.profile == profile, self.counting?.revision == revision else { return }
                self.counting = nil
                self.counted = (profile, revision, list.map { !$0.isEmpty })
            }
        }
        return nil
    }

    // MARK: the slot

    /// The owner's hide answers, as ChargeEstimateTip reads them.
    private var stored: [String: Any] {
        var out: [String: Any] = [:]
        for tip in ChargeEstimateTip.Tip.allCases { if let v = model?.settings.object(forKey: tip.hiddenKey) { out[tip.hiddenKey] = v } }
        return out
    }

    /// The tip the slot shows (showTip): Keep the scooter on's suggestion first, then the charger tip, then the record tip.
    func tip(keepOn: Bool) -> ChargeEstimateTip.Tip? {
        guard let model else { return nil }
        let stored = self.stored
        var next = ChargeEstimateTip.choose(true, recordingsSaved(), model.charges.recording, stored)
        next = ChargeEstimateTip.withCharger(next, true, chargerShows(), stored)
        return ChargeEstimateTip.withKeepOn(next, true, keepOn)
    }

    /// DashboardScreen.openTip: the sheet for this tip. The charger tip opens only for a charger Volt can name (a run that
    /// lapsed just before the tap opens nothing; the next look takes the tip away), with what it offers fixed now (#577 F03).
    func open(_ tip: ChargeEstimateTip.Tip) {
        guard sheet == nil else { return }
        switch tip {
        case .keepOn: sheet = .keepOn
        case .noRecordings: sheet = .record
        case .otherCharger:
            guard let family = chargerFamily() else { objectWillChange.send(); return }
            let files = chargerFiles()
            sheet = .charger(family, files: files, offered: files ? model?.charges.active?.startedMono : nil)
        }
    }

    /// Hide this tip: stored for good.
    func hide(_ tip: ChargeEstimateTip.Tip) {
        model?.settings.set(true, forKey: tip.hiddenKey)
        objectWillChange.send()
    }
}
