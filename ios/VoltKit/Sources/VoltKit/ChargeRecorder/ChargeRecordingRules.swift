// Ports of the rules around a charge recording that are not the store itself: ChargeRecoveryPolicy (riding out a
// Bluetooth loss during a recording), ChargeInvite (Battery & charging's invite to record charges), ChargeEstimateTip
// (the charge time tips under the estimate) and RecordChargerHint (the "this looks like the other charger" tip).
// Pure rules; the caller supplies readings, clocks and stored answers. Preference names are Android's.
import Foundation

/// In-process recovery for one explicitly started capture; never persisted or auto-resumed (ChargeRecoveryPolicy.java).
public final class ChargeRecoveryPolicy {
    public typealias Store = ChargeSessionStore
    public static let RECOVERY_TIMEOUT_MS: Int64 = 5 * 60 * 1000
    private let profile, serial: String
    private let startedMono, disconnectSequence: Int64
    private var interruptedMono: Int64 = 0

    /// Nil where Java throws: a verified scooter (profile and serial) and a start time are required.
    public init?(profile: String?, serial: String?, startedMono: Int64, disconnectSequence: Int64) {
        guard let profile, !profile.isEmpty, let serial, !serial.isEmpty, startedMono > 0 else { return nil }
        self.profile = profile; self.serial = serial; self.startedMono = startedMono; self.disconnectSequence = disconnectSequence
    }

    public var recovering: Bool { interruptedMono > 0 }
    public func remainingMs(_ now: Int64) -> Int64 { recovering ? Swift.max(0, Self.RECOVERY_TIMEOUT_MS &- (now &- interruptedMono)) : 0 }

    public struct Result: Equatable, Sendable {
        public let stop: Store.Stop?
        public let record, beganRecovery, resumed: Bool
    }
    private func stop(_ reason: Store.Stop) -> Result { Result(stop: reason, record: false, beganRecovery: false, resumed: false) }

    public func evaluate(now: Int64, selectedProfile: String?, savedSerial: String?, intentionalDisconnects: Int64, permissions: Bool,
                         bluetoothOn: Bool, connected: Bool, ready: Bool, recoverable: Bool, transportSerial: String?, frame: Store.Frame?) -> Result {
        if intentionalDisconnects != disconnectSequence { return stop(.stopped) }
        if profile != selectedProfile { return stop(.profileChanged) }
        if serial != savedSerial { return stop(.identityChanged) }
        if !permissions { return stop(.permissionLost) }
        if !bluetoothOn { return stop(.bluetoothOff) }
        if now < startedMono || now &- startedMono >= Store.MAX_SESSION_MS { return stop(.limit) }
        if recovering && (now < interruptedMono || remainingMs(now) == 0) { return stop(.recoveryTimeout) }
        if !connected {
            if !recoverable { return stop(.connectionFailed) }
            let began = !recovering
            if began { interruptedMono = now }
            return Result(stop: nil, record: false, beganRecovery: began, resumed: false)
        }
        if let transportSerial, !transportSerial.isEmpty, serial != transportSerial { return stop(.identityChanged) }
        if recovering {
            guard ready, serial == transportSerial, let frame else { return Result(stop: nil, record: false, beganRecovery: false, resumed: false) }
            if afterLoss(frame.state, now) && frame.state!.value! != 1 && afterLoss(frame.soc, now) && frame.soc!.value! < 99 {
                if frame.state!.value! != 0 { return stop(.chargingEnded) }
                interruptedMono = 0
                return Result(stop: nil, record: true, beganRecovery: false, resumed: true)
            }
            if (!frame.usable() && !frame.usableCompletion() && !(frame.usableChargingEnded() && frame.soc!.value! >= 99)) || !afterLoss(frame.state, now)
                || !afterLoss(frame.soc, now) || !afterLoss(frame.voltage, now) || !afterLoss(frame.current, now) {
                return Result(stop: nil, record: false, beganRecovery: false, resumed: false)
            }
            interruptedMono = 0
            return Result(stop: nil, record: true, beganRecovery: false, resumed: true)
        }
        return Result(stop: nil, record: ready && serial == transportSerial, beganRecovery: false, resumed: false)
    }

    private func afterLoss(_ value: Store.Value?, _ now: Int64) -> Bool { Store.fresh(value, now) && value!.mono > interruptedMono }
}

/// Battery & charging's invite to record charges and send them to Volt (ChargeInvite.java).
public enum ChargeInvite {
    /// app_settings: the person's answer, DISMISSED or SENT; absent while the banner still shows.
    public static let KEY = "charge_invite"
    public static let DISMISSED = "dismissed", SENT = "sent"

    /// Whether the banner shows: a scooter is chosen and the stored answer is neither DISMISSED nor SENT.
    public static func shows(_ scooterChosen: Bool, _ stored: Any?) -> Bool { scooterChosen && !answered(stored) }
    /// Whether a stored value is an answer that hides the banner for good (a string, exactly).
    public static func answered(_ stored: Any?) -> Bool {
        guard let text = stored as? String else { return false }
        return text == DISMISSED || text == SENT
    }

    /// Email to Volt's hand-over to an email app, for the SENT answer: stored when Volt stops after handing it over.
    public struct HandOver: Sendable {
        private enum State { case idle, opened, away }
        private var state = State.idle
        public init() {}
        public mutating func opened() { state = .opened }
        public mutating func paused() { if state == .opened { state = .away } }
        /// True when that stop means an app took the email, so the answer is stored (once).
        public mutating func stopped(interactive: Bool, changing: Bool) -> Bool {
            if state == .idle || !interactive || changing { return false }
            state = .idle
            return true
        }
        public mutating func resumed() { if state == .away { state = .idle } }
        public var pending: Bool { state != .idle }
    }
}

/// The tips under the charge time estimate (ChargeEstimateTip.java).
public enum ChargeEstimateTip {
    public enum Tip: String, CaseIterable, Sendable {
        case keepOn = "keep_on", noRecordings = "no_recordings", otherCharger = "other_charger"
        /// Its "Don't show again" preference.
        public var hiddenKey: String { ChargeEstimateTip.HIDDEN_PREFIX + rawValue }
        /// Java's enum name.
        public var javaName: String { self == .keepOn ? "KEEP_ON" : self == .noRecordings ? "NO_RECORDINGS" : "OTHER_CHARGER" }
    }
    public static let HIDDEN_PREFIX = "estimate_tip_hidden_"

    public static func choose(_ timeShown: Bool, _ recordingsSaved: Bool?, _ recording: Bool, otherCharger: Bool = false,
                              _ stored: [String: Any]?) -> Tip? {
        if !timeShown { return nil }
        if otherCharger && !hidden(.otherCharger, stored) { return .otherCharger }
        if recordingsSaved == false && !recording && !hidden(.noRecordings, stored) { return .noRecordings }
        return nil
    }
    public static func withCharger(_ chosen: Tip?, _ timeShown: Bool, _ otherCharger: Bool, _ stored: [String: Any]?) -> Tip? {
        timeShown && otherCharger && !hidden(.otherCharger, stored) ? .otherCharger : chosen
    }
    public static func withKeepOn(_ chosen: Tip?, _ timeShown: Bool, _ keepOn: Bool) -> Tip? { timeShown && keepOn ? .keepOn : chosen }
    /// Hidden only by a stored Boolean true.
    public static func hidden(_ tip: Tip, _ stored: [String: Any]?) -> Bool {
        guard let value = stored?[tip.hiddenKey] as? Bool else { return false }
        return value
    }
    /// Whether this scooter has saved recordings, from the snapshot: false for none at all, true when this scooter has
    /// evidence, nil when recordings exist but none of this scooter's taught anything yet.
    public static func savedFromSnapshot(_ savedSessions: Int, _ scooterEvidence: Bool) -> Bool? {
        if savedSessions <= 0 { return false }
        return scooterEvidence ? true : nil
    }
    public static func icon(_ tip: Tip) -> String {
        switch tip { case .noRecordings: return "chart"; case .otherCharger: return "bolt"; case .keepOn: return "lock" }
    }
}

/// "This looks like the other charger": a live power far from the only learned curve's, sustained (RecordChargerHint.java).
public final class RecordChargerHint {
    public typealias Store = ChargeSessionStore
    public static let FAR_ABOVE = 1.8, FAR_BELOW = 0.5, MIN_APART_W = 50.0
    static let MATCH_LOW = 0.65, MATCH_HIGH = 1.35
    public static let SETTLE_MS: Int64 = 60_000, SUSTAIN_MS: Int64 = 60_000
    public static let MAX_SOC = 90.0

    private var profile: String?
    private var settleFrom: Int64 = 0, lastFrame: Int64 = 0, lastNow: Int64 = 0, lastValid: Int64 = 0, runStart: Int64 = 0, runLast: Int64 = 0
    private var recorded: Store.Charger?
    private var direction = 0
    private var relinked = false
    private var lastSoc = Double.nan

    public init() {}

    public static func farOff(_ saved: Double, _ live: Double) -> Bool {
        if !saved.isFinite || !live.isFinite || saved < 1 || live < 1 { return false }
        if live >= saved * MATCH_LOW && live <= saved * MATCH_HIGH { return false }
        return (live >= saved * FAR_ABOVE || live <= saved * FAR_BELOW) && abs(live - saved) >= MIN_APART_W
    }
    public static func otherFamily(_ recorded: Store.Charger?, _ direction: Int) -> Store.Charger? {
        if recorded == .stock && direction > 0 { return .highSpeed }
        if recorded == .highSpeed && direction < 0 { return .stock }
        return nil
    }
    public static func show(_ charging: Bool, _ sustained: Bool, _ recording: Bool, _ slowed: Bool, _ learns: Bool) -> Bool {
        charging && sustained && !recording && !slowed && learns
    }
    public static func show(_ charging: Bool, _ sustained: Bool, _ recording: Bool, _ source: Store.LabelSource?, _ suggested: Store.Charger?,
                            _ slowed: Bool, _ learns: Bool) -> Bool {
        show(charging, sustained, false, slowed, learns) && suggested != nil && (!recording || fileable(source, suggested))
    }
    public static func fileable(_ source: Store.LabelSource?, _ suggested: Store.Charger?) -> Bool { source == .guess && suggested != nil }

    public func reset() {
        profile = nil; recorded = nil
        settleFrom = 0; lastFrame = 0; lastNow = 0; lastValid = 0
        lastSoc = .nan; relinked = false
        clearRun()
    }
    public func disconnected() { relinked = true }

    public func observe(profile: String?, charging: Bool, soc: Double?, volts: Double?, amps: Double?, frameMs: Int64, nowMs: Int64,
                        stock: Store.Curve?, fast: Store.Curve?) {
        guard let profile, !profile.isEmpty, nowMs > 0 else { return }
        if !charging || profile != self.profile || nowMs < lastNow || lastValid > 0 && nowMs &- lastValid > ChargerDetection.RETAIN_MS
            || Self.usable(soc, 0, 100) && soc! <= lastSoc - 1 { reset() }
        if !charging { return }
        if self.profile == nil { self.profile = profile; settleFrom = frameMs > 0 ? frameMs : 0 }
        lastNow = nowMs
        guard Self.usable(soc, 0, 100), Self.usable(volts, 10, 120), let amps, amps.isFinite, abs(amps) > 0, abs(amps) <= 40, frameMs > 0,
              frameMs <= nowMs, frameMs >= lastFrame, frameMs != lastFrame else { return }
        let soc = soc!, volts = volts!
        if relinked || settleFrom == 0 || lastFrame > 0 && frameMs &- lastFrame > ChargerDetection.MAX_CONTINUITY_GAP_MS {
            settleFrom = frameMs; relinked = false; clearRun()
        }
        lastFrame = frameMs; lastValid = nowMs; lastSoc = soc
        let only = stock != nil && fast == nil ? stock : fast != nil && stock == nil ? fast : nil
        guard let only, soc < Self.MAX_SOC, frameMs &- settleFrom >= Self.SETTLE_MS else { clearRun(); return }
        guard let saved = only.familyWatts(soc) else { return }
        let live = volts * abs(amps)
        if !Self.farOff(saved, live) { clearRun(); return }
        let way = live > saved ? 1 : -1
        if runStart == 0 || way != direction || only.charger != recorded { runStart = frameMs; direction = way; recorded = only.charger }
        runLast = frameMs
    }

    public func sustained(_ profile: String?, _ nowMs: Int64) -> Bool {
        guard let profile, profile == self.profile else { return false }
        return runStart > 0 && runLast &- runStart >= Self.SUSTAIN_MS && nowMs >= lastValid && nowMs &- lastValid <= ChargerDetection.MAX_CONTINUITY_GAP_MS
    }
    public func otherFamily(_ profile: String?, _ nowMs: Int64) -> Store.Charger? { sustained(profile, nowMs) ? Self.otherFamily(recorded, direction) : nil }

    private func clearRun() { runStart = 0; runLast = 0; direction = 0 }
    private static func usable(_ value: Double?, _ low: Double, _ high: Double) -> Bool {
        guard let value else { return false }
        return value.isFinite && value >= low && value <= high
    }
}
