// DEBUG builds only: the iPhone's parked hardware sweep, the counterpart of Android's run-hardware-sweep.py settings
// step. It walks a hard-coded list of the scooter's controls one at a time through the gate (Session.change and
// Session.lock only: it never builds a frame and never bypasses CapabilityResolver or MutationGate), changes each to one
// other allowed value, waits for the scooter's readback, puts it back, waits for that readback, and reports.
//
// Safety, in order:
// - only controls on `include` are ever written (each with why it is safe to flip for a few seconds on a parked
//   scooter); speed, limits, lock duration, scheduled charging, the clock, anything Experimental or sensitive never are;
// - a fresh parked (stationary) motion report is required before every step, on the session the sweep started on;
// - before each change, the control and its original value go to a trail on disk, cleared only once the restore is
//   confirmed; the next launch shows an unfinished step first and a run refuses until it is acknowledged;
// - lock runs only when asked for, and only with fresh reports that the scooter is parked, not charging, and of its
//   lock state; after a link drop the lock is never re-sent on the new connection: the sweep stops and reports it;
// - every other change is restored: the gate decides when (a restore waits, bounded, for the scooter to be parked
//   again; an unlock is a recovery and needs no parked report), attempts are spaced, two retries, then the whole sweep
//   stops with that control reported first;
// - a link drop, motion, a refusal that applies to every control or anything unexpected stops the sweep (after the
//   step in hand is restored); a refused change is never retried;
// - the before/after comparison never claims a check it didn't make. List mode only reads.

#if DEBUG
#if canImport(CommonCrypto)
import CommonCrypto
#endif
import Foundation

public enum HardwareSweep {
    /// The controls the sweep may write, and why each is safe to flip and restore on a parked scooter. All are ordinary
    /// (not Experimental, not sensitive) toggles or choices, and every one is named in VERIFICATION.txt lines 2008-2021
    /// (1.13.0, November 9, 2026): Android's run-hardware-sweep.py --parked, step "settings", on the owner's UT5 MAX,
    /// parked: "23 settings were each changed, read back and confirmed restored to their original value: cruise
    /// control, energy recovery, headlight, auto sensor, traction control, turn sound, display units, range algorithm,
    /// ..., hill start assist, parking assist, hill descent control, and the line light and star light with each one's
    /// pattern, color and boost color" (lines 2012-2017). The same 23-control settings step passed again on that scooter
    /// at lines 1688-1697 (1.13.1, November 13) and 629-643 (2.0.5, November 24). A control is written only when the
    /// resolver also offers it for this model now. Names and behaviour as ControlsText and FEATURES.txt give them.
    public static let include: [(key: String, why: String)] = [
        ("cruise_control", "Cruise control: a riding aid that acts only at speed; parked it does nothing. Parked-only in the gate."),
        ("energy_recovery", "Energy recovery: regen strength when braking or coasting; parked it does nothing and it never raises speed. One level only."),
        ("traction_control", "Traction control: acts only on a slipping wheel while riding; parked it does nothing. Parked-only in the gate."),
        ("hill_start_assist", "Walk Assist: follows your push in Walk mode (brake stops it); with nobody pushing a parked scooter it does nothing."),
        ("parking_assist", "Power Assist: Boost with full throttle uphill in Sport mode; parked, with no throttle, it does nothing."),
        ("hill_descent_control", "Hill descent control: limits speed while descending without braking; parked it does nothing."),
        ("headlight", "Tail light (legacy key, opcode 0x54): the tail light setting; Volt's readback confirms the setting, not the lamp."),
        ("auto_sensor", "Automatic lights: ambient sensing for the headlight and tail light; lights only."),
        ("turn_sound", "Turn signal sound: the indicator's sound; sound only."),
        ("range_algorithm", "Range estimate: which estimate the scooter shows; changes the estimate only."),
        ("line_light", "Line lights on or off: lights only."),
        ("line_pattern", "Line lights pattern: lights only."),
        ("line_color", "Line lights color: lights only."),
        ("line_boost_color", "Line lights Boost color: lights only."),
        ("star_light", "Star lights on or off: lights only."),
        ("star_pattern", "Star lights pattern: lights only."),
        ("star_color", "Star lights color: lights only."),
        ("star_boost_color", "Star lights Boost color: lights only."),
    ]
    public static var includeKeys: [String] { include.map(\.key) }

    /// Controls the sweep never writes whatever the resolver says, and why (read and reported only).
    public static let neverWritten: [String: String] = [
        "maximum_speed": "Speed: never written by the sweep.",
        "speed_limit": "A speed limit: never written by the sweep.",
        "drive_speed_limit": "A speed limit: never written by the sweep.",
        "start_speed": "Start speed: never written by the sweep.",
        "dual_drive": "Drive power: could raise what the scooter delivers; never written.",
        "acceleration": "Experimental, and could raise acceleration: never written.",
        "overspeed_control": "Experimental, and speed-related: never written.",
        "long_range_mode": "Experimental, and limits power: never written.",
        "low_power": "Limits power and speed; turning it off would raise them: never written.",
        "charge_limit": "A limit, and part of the charging plan: never written.",
        "display_units": "Changes the units the scooter reads its speed settings in: never written.",
        "lock_expiry": "Lock duration interacts with the handlebar PIN: never written.",
        "timed_charging": "Scheduled charging: never written.",
        "charge_start": "Scheduled charging start: never written.",
        "clock_sync": "The scooter's clock: never written.",
        "prompt_tone": "Experimental: never written.",
        "proximity_key": "Not in the gate: never written.",
        "pin": "Not in the gate: never written.",
        "lock": "Lock and unlock run only with -VoltSweepLock.",
    ]

    /// How long the sweep waits for a fresh status or a reconnect before it gives up.
    public static let waitForReadyMs: Int64 = 30_000
    /// How long it waits for a fresh parked report, or for the gate to offer a control, before a step.
    public static let waitForAvailableMs: Int64 = 12_000
    /// How long one restore attempt waits for the gate to admit it (for the scooter to be parked again).
    public static let restoreWaitMs: Int64 = 30_000
    /// The pause between restore attempts.
    public static let restoreGapMs: Int64 = 2_000
    /// Longer than Session.changeTimeoutMs, so the session's own timeout always ends a change first.
    public static let changeWaitMs: Int64 = 12_000
    public static let pollMs: Int64 = 100
    /// Restore attempts in all: the first and two retries.
    public static let restoreAttempts = 3
    /// A pause between steps, so the next read is after the last change.
    public static let settleMs: Int64 = 600
    /// How fresh the charging reports must be for the lock step (ReadingFreshness for charging_state).
    public static let chargingFreshMs: Int64 = 15_000
    /// The charging start time's reading, compared before and after (the sweep never writes it).
    public static let chargeStartReading = "scheduled_charge_time_raw"

    /// Gate refusals that apply to every control: the sweep stops on these rather than skipping one control.
    static let globalReasons: Set<CapabilityResolver.Reason> = [
        .notConnected, .statusStale, .moving, .noMotionReport, .warningActive, .ownerOnly, .identityConflict,
        .modelNotIdentified, .fullPidNeeded, .modelNotMapped, .productUnsupported, .transportUnsupported, .discoveryActive,
        .testActive, .recording, .busy,
    ]
    /// Refusals that can clear by themselves: before a step the sweep waits, then stops; a restore waits longer.
    static let transientReasons: Set<CapabilityResolver.Reason> = [.statusStale, .noMotionReport, .busy, .moving, .warningActive]

    public enum Mode: String, Codable, Sendable { case list, run }

    /// What the launch arguments ask for: `-VoltHardwareSweep list|run`, `-VoltSweepLock` for the lock step, and
    /// `-VoltSweepAcknowledgeUnfinished` to run after an earlier sweep left an unfinished step.
    public struct Options: Equatable, Sendable {
        public var mode: Mode
        public var lock: Bool
        public var acknowledgeUnfinished: Bool
        public init(mode: Mode, lock: Bool = false, acknowledgeUnfinished: Bool = false) {
            self.mode = mode; self.lock = lock; self.acknowledgeUnfinished = acknowledgeUnfinished
        }

        public static let acknowledgeArgument = "-VoltSweepAcknowledgeUnfinished"

        /// nil when the arguments don't ask for a sweep (or name an unknown mode).
        public static func parse(_ arguments: [String]) -> Options? {
            guard let at = arguments.firstIndex(of: "-VoltHardwareSweep"), at + 1 < arguments.count,
                  let mode = Mode(rawValue: arguments[at + 1]) else { return nil }
            return Options(mode: mode, lock: arguments.contains("-VoltSweepLock"),
                           acknowledgeUnfinished: arguments.contains(acknowledgeArgument))
        }
    }

    public struct PlannedStep: Codable, Equatable, Sendable {
        public let control: String
        public let label: String
        public let from: Int
        public let to: Int
        public let fromLabel: String
        public let toLabel: String
        public let why: String
    }

    public struct Skipped: Codable, Equatable, Sendable {
        public let control: String
        public let reason: String
    }

    public struct Plan: Codable, Equatable, Sendable {
        public var steps: [PlannedStep]
        public var skipped: [Skipped]
    }

    /// The trail of a step in hand: written before its change is sent, cleared once its restore is confirmed.
    /// The saved scooter a sweep runs on: its id, the name the scooter list shows, and (when known) its serial's last 4
    /// and its address tag, so a trail still matches the scooter after it is forgotten and added again (a new id).
    public struct ScooterRef: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public var serialLast4: String
        public var addressTag: String
        /// The same address's tag without the salt (HardwareSweep.addressTag with an empty salt): trails written before
        /// the salt carry that one, and still match (F06).
        public var legacyAddressTag: String
        public init(id: String, name: String, serialLast4: String = "", addressTag: String = "", legacyAddressTag: String = "") {
            self.id = id; self.name = name; self.serialLast4 = serialLast4; self.addressTag = addressTag; self.legacyAddressTag = legacyAddressTag
        }
        /// A trail entry that names no readable scooter (an unreadable file) belongs to every scooter.
        public static let anyScooter = "*"
    }

    /// The unfinished entry a run on this scooter shows: one surely its own first, else one that may be (a serial match).
    static func firstUnfinished(_ entries: [TrailEntry], _ scooter: ScooterRef) -> TrailEntry? {
        entries.first { $0.surelyBelongs(to: scooter) } ?? entries.first { $0.belongs(to: scooter) }
    }

    /// A short tag for a hardware address (either byte order gives the same tag): the first 4 bytes of the SHA-256 of
    /// this install's secret salt and the address in its lower byte order, as hex. It matches a scooter without putting
    /// its address in the trail file or the report, and without the salt (kept on this phone only) it can't be searched
    /// for from a known address or prefix.
    public static func addressTag(_ address: HardwareAddress, salt: [UInt8]) -> String {
        let reversed = Array(address.bytes.reversed())
        let input = salt + (address.bytes.lexicographicallyPrecedes(reversed) ? address.bytes : reversed)
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(input, CC_LONG(input.count), &digest)
        #else
        let digest = LinuxTestSHA256.hash(input)   // Linux CI only (LinuxTestCrypto.swift)
        #endif
        return Hex.string(Array(digest.prefix(4)))
    }

    /// Where this install's salt for address tags is kept (DEBUG builds' settings only).
    public static let addressSaltKey = "debug.sweep.address-salt"

    /// This install's 16-byte salt, made once at random and kept in `defaults`.
    public static func addressSalt(_ defaults: UserDefaults) -> [UInt8] {
        if let kept = defaults.data(forKey: addressSaltKey), kept.count == 16 { return [UInt8](kept) }
        var random = SystemRandomNumberGenerator()
        let made = (0..<16).map { _ in UInt8.random(in: 0...255, using: &random) }
        defaults.set(Data(made), forKey: addressSaltKey)
        return made
    }

    public struct TrailEntry: Codable, Equatable, Sendable {
        public var scooterID: String
        public var scooterName: String
        public var serialLast4: String
        /// HardwareSweep.addressTag of the scooter's address (nil: unknown, or a trail from before tags).
        public var addressTag: String?
        public let control: String
        public let original: Int
        public let originalLabel: String
        public let target: Int
        public let targetLabel: String
        public let startedUTC: String
        public init(scooterID: String, scooterName: String, serialLast4: String = "", addressTag: String? = nil, control: String,
                    original: Int, originalLabel: String, target: Int, targetLabel: String, startedUTC: String) {
            self.scooterID = scooterID; self.scooterName = scooterName; self.serialLast4 = serialLast4; self.addressTag = addressTag
            self.control = control; self.original = original; self.originalLabel = originalLabel; self.target = target
            self.targetLabel = targetLabel; self.startedUTC = startedUTC
        }
        /// The scooter this entry names, for matching another entry against it.
        public var scooter: ScooterRef {
            ScooterRef(id: scooterID, name: scooterName, serialLast4: serialLast4, addressTag: addressTag ?? "")
        }
        /// How this entry matches that scooter: an unreadable entry is every scooter's (`.id`); then the saved id; then,
        /// so a trail survives the scooter being forgotten and added again, the address tag when both know one (a
        /// different address rules it out), else the serial's last 4 when both know them.
        public enum Match: Equatable { case id, tag, serial }
        public func match(_ scooter: ScooterRef) -> Match? {
            if scooterID == ScooterRef.anyScooter || scooterID == scooter.id { return .id }
            if let tag = addressTag, !tag.isEmpty, !scooter.addressTag.isEmpty {
                return tag == scooter.addressTag || (!scooter.legacyAddressTag.isEmpty && tag == scooter.legacyAddressTag) ? .tag : nil
            }
            return !serialLast4.isEmpty && serialLast4 == scooter.serialLast4 ? .serial : nil
        }
        /// Whether this entry may be that scooter's, so a run asks first: any match (a wrong one only asks; a miss would
        /// hide a step that may be left changed).
        public func belongs(to scooter: ScooterRef) -> Bool { match(scooter) != nil }
        /// Whether this entry is surely that scooter's, so clearing or replacing it is safe: the id or the address tag.
        /// A serial-only match (four characters another scooter may share) asks, and is never cleared.
        public func surelyBelongs(to scooter: ScooterRef) -> Bool { match(scooter).map { $0 != .serial } ?? false }
        /// "on Commuter (serial ending 4567)".
        public var whose: String { "on \(scooterName.isEmpty ? "an unknown scooter" : scooterName)" + (serialLast4.isEmpty ? "" : " (serial ending \(serialLast4))") }
    }

    /// A control this run may have left changed: what it was, and what it reads now (nil: unknown).
    public struct LeftChanged: Codable, Equatable, Sendable {
        public let control: String
        public let original: Int
        public let originalLabel: String
        public let now: Int?
        public let nowLabel: String?
        /// Whether `now` is from the after-snapshot; false: the last value seen before it (or none), not re-read at the end.
        public var rereadAtEnd = true
    }

    public struct StepRecord: Codable, Equatable, Sendable {
        public let control: String
        public var from: Int
        public var to: Int
        public var fromLabel: String
        public var toLabel: String
        public var changeConfirmed = false
        public var changeNote = ""
        public var changeMs: Int64 = 0
        public var restored = false
        public var restoreAttempts = 0
        public var restoreNote = ""
        public var restoreMs: Int64 = 0
        public var lastReported: Int?
    }

    public struct Difference: Codable, Equatable, Sendable {
        public let control: String
        public let before: Int?
        public let after: Int?
        public let swept: Bool
    }

    public struct Report: Codable, Equatable, Sendable {
        public var appBuild = ""
        public var model = ""
        public var serialLast4 = ""
        public var mode: Mode = .list
        public var lockRequested = false
        public var startedUTC = ""
        public var finishedUTC = ""
        public var verdict = ""
        /// The first thing to read, one line each: every control this run may have left changed (its original value and
        /// what it reads now), then a missing after-snapshot, then why the sweep stopped, then an earlier sweep's
        /// unfinished step. Empty when nothing went wrong. Built at the end from the fields below.
        public var trouble = ""
        public var leftChanged: [LeftChanged] = []
        public var stopReason = ""
        /// This scooter's unfinished step from an earlier sweep, in words (empty: none).
        public var earlierNote = ""
        /// Other scooters' unfinished steps: shown, never blocking.
        public var otherUnfinished: [TrailEntry] = []
        /// Settings the after-snapshot couldn't re-read after the last step: listed, never counted as equal.
        public var notReread: [String] = []
        /// Settings with no original recorded (the first snapshot didn't have them, even after waiting for a full
        /// status): listed, never compared.
        public var noOriginal: [String] = []
        /// Readings left out of readingsAfter: none of them was re-read after the last step.
        public var readingsNotReread: [String] = []
        /// An unfinished step an earlier sweep left on disk, what it reads now (if known), and whether this run was
        /// told to go ahead anyway.
        public var unfinished: TrailEntry?
        public var unfinishedNow: Int?
        public var unfinishedAcknowledged = false
        public var plan = Plan(steps: [], skipped: [])
        public var steps: [StepRecord] = []
        public var settingsBefore: [String: Int] = [:]
        public var settingsAfter: [String: Int] = [:]
        /// No after-snapshot could be taken: nothing was compared.
        public var afterMissing = false
        public var readingsBefore: [String: String] = [:]
        public var readingsAfter: [String: String] = [:]
        public var differences: [Difference] = []
        public var stopped = false
    }

    // MARK: the plan

    /// Readings left out of the report: serials (only the last 4 characters of the scooter's are kept, separately).
    static func reportable(_ key: String) -> Bool {
        let k = key.lowercased()
        return !(k.contains("serial") || k.contains("mac") || k.contains("address") || k.contains("pin") || k.contains("key"))
    }

    /// Every setting the resolver can read now (control → value), and the charging start time's reading.
    public static func settings(_ s: Session) -> [String: Int] {
        var out: [String: Int] = [:]
        for d in s.decisions() where d.feature != "pin" {
            if let v = d.feature == "lock" ? s.lastReported("lock", d) : d.current { out[d.feature] = v }
        }
        if let start = s.telemetry.number(chargeStartReading) { out[chargeStartReading] = Int(start) }
        return out
    }

    /// The readings with a value (only those read after `sinceMs`, when given).
    public static func readings(_ s: Session, since sinceMs: Int64? = nil) -> [String: String] {
        var out: [String: String] = [:]
        for m in s.telemetry.metrics where reportable(m.key) && (sinceMs.map { m.updatedMs > $0 } ?? true) {
            if let v = m.value { out[m.key] = v }
        }
        return out
    }

    /// Settings the resolver offers with a readable field that has no value now (a short status leaves them out).
    static func unread(_ s: Session) -> [String] {
        var out = s.decisions().filter { $0.feature != "pin" && $0.variant?.readable == true && current(s, $0.feature) == nil }.map(\.feature)
        // The charging start time's reading too (compared, never written), on a model with scheduled charging.
        // The model rule's support, not the catalog's entry (every model has a charge_start decision).
        if s.decisions().contains(where: { $0.feature == "charge_start" && $0.support == .knownEncoding }), s.telemetry.number(chargeStartReading) == nil {
            out.append(chargeStartReading)
        }
        return out.sorted()
    }

    /// A control's value by its newest report (the lock by the newer of its status read and push).
    static func current(_ s: Session, _ key: String) -> Int? {
        guard let d = s.decisions().first(where: { $0.feature == key }) else { return nil }
        return key == "lock" ? s.lastReported("lock", d) : d.current
    }

    /// One other allowed value: a toggle's opposite, a choice's next value in the catalogue's order (its previous one at
    /// the end).
    public static func neighbour(_ d: CapabilityResolver.Decision, of value: Int) -> Int? {
        let choices = d.values
        guard let at = choices.firstIndex(of: value) else { return nil }
        let candidate = at + 1 < choices.count ? choices[at + 1] : (at > 0 ? choices[at - 1] : nil)
        guard let candidate, candidate != value, d.allows(candidate) else { return nil }
        return candidate
    }

    private static func age(_ s: Session, _ key: String, _ nowMs: Int64) -> Int64 {
        s.telemetry.metric(key).map { $0.updatedMs < 0 ? -1 : nowMs - $0.updatedMs } ?? -1
    }

    private static func fresh(_ s: Session, _ key: String, _ nowMs: Int64) -> Bool {
        let a = age(s, key, nowMs)
        return a >= 0 && a <= chargingFreshMs && s.telemetry.number(key) != nil
    }

    /// Whether reports within chargingFreshMs show the scooter charging: a charging state other than 0, or a current of
    /// at least ScooterPowerState.chargingCurrentA. One window for both, the same one the not-charging check uses, so a
    /// charging current too old for the status window but within this one still refuses the lock step.
    public static func charging(_ s: Session, nowMs: Int64) -> Bool {
        if fresh(s, "charging_state", nowMs), s.telemetry.number("charging_state") != 0 { return true }
        guard fresh(s, "current_a", nowMs), let amps = s.telemetry.number("current_a") else { return false }
        return abs(amps) >= ScooterPowerState.chargingCurrentA
    }

    /// Why the lock step can't run now, or nil when it can. It fails closed: it needs the launch argument and fresh
    /// reports that the scooter isn't charging (a fresh charging state of 0, and no fresh charging current), that it is
    /// parked (a fresh motion report with no motion), and of its lock state.
    public static func lockRefusal(_ s: Session, options: Options, nowMs: Int64) -> String? {
        guard options.lock else { return "Lock runs only with -VoltSweepLock." }
        guard s.state == .ready else { return "Not connected." }
        if charging(s, nowMs: nowMs) { return "The scooter is charging." }
        guard fresh(s, "charging_state", nowMs), s.telemetry.number("charging_state") == 0 else {
            return "No fresh report that the scooter isn't charging."
        }
        if s.moving { return "The scooter is moving." }
        guard s.stationary else { return "No fresh parked motion report." }
        guard s.status.fresh(nowMs, CapabilityResolver.statusMaxAgeMs), current(s, "lock") != nil else { return "No fresh lock state." }
        return nil
    }

    /// The plan for this scooter now: what would change, to what, and what's skipped and why. Reads only.
    public static func plan(_ s: Session, options: Options, nowMs: Int64) -> Plan {
        var steps: [PlannedStep] = [], skipped: [Skipped] = []
        let decisions = s.decisions()
        let byKey = Dictionary(decisions.map { ($0.feature, $0) }, uniquingKeysWith: { a, _ in a })
        let why = Dictionary(include.map { ($0.key, $0.why) }, uniquingKeysWith: { a, _ in a })
        for (key, reason) in include {
            guard let d = byKey[key] else { skipped.append(Skipped(control: key, reason: "Not offered for this model.")); continue }
            if let refusal = refusal(d) { skipped.append(Skipped(control: key, reason: refusal)); continue }
            guard let from = d.current else { skipped.append(Skipped(control: key, reason: "No fresh reading.")); continue }
            guard let to = neighbour(d, of: from) else { skipped.append(Skipped(control: key, reason: "No other allowed value.")); continue }
            steps.append(PlannedStep(control: key, label: label(key), from: from, to: to, fromLabel: d.label(from), toLabel: d.label(to),
                                     why: reason))
        }
        if byKey["lock"] != nil {
            if let refusal = lockRefusal(s, options: options, nowMs: nowMs) {
                skipped.append(Skipped(control: "lock", reason: refusal))
            } else if let from = current(s, "lock") {
                steps.append(PlannedStep(control: "lock", label: label("lock"), from: from, to: from == 1 ? 0 : 1,
                                         fromLabel: lockLabel(from), toLabel: lockLabel(from == 1 ? 0 : 1),
                                         why: "Opt-in (-VoltSweepLock): parked, not charging, fresh lock state."))
            }
        }
        for d in decisions where why[d.feature] == nil && d.feature != "lock" {
            skipped.append(Skipped(control: d.feature, reason: neverWritten[d.feature] ?? "Not on the sweep's include list: read only."))
        }
        return Plan(steps: steps, skipped: skipped)
    }

    static func lockLabel(_ v: Int) -> String { v == 1 ? "Locked" : "Unlocked" }

    /// Why this include-list control can't be swept, or nil: defensive checks first (never Experimental or sensitive),
    /// then the gate's own reason.
    static func refusal(_ d: CapabilityResolver.Decision) -> String? {
        let feature = ScooterCommands.feature(d.feature)
        if d.experimental || feature?.experimental == true { return "Experimental: never written." }
        if feature?.sensitive == true { return "Sensitive: never written." }
        if neverWritten[d.feature] != nil { return neverWritten[d.feature] }
        if !d.available { return d.reasonText.isEmpty ? "Not available now (\(d.reason.rawValue))." : d.reasonText }
        return nil
    }

    static func label(_ key: String) -> String { ScooterCommands.feature(key)?.label ?? key }

    /// Readable text for the report beside the JSON.
    public static func text(_ r: Report) -> String {
        var lines: [String] = []
        if !r.trouble.isEmpty { lines += r.trouble.split(separator: "\n").map { "!! " + $0 } + [""] }
        if let u = r.unfinished {
            lines.append("Unfinished step from an earlier sweep \(u.whose) (started \(u.startedUTC) UTC): \(u.control) was \(u.originalLabel) "
                         + "(\(u.original)) and was being set to \(u.targetLabel) (\(u.target)); it now reads "
                         + (r.unfinishedNow.map(String.init) ?? "unknown") + "."
                         + (r.unfinishedAcknowledged ? " Acknowledged with \(Options.acknowledgeArgument)." : ""))
            lines.append("")
        }
        for u in r.otherUnfinished {
            lines.append("Another scooter's unfinished step \(u.whose) (started \(u.startedUTC) UTC): \(u.control) was \(u.originalLabel) "
                         + "(\(u.original)), being set to \(u.targetLabel) (\(u.target)). It doesn't block this scooter.")
        }
        if !r.otherUnfinished.isEmpty { lines.append("") }
        lines.append("Volt for iPhone hardware sweep (\(r.mode.rawValue))")
        lines.append("Verdict: \(r.verdict)")
        lines.append("App build: \(r.appBuild)   Model: \(r.model)   Serial ends: \(r.serialLast4)")
        lines.append("Started \(r.startedUTC) UTC, finished \(r.finishedUTC) UTC. Lock asked for: \(r.lockRequested ? "yes" : "no")")
        lines.append("")
        lines.append(r.mode == .list ? "Plan (nothing was changed):" : "Steps:")
        if r.mode == .list {
            for p in r.plan.steps { lines.append("  \(p.control): \(p.fromLabel) -> \(p.toLabel) -> \(p.fromLabel)") }
        }
        for s in r.steps {
            lines.append("  \(s.control): \(s.fromLabel) -> \(s.toLabel) " + (s.changeConfirmed ? "confirmed" : "NOT confirmed")
                         + " in \(s.changeMs) ms; restored " + (s.restored ? "yes" : "NO")
                         + " (\(s.restoreAttempts) attempt\(s.restoreAttempts == 1 ? "" : "s"), \(s.restoreMs) ms)"
                         + (s.changeNote.isEmpty ? "" : "; change: \(s.changeNote)") + (s.restoreNote.isEmpty ? "" : "; restore: \(s.restoreNote)"))
        }
        lines.append("")
        lines.append("Skipped:")
        for s in r.plan.skipped { lines.append("  \(s.control): \(s.reason)") }
        lines.append("")
        if r.mode == .list && !r.noOriginal.isEmpty {
            lines.append("No original recorded (the first snapshot didn't have them): " + r.noOriginal.joined(separator: ", "))
        }
        if r.mode == .run {
            if r.afterMissing {
                lines.append("Before and after: the after-snapshot is MISSING, so nothing was compared. Check the swept controls by hand.")
            } else if r.settingsBefore.isEmpty {
                lines.append("Before and after: no snapshot was taken (nothing was changed).")
            } else if r.differences.isEmpty && r.notReread.isEmpty && r.noOriginal.isEmpty {
                lines.append("Before and after: every setting equals its original.")
            } else if r.differences.isEmpty {
                lines.append("Before and after: every re-read setting equals its original.")
            }
            if !r.afterMissing && !r.notReread.isEmpty {
                lines.append("  Not re-read after the last step (not compared): " + r.notReread.joined(separator: ", "))
            }
            if !r.noOriginal.isEmpty { lines.append("  No original recorded (not compared): " + r.noOriginal.joined(separator: ", ")) }
            for d in r.differences {
                lines.append("  " + (d.swept ? "SWEPT, NOT RESTORED: " : "Changed (not swept): ")
                             + "\(d.control) before \(d.before.map(String.init) ?? "unknown"), after \(d.after.map(String.init) ?? "unknown")")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Where the step in hand is kept until its restore is confirmed, so a killed app leaves a trail.
/// One entry per scooter, so one scooter's unfinished step never blocks or is cleared by another's sweep.
public protocol HardwareSweepTrail: AnyObject {
    func load() -> [HardwareSweep.TrailEntry]
    /// Replaces this entry's scooter's entry.
    func save(_ entry: HardwareSweep.TrailEntry) throws
    /// Clears this scooter's entry (and an entry that names no readable scooter): only one surely this scooter's (its
    /// id or address tag), never a serial-only match, unless it is `shown`: the entry the owner acknowledged (F08).
    func clear(_ scooter: HardwareSweep.ScooterRef, shown: HardwareSweep.TrailEntry?) throws
}

public extension HardwareSweepTrail {
    func clear(_ scooter: HardwareSweep.ScooterRef) throws { try clear(scooter, shown: nil) }
}

/// The trail as one small JSON file (the app's Documents/hardware-sweep-unfinished.json): an array of entries.
public final class FileHardwareSweepTrail: HardwareSweepTrail {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() -> [HardwareSweep.TrailEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let entries = try? JSONDecoder().decode([HardwareSweep.TrailEntry].self, from: data) { return entries }
        // A file that can't be read is still an unfinished step, on any scooter: show it rather than ignore it.
        return [HardwareSweep.TrailEntry(scooterID: HardwareSweep.ScooterRef.anyScooter, scooterName: "", control: "unknown (unreadable trail file)",
                                         original: -1, originalLabel: "unknown", target: -1, targetLabel: "unknown", startedUTC: "unknown")]
    }
    public func save(_ entry: HardwareSweep.TrailEntry) throws {
        let kept = load().filter { !$0.surelyBelongs(to: entry.scooter) }
        try write(kept + [entry])
    }
    public func clear(_ scooter: HardwareSweep.ScooterRef, shown: HardwareSweep.TrailEntry?) throws {
        let kept = load().filter { !$0.surelyBelongs(to: scooter) && $0 != shown }
        if kept.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        } else {
            try write(kept)
        }
    }
    private func write(_ entries: [HardwareSweep.TrailEntry]) throws {
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}

/// The trail in memory (tests).
public final class MemoryHardwareSweepTrail: HardwareSweepTrail {
    public var entries: [HardwareSweep.TrailEntry]
    /// Every save and clear, in order ("save cruise_control", "clear").
    public private(set) var events: [String] = []
    public var onSave: ((HardwareSweep.TrailEntry) -> Void)?
    public init(entries: [HardwareSweep.TrailEntry] = []) { self.entries = entries }
    public func load() -> [HardwareSweep.TrailEntry] { entries }
    public func save(_ entry: HardwareSweep.TrailEntry) throws {
        onSave?(entry); events.append("save \(entry.control)")
        entries = entries.filter { !$0.surelyBelongs(to: entry.scooter) } + [entry]
    }
    public func clear(_ scooter: HardwareSweep.ScooterRef, shown: HardwareSweep.TrailEntry?) throws {
        events.append("clear"); entries.removeAll { $0.surelyBelongs(to: scooter) || $0 == shown }
    }
}

/// What the sweep runs against: the connection's current session (a new one after a reconnect) and its clock.
public protocol HardwareSweepHost: AnyObject {
    /// The connection's session now, if any.
    var sweepSession: Session? { get }
    var sweepNowMs: Int64 { get }
    func sweepAfter(_ delayMs: Int64, _ work: @escaping () -> Void)
}

/// Runs one sweep, step by step, from the host's callbacks. Free of UI and Bluetooth.
public final class HardwareSweepRunner {
    public private(set) var report = HardwareSweep.Report()
    public private(set) var finished = false
    /// One line per event, for the progress screen.
    public var onProgress: ((String) -> Void)?
    public var onFinished: ((HardwareSweep.Report) -> Void)?

    private let host: HardwareSweepHost
    private let options: HardwareSweep.Options
    private let trail: HardwareSweepTrail
    /// The sweep's scooter; its serial's last 4 is filled in from the session once connected.
    private var scooter: HardwareSweep.ScooterRef
    /// When the last step (or the stop) ended: the after-snapshot uses only readings newer than this.
    private var lastStepEndMs: Int64 = 0
    private var queue: [HardwareSweep.PlannedStep] = []
    private var sweptKeys: Set<String> = []
    private let utc: () -> String
    /// The session the sweep started on: a different one between steps stops it.
    private weak var startSession: Session?
    /// Motion seen while the step in hand ran (its change or its restore): the sweep stops after that step.
    private var motionThisStep = false

    public init(host: HardwareSweepHost, options: HardwareSweep.Options, trail: HardwareSweepTrail, scooter: HardwareSweep.ScooterRef,
                appBuild: String, utc: @escaping () -> String = HardwareSweepRunner.utcNow) {
        self.host = host
        self.options = options
        self.trail = trail
        self.scooter = scooter
        self.utc = utc
        report.appBuild = appBuild
        report.mode = options.mode
        report.lockRequested = options.lock
    }

    public static func utcNow() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }

    public func start() {
        report.startedUTC = utc()
        let entries = trail.load()
        // One surely this scooter's first: a serial-only entry never hides a newer real one (F08).
        var unfinished = HardwareSweep.firstUnfinished(entries, scooter)
        report.otherUnfinished = entries.filter { !$0.belongs(to: scooter) }
        if let unfinished {
            report.unfinished = unfinished
            report.unfinishedAcknowledged = options.mode == .run && options.acknowledgeUnfinished
            progress("Unfinished step from an earlier sweep \(unfinished.whose): \(unfinished.control) was \(unfinished.originalLabel)")
        }
        for other in report.otherUnfinished { progress("Another scooter's unfinished step \(other.whose): \(other.control)") }
        progress("Waiting for the scooter's readings")
        waitReady(HardwareSweep.waitForReadyMs) { [weak self] s in
            guard let self else { return }
            // The connected scooter's serial (checked against the saved one): a trail written under an earlier id for it
            // (forgotten and added again) is this scooter's.
            if let serial = s?.serial, !serial.isEmpty, self.scooter.serialLast4.isEmpty {
                self.scooter.serialLast4 = String(serial.suffix(4))
                if unfinished == nil, let found = HardwareSweep.firstUnfinished(entries, self.scooter) {
                    unfinished = found
                    self.report.unfinished = found
                    self.report.otherUnfinished = entries.filter { !$0.belongs(to: self.scooter) }
                    self.report.unfinishedAcknowledged = self.options.mode == .run && self.options.acknowledgeUnfinished
                    self.progress("Unfinished step from an earlier sweep \(found.whose): \(found.control) was \(found.originalLabel)")
                }
            }
            // "Now" only on this scooter: the session is this sweep's scooter's.
            if let unfinished, let s { self.report.unfinishedNow = HardwareSweep.current(s, unfinished.control) }
            if let unfinished {
                let now = self.report.unfinishedNow.map(String.init) ?? "unknown"
                let words = "An earlier sweep left \(unfinished.control) unfinished \(unfinished.whose): it was \(unfinished.originalLabel) "
                    + "(\(unfinished.original)) and was being set to \(unfinished.targetLabel) (\(unfinished.target)); it now reads \(now)."
                if self.options.mode == .run && !self.options.acknowledgeUnfinished {
                    return self.stop(words + " Check it, then run again with \(HardwareSweep.Options.acknowledgeArgument). Nothing was changed.")
                }
                self.report.earlierNote = words + (self.options.mode == .run ? " Acknowledged with \(HardwareSweep.Options.acknowledgeArgument)." : "")
                if self.options.mode == .run {
                    do { try self.trail.clear(self.scooter, shown: unfinished) } catch {
                        return self.stop("Couldn't clear the earlier sweep's trail; nothing was changed.")
                    }
                }
            }
            guard let s else { return self.stop("The scooter wasn't connected with fresh readings in time; nothing was changed.") }
            // A parked motion report before the plan: every step needs one.
            self.waitFor(HardwareSweep.waitForAvailableMs, { s.stationary || s.moving }) { _ in
                guard let s = self.ready() else { return self.stop("The connection ended before the plan; nothing was changed.") }
                // The first snapshot from a full status: one with every readable setting, else (bounded) the next status;
                // a setting still missing then is listed as having no original.
                let since = s.status.observedMs
                self.waitFor(HardwareSweep.waitForAvailableMs, { HardwareSweep.unread(s).isEmpty || s.status.observedMs > since }) { _ in
                    guard let s = self.ready() else { return self.stop("The connection ended before the plan; nothing was changed.") }
                    self.begin(s)
                }
            }
        }
    }

    private func begin(_ s: Session) {
        startSession = s
        report.model = ModelNames.modelName(s.identity)
        report.serialLast4 = String((s.serial ?? "").suffix(4))
        report.settingsBefore = HardwareSweep.settings(s)
        report.noOriginal = HardwareSweep.unread(s)
        report.readingsBefore = HardwareSweep.readings(s)
        report.plan = HardwareSweep.plan(s, options: options, nowMs: host.sweepNowMs)
        for p in report.plan.steps { progress("Plan: \(p.control) \(p.fromLabel) -> \(p.toLabel)") }
        for k in report.plan.skipped { progress("Skip: \(k.control): \(k.reason)") }
        if options.mode == .list { return finish() }
        if s.moving { return stop("The scooter is moving; nothing was changed.") }
        if !s.stationary { return stop("No fresh parked motion report from the scooter; nothing was changed.") }
        queue = report.plan.steps
        next()
    }

    // MARK: steps

    private func next() {
        guard !finished else { return }
        guard !queue.isEmpty else { return afterSnapshot() }
        let planned = queue.removeFirst()
        host.sweepAfter(HardwareSweep.settleMs) { [weak self] in self?.step(planned) }
    }

    private func step(_ planned: HardwareSweep.PlannedStep) {
        let key = planned.control
        motionThisStep = false
        progress("\(key): checking")
        guard let start = startSession, host.sweepSession === start, start.state == .ready else {
            return stop("The connection changed before \(key); the sweep doesn't continue on a new one.")
        }
        // A fresh parked report on the sweep's own session, before every step.
        waitFor(HardwareSweep.waitForAvailableMs, { [weak self] in
            guard let self, self.host.sweepSession === start, start.state == .ready else { return true }
            return start.moving || start.stationary
        }) { [weak self] _ in
            guard let self else { return }
            guard self.host.sweepSession === start, start.state == .ready else {
                return self.stop("The connection changed before \(key); the sweep doesn't continue on a new one.")
            }
            if start.moving { return self.stop("The scooter is moving (before \(key)).") }
            guard start.stationary else { return self.stop("No fresh parked motion report before \(key).") }
            self.waitAvailable(key, on: start) { refusal in self.change(planned, on: start, refusal) }
        }
    }

    private func change(_ planned: HardwareSweep.PlannedStep, on s: Session, _ refusal: Refusal?) {
        let key = planned.control
        switch refusal {
        case .stop(let why)?: return stop("Stopped before \(key): \(why)")
        case .skip(let why)?:
            report.plan.skipped.append(HardwareSweep.Skipped(control: key, reason: why))
            progress("\(key): skipped: \(why)")
            return next()
        case nil: break
        }
        guard let d = s.decisions().first(where: { $0.feature == key }), let original = HardwareSweep.current(s, key) else {
            report.plan.skipped.append(HardwareSweep.Skipped(control: key, reason: "No fresh reading."))
            return next()
        }
        guard let target = key == "lock" ? 1 - original : HardwareSweep.neighbour(d, of: original) else {
            report.plan.skipped.append(HardwareSweep.Skipped(control: key, reason: "No other allowed value."))
            return next()
        }
        var record = HardwareSweep.StepRecord(control: key, from: original, to: target, fromLabel: label(d, key, original),
                                              toLabel: label(d, key, target))
        // The trail first: if the app dies after this change, the next launch knows what to put back.
        do {
            try trail.save(HardwareSweep.TrailEntry(scooterID: scooter.id, scooterName: scooter.name, serialLast4: report.serialLast4,
                                                    addressTag: scooter.addressTag.isEmpty ? nil : scooter.addressTag, control: key, original: original, originalLabel: record.fromLabel, target: target,
                                                    targetLabel: record.toLabel, startedUTC: utc()))
        } catch {
            return stop("Couldn't write the sweep's trail before \(key); nothing more was changed.")
        }
        sweptKeys.insert(key)
        let started = host.sweepNowMs
        progress("\(key): \(record.fromLabel) -> \(record.toLabel)")
        send(key, target, on: s) { [weak self] result in
            guard let self else { return }
            record.changeMs = self.host.sweepNowMs - started
            var stopWhy: String?
            switch result {
            case .confirmed: record.changeConfirmed = true; record.lastReported = target
            case .alreadySet:
                record.changeNote = "The scooter already read the new value: unexpected."
                stopWhy = "\(key) already read \(record.toLabel) before it was changed: unexpected."
            case .refused(let reason, let words):
                record.changeNote = "Refused: \(words.isEmpty ? reason.rawValue : words)"
                if HardwareSweep.globalReasons.contains(reason) { stopWhy = "The gate refused \(key): \(record.changeNote)" }
            case .notConfirmed(let last):
                record.changeNote = "Not confirmed (last reported \(last.map(String.init) ?? "nothing"))."
                record.lastReported = last
                stopWhy = "\(key)'s change wasn't confirmed by the scooter."
            case .linkDropped(let why):
                record.changeNote = "The link dropped: \(why)."
                stopWhy = "The link dropped during \(key)."
            }
            if case .refused = result {
                // Nothing was sent, so nothing to restore. Never retried: a refusal for this control only skips it,
                // one that applies to everything stops the sweep.
                record.restored = true
                record.restoreNote = "Nothing was sent."
                self.report.steps.append(record)
                if (try? self.trail.clear(self.scooter)) == nil { return self.stop("Couldn't clear the sweep's trail after \(key).") }
                if let stopWhy { return self.stop(stopWhy) }
                self.progress("\(key): refused, skipped")
                return self.next()
            }
            if key == "lock" && (self.host.sweepSession !== s || s.state != .ready) {
                // Volt never changes the lock by itself on a new connection, and nobody knows what happened meanwhile.
                return self.lockDropped(record)
            }
            self.progress("\(key): \(record.changeConfirmed ? "confirmed" : "not confirmed"); restoring \(record.fromLabel)")
            let restoreStart = self.host.sweepNowMs
            self.restore(key, original, attempt: 1, record: record, lockSession: key == "lock" ? s : nil) { restored in
                var record = restored
                record.restoreMs = self.host.sweepNowMs - restoreStart
                self.report.steps.append(record)
                if !record.restored {
                    if key == "lock" && record.restoreNote == Self.lockNotResent { return self.lockDropped(record, appended: true) }
                    return self.stop("\(HardwareSweep.label(key)) (\(key)) wasn't restored.")
                }
                if (try? self.trail.clear(self.scooter)) == nil { return self.stop("Couldn't clear the sweep's trail after restoring \(key).") }
                self.progress("\(key): restored")
                if let stopWhy { return self.stop(stopWhy) }
                if self.motionThisStep { return self.stop("The scooter moved during \(key); it was restored, and the sweep stops.") }
                self.next()
            }
        }
    }

    static let lockNotResent = "The connection changed: the lock is never re-sent on a new connection."

    /// The lock step lost its connection: no restore. Reads the lock on the next connection (if one comes) and stops
    /// with what it was and what it is now first in the report. The trail stays, so the next run asks first.
    private func lockDropped(_ record: HardwareSweep.StepRecord, appended: Bool = false) {
        var record = record
        record.restored = false
        if record.restoreNote.isEmpty { record.restoreNote = Self.lockNotResent }
        waitReady(HardwareSweep.waitForReadyMs) { [weak self] s in
            guard let self else { return }
            // What the next connection reads, else the last value seen (never cleared by a connection that read nothing).
            let now = s.flatMap { HardwareSweep.current($0, "lock") }
            record.lastReported = now ?? record.lastReported
            if appended, let at = self.report.steps.lastIndex(where: { $0.control == "lock" }) { self.report.steps[at] = record }
            else { self.report.steps.append(record) }
            self.stop("The connection dropped during the lock step. The sweep doesn't re-send the lock on a new connection: "
                      + "check the scooter and set it by hand.")
        }
    }

    private func label(_ d: CapabilityResolver.Decision, _ key: String, _ v: Int) -> String {
        key == "lock" ? HardwareSweep.lockLabel(v) : d.label(v)
    }

    /// Restores one control. The gate decides when: each attempt waits (bounded) until the gate admits the restore,
    /// as when the scooter is parked again; attempts are spaced; a restore the gate refuses for a reason that won't
    /// clear is never retried. The lock is restored only on the session it was changed on.
    private func restore(_ key: String, _ original: Int, attempt: Int, record: HardwareSweep.StepRecord, lockSession: Session?,
                         _ done: @escaping (HardwareSweep.StepRecord) -> Void) {
        var record = record
        record.restoreAttempts = attempt
        let retry = { [weak self] (note: String) in
            guard let self else { return }
            record.restoreNote = note
            guard attempt < HardwareSweep.restoreAttempts else { return done(record) }
            self.progress("\(key): restore attempt \(attempt) failed (\(note)); trying again")
            // Motion during the pause counts too.
            self.waitFor(HardwareSweep.restoreGapMs, {
                if self.host.sweepSession?.moving == true { self.motionThisStep = true }
                return false
            }) { _ in
                self.restore(key, original, attempt: attempt + 1, record: record, lockSession: lockSession, done)
            }
        }
        waitReady(HardwareSweep.waitForReadyMs) { [weak self] s in
            guard let self else { return }
            if let lockSession, s !== lockSession || lockSession.state != .ready {
                record.restoreNote = Self.lockNotResent
                return done(record)
            }
            guard let s else { return retry("No connection with fresh readings.") }
            let now = HardwareSweep.current(s, key)
            record.lastReported = now ?? record.lastReported
            if now == original {
                record.restored = true
                record.restoreNote = attempt > 1 ? "Read back as the original." : ""
                return done(record)
            }
            self.waitAdmitted(key, original, on: s) { verdict in
                switch verdict {
                case .refused(let words):
                    // Never retried: a refused restore stops the sweep with the control reported.
                    record.restoreNote = "Refused: \(words)"
                    done(record)
                case .timedOut(let words): retry("The gate didn't admit it in time: \(words)")
                case .lost: retry("The connection ended.")
                case .admitted:
                    self.send(key, original, on: s) { result in
                        switch result {
                        case .confirmed, .alreadySet:
                            record.restored = true
                            record.lastReported = original
                            done(record)
                        case .refused(let reason, let words):
                            if HardwareSweep.transientReasons.contains(reason) { return retry("Not admitted: \(words)") }
                            record.restoreNote = "Refused: \(words.isEmpty ? reason.rawValue : words)"
                            done(record)
                        case .notConfirmed(let last):
                            record.lastReported = last ?? record.lastReported
                            retry("Not confirmed.")
                        case .linkDropped(let why): retry("The link dropped: \(why).")
                        }
                    }
                }
            }
        }
    }

    // MARK: one change

    enum SendResult: Equatable {
        case confirmed, alreadySet, refused(CapabilityResolver.Reason, String), notConfirmed(Int?), linkDropped(String)
    }

    /// One change through the gate (Session.change / Session.lock), then waits for the session to finish it: confirmed
    /// when the change is no longer pending and the readback shows the value.
    private func send(_ key: String, _ value: Int, on s: Session, _ done: @escaping (SendResult) -> Void) {
        let request = key == "lock" ? s.lock(value == 1) : s.change(key, to: value)
        switch request {
        case .alreadySet: return done(.alreadySet)
        case .refused(let reason, let words): return done(.refused(reason, words))
        case .invalid(let words): return done(.refused(.modelExcluded, words))
        case .sent: break
        }
        let deadline = host.sweepNowMs + HardwareSweep.changeWaitMs
        func poll() {
            if s.moving { motionThisStep = true }
            if s.state.isTerminal || host.sweepSession !== s {
                if case .failed(.changeNotConfirmed) = s.state { return done(.notConfirmed(nil)) }
                return done(.linkDropped(Self.describe(s.state)))
            }
            if s.pendingChange == nil {
                let now = HardwareSweep.current(s, key)
                return done(now == value ? .confirmed : .notConfirmed(now))
            }
            if host.sweepNowMs >= deadline { return done(.notConfirmed(nil)) }
            host.sweepAfter(HardwareSweep.pollMs, poll)
        }
        host.sweepAfter(HardwareSweep.pollMs, poll)
    }

    static func describe(_ state: SessionState) -> String {
        switch state {
        case .failed(let f): return "\(f)"
        case .closed: return "closed"
        default: return "the connection was replaced"
        }
    }

    // MARK: waiting

    enum Refusal { case stop(String), skip(String) }
    enum Admission { case admitted, refused(String), timedOut(String), lost }

    /// A ready session with a fresh status, or nil.
    private func ready() -> Session? {
        guard let s = host.sweepSession, s.state == .ready, s.status.fresh(host.sweepNowMs, CapabilityResolver.statusMaxAgeMs) else { return nil }
        return s
    }

    private func waitReady(_ limitMs: Int64, _ done: @escaping (Session?) -> Void) {
        waitFor(limitMs, { [weak self] in self?.ready() != nil }) { [weak self] ok in done(ok ? self?.ready() : nil) }
    }

    private func waitFor(_ limitMs: Int64, _ condition: @escaping () -> Bool, _ done: @escaping (Bool) -> Void) {
        let deadline = host.sweepNowMs + limitMs
        func check() {
            if condition() { return done(true) }
            if host.sweepNowMs >= deadline { return done(false) }
            host.sweepAfter(HardwareSweep.pollMs, check)
        }
        check()
    }

    /// Before a change: waits until the gate offers this control on this session, stopping on motion or a refusal that
    /// applies to everything and skipping on one that applies to this control only.
    private func waitAvailable(_ key: String, on s: Session, _ done: @escaping (Refusal?) -> Void) {
        let deadline = host.sweepNowMs + HardwareSweep.waitForAvailableMs
        func verdict() -> Refusal?? {
            guard host.sweepSession === s, s.state == .ready, s.status.fresh(host.sweepNowMs, CapabilityResolver.statusMaxAgeMs) else {
                return .some(.stop("The connection changed or its readings went stale."))
            }
            if s.moving { return .some(.stop("The scooter is moving.")) }
            if key == "lock", let why = HardwareSweep.lockRefusal(s, options: options, nowMs: host.sweepNowMs) { return .some(.skip(why)) }
            guard let d = s.decisions().first(where: { $0.feature == key }) else { return .some(.skip("Not offered for this model.")) }
            if d.available && s.pendingChange == nil { return .some(nil) }
            if [.statusStale, .noMotionReport, .busy].contains(d.reason) || s.pendingChange != nil { return nil }
            if HardwareSweep.globalReasons.contains(d.reason) { return .some(.stop(d.reasonText.isEmpty ? d.reason.rawValue : d.reasonText)) }
            return .some(.skip(HardwareSweep.refusal(d) ?? "Not available now."))
        }
        func check() {
            if let v = verdict() { return done(v) }
            if host.sweepNowMs >= deadline {
                let why = s.decisions().first { $0.feature == key }?.reasonText ?? ""
                return done(.stop(why.isEmpty ? "The gate didn't offer \(key) in time." : why))
            }
            host.sweepAfter(HardwareSweep.pollMs, check)
        }
        check()
    }

    /// Before a restore: asks the gate (ControlWriter.admit, what Session.change decides on) without sending, until it
    /// admits the original value. A recovery unlock is admitted while moving, as the gate allows. Refusals that clear
    /// by themselves (motion, no parked report, stale status, a warning) are waited out, bounded.
    private func waitAdmitted(_ key: String, _ value: Int, on s: Session, _ done: @escaping (Admission) -> Void) {
        let deadline = host.sweepNowMs + HardwareSweep.restoreWaitMs
        var lastWords = ""
        func check() {
            guard host.sweepSession === s, s.state == .ready else { return done(.lost) }
            if s.moving { motionThisStep = true }
            if s.pendingChange == nil {
                switch ControlWriter.admit(key, value, descriptor: s.descriptor, status: s.status, runtime: s.runtime) {
                case .admitted: return done(.admitted)
                case .invalid(let words): return done(.refused(words))
                case .refused(let reason, let words):
                    lastWords = words.isEmpty ? reason.rawValue : words
                    if !HardwareSweep.transientReasons.contains(reason) { return done(.refused(lastWords)) }
                }
            }
            if host.sweepNowMs >= deadline { return done(.timedOut(lastWords)) }
            host.sweepAfter(HardwareSweep.pollMs, check)
        }
        check()
    }

    // MARK: the end

    /// The after-snapshot, from readings that arrived after the last step only: a field not re-read since is listed as
    /// not re-read, never as equal.
    private func afterSnapshot() {
        progress("Reading every setting again")
        let mark = host.sweepNowMs
        lastStepEndMs = mark
        waitFor(HardwareSweep.waitForReadyMs, { [weak self] in
            guard let self, let s = self.ready() else { return false }
            return s.status.observedMs > mark
        }) { [weak self] ok in
            guard let self else { return }
            if ok, let s = self.ready() {
                var after = HardwareSweep.settings(s)
                if let start = s.telemetry.metric(HardwareSweep.chargeStartReading), start.updatedMs <= mark {
                    after[HardwareSweep.chargeStartReading] = nil
                }
                self.report.settingsAfter = after
                // Readings too: only those read after the last step; the rest are named, not shown with old values.
                self.report.readingsAfter = HardwareSweep.readings(s, since: mark)
                self.report.readingsNotReread = self.report.readingsBefore.keys.filter { self.report.readingsAfter[$0] == nil }.sorted()
                self.report.notReread = self.report.settingsBefore.keys.filter { after[$0] == nil }.sorted()
                let noOriginal = Set(self.report.noOriginal).union(after.keys.filter { self.report.settingsBefore[$0] == nil })
                self.report.noOriginal = noOriginal.sorted()
                self.compare()
            } else {
                self.report.afterMissing = true
            }
            self.finish()
        }
    }

    private func compare() {
        let keys = Set(report.settingsBefore.keys).intersection(report.settingsAfter.keys).sorted()
        report.differences = keys.filter { report.settingsBefore[$0] != report.settingsAfter[$0] }.map {
            HardwareSweep.Difference(control: $0, before: report.settingsBefore[$0], after: report.settingsAfter[$0], swept: sweptKeys.contains($0))
        }
    }

    /// Stops the sweep: the after-snapshot if anything may have changed, then the report. The first stop reason is kept.
    private func stop(_ why: String) {
        guard !finished else { return }
        report.stopped = true
        if report.stopReason.isEmpty { report.stopReason = why }
        progress("Stopped: \(why)")
        queue.removeAll()
        if options.mode == .run && !report.settingsBefore.isEmpty { afterSnapshot() } else { finish() }
    }

    /// Every control this run may have left changed: a step not restored (unless the after-snapshot reads its original
    /// again: a reading from a connection that dropped before the end doesn't count), and a swept control the
    /// after-snapshot found changed (its original from the first snapshot, labelled as that value).
    private func leftChanged() -> [HardwareSweep.LeftChanged] {
        var out: [HardwareSweep.LeftChanged] = []
        func shown(_ step: HardwareSweep.StepRecord?, _ key: String, _ v: Int?) -> String? {
            guard let v else { return nil }
            if key == "lock" { return HardwareSweep.lockLabel(v) }
            guard let step else { return String(v) }
            return v == step.from ? step.fromLabel : v == step.to ? step.toLabel : String(v)
        }
        for step in report.steps where !step.restored {
            let after = report.settingsAfter[step.control]
            if after == step.from { continue }
            let now = after ?? step.lastReported
            out.append(.init(control: step.control, original: step.from, originalLabel: step.fromLabel, now: now,
                             nowLabel: shown(step, step.control, now), rereadAtEnd: after != nil))
        }
        for d in report.differences where d.swept && !out.contains(where: { $0.control == d.control }) {
            let step = report.steps.last { $0.control == d.control }
            out.append(.init(control: d.control, original: d.before ?? -1, originalLabel: shown(step, d.control, d.before) ?? "unknown",
                             now: d.after, nowLabel: shown(step, d.control, d.after)))
        }
        return out
    }

    /// One first line for a control that may be left changed.
    static func leftChangedLine(_ c: HardwareSweep.LeftChanged) -> String {
        let now: String
        if c.rereadAtEnd { now = "it now reads \(c.nowLabel ?? "unknown")" }
        else if let last = c.nowLabel { now = "it last read \(last) (not re-read at the end)" }
        else { now = "it wasn't read again" }
        return "\(HardwareSweep.label(c.control)) (\(c.control)) may be left changed: it was \(c.originalLabel) before the sweep, and \(now). "
            + "Set it back by hand."
    }

    /// The report's first lines, in order: what's left changed, a missing after-snapshot, the stop reason, an earlier step.
    private func composeTrouble() {
        report.leftChanged = leftChanged()
        var lines = report.leftChanged.map(Self.leftChangedLine)
        if report.afterMissing {
            lines.append("No fresh readings after the sweep: the after-snapshot is missing and nothing was compared. Check the swept controls by hand.")
        }
        if !report.stopReason.isEmpty { lines.append("Sweep stopped: " + report.stopReason) }
        if !report.earlierNote.isEmpty { lines.append(report.earlierNote) }
        report.trouble = lines.joined(separator: "\n")
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        report.finishedUTC = utc()
        composeTrouble()
        report.verdict = verdict()
        progress("Done: \(report.verdict)")
        onFinished?(report)
    }

    private func verdict() -> String {
        if report.mode == .list {
            let base = report.settingsBefore.isEmpty ? "LIST FAILED: no readings."
                : "LIST: \(report.plan.steps.count) would change, \(report.plan.skipped.count) skipped; nothing was sent."
                    + (report.noOriginal.isEmpty ? "" : " \(report.noOriginal.count) setting(s) with no original reading.")
            return report.unfinished == nil ? base : base + " An earlier sweep left a step unfinished: read the first lines."
        }
        if report.settingsBefore.isEmpty {
            return report.unfinished != nil && !report.unfinishedAcknowledged
                ? "REFUSED: an earlier sweep left a step unfinished. Read the first lines." : "STOPPED: nothing was changed. \(report.stopReason)"
        }
        var notReread = report.notReread.isEmpty ? "" : " \(report.notReread.count) setting(s) not re-read."
        if !report.noOriginal.isEmpty { notReread += " \(report.noOriginal.count) setting(s) with no original reading." }
        let notRestored = report.steps.filter { !$0.restored }.count
        if !report.leftChanged.isEmpty || notRestored > 0 {
            return "FAIL: \(max(report.leftChanged.count, notRestored)) control(s) may be left changed. Read the first lines." + notReread
        }
        if report.afterMissing { return "FAIL: the after-snapshot is missing, so nothing was compared. Read the first lines." }
        let unconfirmed = report.steps.filter { !$0.changeConfirmed && $0.restoreNote != "Nothing was sent." }.count
        let other = report.differences.filter { !$0.swept }.count
        if report.stopped { return "STOPPED: \(report.steps.count) step(s) run, all restored. \(report.stopReason)" + notReread }
        if unconfirmed > 0 || other > 0 || !report.notReread.isEmpty || !report.noOriginal.isEmpty {
            return "CHECK: \(report.steps.count) changed and restored; \(unconfirmed) not confirmed, \(other) other setting(s) changed."
                + notReread
        }
        return "PASS: \(report.steps.count) changed, confirmed and restored; \(report.plan.skipped.count) skipped; nothing left changed; "
            + "every setting re-read."
    }

    private func progress(_ line: String) { onProgress?(line) }
}
#endif
