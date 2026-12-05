// Port of ChargeAutoRecordPolicy.java: Record charges automatically (off by default, Android's "charge_auto_record"),
// its start and end rules, how an automatic recording's charger label is chosen and followed, the keep rule for a
// finished automatic recording, and the hold after a hand stop (stored under "charge_auto_record_hold"). Pure rules:
// the caller supplies the readings, the setting and the saved holds.
import Foundation

public enum ChargeAutoRecordPolicy {
    public typealias Store = ChargeSessionStore
    /// The switch's preference key and its default.
    public static let KEY = "charge_auto_record"
    public static let DEFAULT_ENABLED = false
    /// Scooters held after a hand stop, space-separated.
    public static let HOLD_KEY = "charge_auto_record_hold"
    /// Moving faster than this (a live speed reading) ends an automatic recording.
    public static let END_SPEED_KMH = 4.8
    /// AutoStartPolicy.SPEED_FRESH_MS: a speed reading this old or newer is live.
    public static let SPEED_FRESH_MS: Int64 = 3000
    /// An automatic recording waits this long after the charger stops below 99%.
    public static let CHARGE_OFF_END_MS: Int64 = 2 * 60_000
    /// An automatic recording shorter than this, or gaining fewer points, is not kept.
    public static let MIN_KEEP_MS: Int64 = 10 * 60_000
    public static let MIN_KEEP_POINTS = 5.0

    /// The charger label an automatic recording starts with, how it was chosen, the setting it started under, and
    /// whether it is the scooter's stock baseline.
    public struct Label: Equatable, Sendable {
        public let charger: Store.Charger
        public let source: Store.LabelSource
        public let setting: Store.Charger?
        public let baseline: Bool
        init(_ charger: Store.Charger, _ source: Store.LabelSource, _ setting: Store.Charger?, _ baseline: Bool = false) {
            self.charger = charger; self.source = source; self.setting = setting; self.baseline = baseline
        }
    }

    public static func shouldStart(_ enabled: Bool, _ connectedSelected: Bool, _ charging: Bool, _ simulating: Bool, _ blocked: Bool,
                                   _ recording: Bool, _ held: Bool, _ movingFast: Bool) -> Bool {
        enabled && connectedSelected && charging && !simulating && !blocked && !recording && !held && !movingFast
    }

    /// Detection first; on a model without detection, under Automatic, with nothing taught yet, the stock baseline; then
    /// the charger setting; else the charger with more recent qualified recordings (stock on a tie), as a guess.
    public static func label(_ setting: Store.Charger?, _ detected: Store.Charger?, _ stockRecordings: Int, _ fastRecordings: Int,
                             baseline: Bool = false) -> Label {
        if let detected { return Label(detected, .detected, setting) }
        if setting == nil && baseline && stockRecordings == 0 && fastRecordings == 0 { return Label(.stock, .guess, nil, true) }
        if let setting { return Label(setting, .setting, setting) }
        return Label(fastRecordings > stockRecordings ? .highSpeed : .stock, .guess, nil)
    }

    public static func baseline(_ label: Label?) -> Bool { label?.baseline ?? false }

    /// The label detection gives: charger detection's family, else (under Automatic only) the learned curves' match.
    public static func detectedLabel(_ setting: Store.Charger?, _ detection: Store.Charger?, _ learned: Store.Charger?) -> Store.Charger? {
        if let detection { return detection }
        return setting == nil ? learned : nil
    }

    /// The charger a running automatic recording should be relabelled to (DETECTED), or nil to leave it.
    public static func relabel(_ source: Store.LabelSource?, _ current: Store.Charger?, _ detected: Store.Charger?) -> Store.Charger? {
        guard let source, source != .chosen, let detected else { return nil }
        if detected == current && source == .detected { return nil }
        return detected
    }

    /// True for a live speed reading above END_SPEED_KMH. speedRaw is in tenths of km/h.
    public static func movedAway(_ connected: Bool, _ speedRaw: Int, _ sampleMs: Int64, _ nowMs: Int64) -> Bool {
        connected && sampleMs > 0 && nowMs >= sampleMs && nowMs &- sampleMs <= SPEED_FRESH_MS && Double(speedRaw) / 10.0 > END_SPEED_KMH
    }

    public static func chargerOffWaitMs(_ automatic: Bool) -> Int64 { automatic ? CHARGE_OFF_END_MS : Store.CHARGER_PAUSE_MAX_MS }

    public static func chargeOffEnds(_ automatic: Bool, _ scheduleHolds: Bool, _ offMs: Int64) -> Bool {
        !scheduleHolds && offMs >= chargerOffWaitMs(automatic)
    }

    /// The store's rule for a finished automatic recording (ChargeSessionStore.AutomaticRules).
    public static func keep(_ ranMs: Int64, _ gainedPoints: Double) -> Bool { ranMs >= MIN_KEEP_MS && gainedPoints >= MIN_KEEP_POINTS }

    public static func holdsAfterHandStop(_ enabled: Bool, _ automatic: Bool) -> Bool { automatic || enabled }

    public static func rideEndsRecording(_ automatic: Bool) -> Bool { automatic }

    /// A live charging state (ChargeSessionStore.fresh): true charging, false not, nil stale or another value.
    public static func liveCharging(_ state: Store.Value?, _ nowMono: Int64) -> Bool? {
        guard Store.fresh(state, nowMono), let value = state?.value else { return nil }
        return value == 1 ? true : value == 0 ? false : nil
    }

    public static func clearsHold(_ fresh: Bool, _ chargingState: Double, _ heldOff: Bool) -> Bool { fresh && chargingState == 0 && !heldOff }

    /// An unfinished try or test holds automatic recording while its review may still write its original value back:
    /// every review state but ALREADY_RESTORED (ChargeAutoRecordPolicy.java:227).
    public static func testHolds(_ review: GuidedTest.ReviewState) -> Bool { review != .alreadyRestored }

    public static func waits(_ guidedTest: Bool, _ restoreOutstanding: Bool, _ compatibilityCheck: Bool) -> Bool {
        guidedTest || restoreOutstanding || compatibilityCheck
    }

    public static func countsAsCharger(_ source: Store.LabelSource?) -> Bool { source != .guess }

    public static func choiceAllowed(_ recording: Bool, _ source: Store.LabelSource?) -> Bool {
        !recording || source == .guess || source == .detected
    }

    /// The stored holds: valid scooter IDs, in order, once each.
    public static func holds(_ stored: String?) -> [String] {
        var result: [String] = []
        guard let stored else { return result }
        // Java's trim(): characters at or below a space.
        let scalars = Array(stored.unicodeScalars)
        var start = 0, end = scalars.count
        while start < end && scalars[start].value <= 0x20 { start += 1 }
        while end > start && scalars[end - 1].value <= 0x20 { end -= 1 }
        let trimmed = String(String.UnicodeScalarView(scalars[start..<end]))
        for id in trimmed.components(separatedBy: " ") where !id.isEmpty && ChargeJava.validProfile(id) && !result.contains(id) { result.append(id) }
        return result
    }

    public static func store(_ holds: [String]) -> String { holds.joined(separator: " ") }
}
