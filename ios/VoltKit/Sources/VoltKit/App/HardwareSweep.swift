// DEBUG builds only: the iPhone's parked hardware sweep, the counterpart of Android's run-hardware-sweep.py settings
// step. It walks a hard-coded list of the scooter's controls one at a time through the gate (Session.change and
// Session.lock only: it never builds a frame and never bypasses CapabilityResolver or MutationGate), changes each to one
// other allowed value, waits for the scooter's readback, puts it back, waits for that readback, and reports.
//
// Safety, in order: only controls on `include` are ever written (each with why it is safe to flip for a few seconds on
// a parked scooter); speed, limits, lock duration, scheduled charging, the clock, anything Experimental or sensitive
// are never written; lock runs only when asked for and only while parked, not charging and with a fresh lock state;
// every change is restored, a restore that isn't confirmed is retried twice and then stops the whole sweep; a link
// drop, motion, a refusal that applies to every control or anything unexpected stops it too (after trying to restore
// the step in hand); a refused change is never retried. List mode only reads. Release builds don't contain this code.

#if DEBUG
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
    /// resolver also offers it for this model now.
    public static let include: [(key: String, why: String)] = [
        ("cruise_control", "Ride aid only while riding; parked it does nothing. Gated on a parked motion report."),
        ("energy_recovery", "Regen strength while braking; parked it does nothing. Never raises speed. Neighbour level only."),
        ("traction_control", "Acts only on a spinning wheel; parked it does nothing. Gated on a parked motion report."),
        ("hill_start_assist", "Holds the scooter on a slope at a start; parked it does nothing."),
        ("parking_assist", "A parked-hold aid; flipping it for seconds on a level, parked scooter changes nothing visible."),
        ("hill_descent_control", "Limits speed downhill while riding; parked it does nothing. Restored within seconds."),
        ("headlight", "The tail light (legacy key): a light on or off for a few seconds."),
        ("auto_sensor", "Automatic light sensor: lights only."),
        ("turn_sound", "The indicator's tick sound: sound only."),
        ("range_algorithm", "Which range estimate the scooter's display shows: display only."),
        ("line_light", "Ambient line light on or off: lights only."),
        ("line_pattern", "Ambient line light pattern: lights only."),
        ("line_color", "Ambient line light colour: lights only."),
        ("line_boost_color", "Ambient line light boost colour: lights only."),
        ("star_light", "Star light on or off: lights only."),
        ("star_pattern", "Star light pattern: lights only."),
        ("star_color", "Star light colour: lights only."),
        ("star_boost_color", "Star light boost colour: lights only."),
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

    /// How long the sweep waits for a fresh status, a parked motion report or a reconnect before it gives up.
    public static let waitForReadyMs: Int64 = 30_000
    public static let waitForAvailableMs: Int64 = 12_000
    /// Longer than Session.changeTimeoutMs, so the session's own timeout always ends a change first.
    public static let changeWaitMs: Int64 = 12_000
    public static let pollMs: Int64 = 100
    /// Restore attempts in all: the first and two retries.
    public static let restoreAttempts = 3
    /// A pause between steps, so the next read is after the last change.
    public static let settleMs: Int64 = 600

    /// Gate refusals that apply to every control: the sweep stops on these rather than skipping one control.
    static let globalReasons: Set<CapabilityResolver.Reason> = [
        .notConnected, .statusStale, .moving, .noMotionReport, .warningActive, .ownerOnly, .identityConflict,
        .modelNotIdentified, .fullPidNeeded, .modelNotMapped, .productUnsupported, .transportUnsupported, .discoveryActive,
        .testActive, .recording, .busy,
    ]
    /// Refusals that can clear by themselves within seconds: wait, then stop if they don't.
    static let transientReasons: Set<CapabilityResolver.Reason> = [.statusStale, .noMotionReport, .busy]

    public enum Mode: String, Codable, Sendable { case list, run }

    /// What the launch arguments ask for: `-VoltHardwareSweep list|run`, plus `-VoltSweepLock` for the lock step.
    public struct Options: Equatable, Sendable {
        public var mode: Mode
        public var lock: Bool
        public init(mode: Mode, lock: Bool = false) { self.mode = mode; self.lock = lock }

        /// nil when the arguments don't ask for a sweep (or name an unknown mode).
        public static func parse(_ arguments: [String]) -> Options? {
            guard let at = arguments.firstIndex(of: "-VoltHardwareSweep"), at + 1 < arguments.count,
                  let mode = Mode(rawValue: arguments[at + 1]) else { return nil }
            return Options(mode: mode, lock: arguments.contains("-VoltSweepLock"))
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
        /// The first thing to read: a control left changed, or why the sweep stopped. Empty when nothing went wrong.
        public var trouble = ""
        public var plan = Plan(steps: [], skipped: [])
        public var steps: [StepRecord] = []
        public var settingsBefore: [String: Int] = [:]
        public var settingsAfter: [String: Int] = [:]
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

    /// Every setting the resolver can read now: control → value.
    public static func settings(_ s: Session) -> [String: Int] {
        var out: [String: Int] = [:]
        for d in s.decisions() where d.feature != "pin" {
            if let v = d.feature == "lock" ? s.lastReported("lock", d) : d.current { out[d.feature] = v }
        }
        return out
    }

    public static func readings(_ s: Session) -> [String: String] {
        var out: [String: String] = [:]
        for m in s.telemetry.metrics where reportable(m.key) { if let v = m.value { out[m.key] = v } }
        return out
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

    /// Whether the scooter is charging by its fresh readings (ScooterPowerState.charging).
    public static func charging(_ s: Session, nowMs: Int64) -> Bool {
        func age(_ key: String) -> Int64 { s.telemetry.metric(key).map { $0.updatedMs < 0 ? -1 : nowMs - $0.updatedMs } ?? -1 }
        return ScooterPowerState.charging(s.telemetry.number("charging_state"), age("charging_state"), s.telemetry.number("current_a"),
                                          age("current_a"))
    }

    /// Why the lock step can't run now, or nil when it can (rule 4: asked for, parked, not charging, fresh lock state).
    public static func lockRefusal(_ s: Session, options: Options, nowMs: Int64) -> String? {
        guard options.lock else { return "Lock runs only with -VoltSweepLock." }
        guard s.state == .ready else { return "Not connected." }
        if charging(s, nowMs: nowMs) { return "The scooter is charging." }
        if s.moving { return "The scooter is moving." }
        guard s.stationary else { return "No fresh parked motion report." }
        guard s.status.fresh(nowMs, CapabilityResolver.statusMaxAgeMs), let d = s.decisions().first(where: { $0.feature == "lock" }),
              s.lastReported("lock", d) != nil else { return "No fresh lock state." }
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
        if let lock = byKey["lock"] {
            if let refusal = lockRefusal(s, options: options, nowMs: nowMs) {
                skipped.append(Skipped(control: "lock", reason: refusal))
            } else if let from = s.lastReported("lock", lock) {
                steps.append(PlannedStep(control: "lock", label: label("lock"), from: from, to: from == 1 ? 0 : 1,
                                         fromLabel: from == 1 ? "Locked" : "Unlocked", toLabel: from == 1 ? "Unlocked" : "Locked",
                                         why: "Opt-in (-VoltSweepLock): parked, not charging, fresh lock state."))
            }
        }
        for d in decisions where why[d.feature] == nil && d.feature != "lock" {
            skipped.append(Skipped(control: d.feature, reason: neverWritten[d.feature] ?? "Not on the sweep's include list: read only."))
        }
        return Plan(steps: steps, skipped: skipped)
    }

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
        if !r.trouble.isEmpty { lines += ["!! " + r.trouble, ""] }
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
        if r.mode == .run {
            if r.differences.isEmpty { lines.append("Before and after: every setting equals its original.") }
            for d in r.differences {
                lines.append("  " + (d.swept ? "SWEPT, NOT RESTORED: " : "Changed (not swept): ")
                             + "\(d.control) before \(d.before.map(String.init) ?? "unknown"), after \(d.after.map(String.init) ?? "unknown")")
            }
        }
        return lines.joined(separator: "\n") + "\n"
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
    private var queue: [HardwareSweep.PlannedStep] = []
    private var sweptKeys: Set<String> = []
    private let utc: () -> String

    public init(host: HardwareSweepHost, options: HardwareSweep.Options, appBuild: String,
                utc: @escaping () -> String = HardwareSweepRunner.utcNow) {
        self.host = host
        self.options = options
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
        progress("Waiting for the scooter's readings")
        waitReady(HardwareSweep.waitForReadyMs) { [weak self] s in
            guard let self else { return }
            guard let s else { return self.stop("The scooter wasn't connected with fresh readings in time; nothing was changed.") }
            // A parked motion report, if the scooter sends them, before the plan (parked controls need one).
            self.waitFor(HardwareSweep.waitForAvailableMs, { s.stationary || s.moving }) { _ in
                guard let s = self.ready() else { return self.stop("The connection ended before the plan; nothing was changed.") }
                self.begin(s)
            }
        }
    }

    private func begin(_ s: Session) {
        report.model = ModelNames.modelName(s.identity)
        report.serialLast4 = String((s.serial ?? "").suffix(4))
        report.settingsBefore = HardwareSweep.settings(s)
        report.readingsBefore = HardwareSweep.readings(s)
        report.plan = HardwareSweep.plan(s, options: options, nowMs: host.sweepNowMs)
        for p in report.plan.steps { progress("Plan: \(p.control) \(p.fromLabel) -> \(p.toLabel)") }
        for k in report.plan.skipped { progress("Skip: \(k.control): \(k.reason)") }
        if options.mode == .list { return finish() }
        if s.moving { return stop("The scooter is moving; nothing was changed.") }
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
        progress("\(key): checking")
        waitAvailable(key) { [weak self] s, refusal in
            guard let self else { return }
            if let refusal {
                switch refusal {
                case .stop(let why): return self.stop("Stopped before \(key): \(why)")
                case .skip(let why):
                    self.report.plan.skipped.append(HardwareSweep.Skipped(control: key, reason: why))
                    self.progress("\(key): skipped: \(why)")
                    return self.next()
                }
            }
            guard let s, let d = s.decisions().first(where: { $0.feature == key }),
                  let original = key == "lock" ? s.lastReported("lock", d) : d.current else {
                self.report.plan.skipped.append(HardwareSweep.Skipped(control: key, reason: "No fresh reading."))
                return self.next()
            }
            let target = key == "lock" ? 1 - original : HardwareSweep.neighbour(d, of: original)
            guard let target else {
                self.report.plan.skipped.append(HardwareSweep.Skipped(control: key, reason: "No other allowed value."))
                return self.next()
            }
            var record = HardwareSweep.StepRecord(control: key, from: original, to: target, fromLabel: self.label(d, key, original),
                                                  toLabel: self.label(d, key, target))
            self.sweptKeys.insert(key)
            let started = self.host.sweepNowMs
            self.progress("\(key): \(record.fromLabel) -> \(record.toLabel)")
            self.send(key, target, on: s) { result in
                record.changeMs = self.host.sweepNowMs - started
                var stopWhy: String?
                switch result {
                case .confirmed: record.changeConfirmed = true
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
                case .moved:
                    record.changeNote = "The scooter started moving."
                    stopWhy = "The scooter started moving during \(key)."
                }
                if case .refused = result {
                    // Nothing was sent, so nothing to restore. Never retried: a refusal for this control only skips it,
                    // one that applies to everything stops the sweep.
                    record.restored = true
                    record.restoreNote = "Nothing was sent."
                    self.report.steps.append(record)
                    if let stopWhy { return self.stop(stopWhy) }
                    self.progress("\(key): refused, skipped")
                    return self.next()
                }
                self.progress("\(key): \(record.changeConfirmed ? "confirmed" : "not confirmed"); restoring \(record.fromLabel)")
                let restoreStart = self.host.sweepNowMs
                self.restore(key, original, attempt: 1, record: record) { restored in
                    var record = restored
                    record.restoreMs = self.host.sweepNowMs - restoreStart
                    self.report.steps.append(record)
                    if !record.restored {
                        let last = record.lastReported.map { self.label(d, key, $0) } ?? "unknown"
                        return self.stop("\(HardwareSweep.label(key)) (\(key)) may be left changed: it was \(record.fromLabel) "
                                         + "before the sweep, and the scooter last reported \(last). Set it back by hand.")
                    }
                    self.progress("\(key): restored")
                    if let stopWhy { return self.stop(stopWhy) }
                    self.next()
                }
            }
        }
    }

    private func label(_ d: CapabilityResolver.Decision, _ key: String, _ v: Int) -> String {
        key == "lock" ? (v == 1 ? "Locked" : "Unlocked") : d.label(v)
    }

    /// Restores one control, retrying a restore that isn't confirmed (never one the gate refused).
    private func restore(_ key: String, _ original: Int, attempt: Int, record: HardwareSweep.StepRecord,
                         _ done: @escaping (HardwareSweep.StepRecord) -> Void) {
        var record = record
        record.restoreAttempts = attempt
        let retry = { [weak self] (note: String) in
            guard let self else { return }
            record.restoreNote = note
            if attempt < HardwareSweep.restoreAttempts {
                self.progress("\(key): restore attempt \(attempt) failed (\(note)); retrying")
                self.restore(key, original, attempt: attempt + 1, record: record, done)
            } else {
                done(record)
            }
        }
        waitReady(HardwareSweep.waitForReadyMs) { [weak self] s in
            guard let self else { return }
            guard let s else { return retry("No connection with fresh readings.") }
            if let d = s.decisions().first(where: { $0.feature == key }) {
                let now = key == "lock" ? s.lastReported("lock", d) : d.current
                record.lastReported = now
                if now == original { record.restored = true; record.restoreNote = attempt > 1 ? "Read back as the original." : ""; return done(record) }
            }
            // Unlocking (a restore to unlocked) needs no motion report; everything else waits for the gate.
            self.waitAvailable(key, restoring: original) { s, refusal in
                if case .stop(let why)? = refusal { return retry(why) }
                if case .skip(let why)? = refusal { record.restoreNote = "Refused: \(why)"; return done(record) }
                guard let s else { return retry("No connection.") }
                self.send(key, original, on: s) { result in
                    switch result {
                    case .confirmed, .alreadySet:
                        record.restored = true
                        record.lastReported = original
                        done(record)
                    case .refused(let reason, let words):
                        // Never retried: a refused restore stops the sweep with the control reported.
                        record.restoreNote = "Refused: \(words.isEmpty ? reason.rawValue : words)"
                        done(record)
                    case .notConfirmed(let last):
                        record.lastReported = last ?? record.lastReported
                        retry("Not confirmed.")
                    case .linkDropped(let why): retry("The link dropped: \(why).")
                    case .moved: retry("The scooter was moving.")
                    }
                }
            }
        }
    }

    // MARK: one change

    enum SendResult: Equatable {
        case confirmed, alreadySet, refused(CapabilityResolver.Reason, String), notConfirmed(Int?), linkDropped(String), moved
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
        var sawMotion = false
        func poll() {
            if s.moving { sawMotion = true }
            if s.state.isTerminal || host.sweepSession !== s {
                if case .failed(.changeNotConfirmed) = s.state { return done(.notConfirmed(nil)) }
                return done(.linkDropped(Self.describe(s.state)))
            }
            if s.pendingChange == nil {
                let d = s.decisions().first { $0.feature == key }
                let now = d.flatMap { key == "lock" ? s.lastReported("lock", $0) : $0.current }
                if sawMotion { return done(.moved) }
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

    /// A ready session with a fresh status, or nil after the limit (a reconnect counts).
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

    /// Waits until the gate offers this control (or this value, for a restore), stopping on motion or a refusal that
    /// applies to everything and skipping on one that applies to this control only.
    private func waitAvailable(_ key: String, restoring: Int? = nil, _ done: @escaping (Session?, Refusal?) -> Void) {
        let deadline = host.sweepNowMs + HardwareSweep.waitForAvailableMs
        func verdict() -> (Session?, Refusal?)? {
            guard let s = ready() else { return nil }
            if s.moving { return (s, .stop("The scooter is moving.")) }
            if key == "lock", restoring == nil, let why = HardwareSweep.lockRefusal(s, options: options, nowMs: host.sweepNowMs) {
                return (s, .skip(why))
            }
            guard let d = s.decisions().first(where: { $0.feature == key }) else { return (s, .skip("Not offered for this model.")) }
            if let restoring, s.pendingChange == nil, d.support == .knownEncoding, d.reason == .none || (key == "lock" && restoring == 0) {
                return (s, nil)
            }
            if d.available && s.pendingChange == nil { return (s, nil) }
            if HardwareSweep.transientReasons.contains(d.reason) || s.pendingChange != nil { return nil }
            if HardwareSweep.globalReasons.contains(d.reason) { return (s, .stop(d.reasonText.isEmpty ? d.reason.rawValue : d.reasonText)) }
            return (s, .skip(HardwareSweep.refusal(d) ?? "Not available now."))
        }
        func check() {
            if let v = verdict() { return done(v.0, v.1) }
            if host.sweepNowMs >= deadline {
                let s = ready()
                let why = s.map { s in s.decisions().first { $0.feature == key }.map { $0.reasonText } ?? "" } ?? "Not connected with fresh readings."
                return done(s, .stop(why.isEmpty ? "The gate didn't offer \(key) in time." : why))
            }
            host.sweepAfter(HardwareSweep.pollMs, check)
        }
        check()
    }

    // MARK: the end

    private func afterSnapshot() {
        progress("Reading every setting again")
        waitReady(HardwareSweep.waitForReadyMs) { [weak self] s in
            guard let self else { return }
            if let s {
                self.report.settingsAfter = HardwareSweep.settings(s)
                self.report.readingsAfter = HardwareSweep.readings(s)
                self.compare()
            } else if self.report.trouble.isEmpty {
                self.report.trouble = "No fresh readings after the sweep: the after-snapshot is missing. Check the swept controls by hand."
            }
            self.finish()
        }
    }

    private func compare() {
        let keys = Set(report.settingsBefore.keys).union(report.settingsAfter.keys).sorted()
        var differences: [HardwareSweep.Difference] = []
        for k in keys where report.settingsBefore[k] != report.settingsAfter[k] {
            // The lock step's own control is compared too: it must be back where it started.
            differences.append(HardwareSweep.Difference(control: k, before: report.settingsBefore[k], after: report.settingsAfter[k],
                                                        swept: sweptKeys.contains(k)))
        }
        report.differences = differences
        if let swept = differences.first(where: { $0.swept }), report.trouble.isEmpty {
            report.trouble = "\(swept.control) differs after the sweep: before \(swept.before.map(String.init) ?? "unknown"), "
                + "after \(swept.after.map(String.init) ?? "unknown"). Set it back by hand."
        }
    }

    private func stop(_ why: String) {
        guard !finished else { return }
        report.stopped = true
        if report.trouble.isEmpty { report.trouble = "Sweep stopped: " + why }
        progress("Stopped: \(why)")
        queue.removeAll()
        if options.mode == .run && !report.settingsBefore.isEmpty { afterSnapshot() } else { finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        report.finishedUTC = utc()
        report.verdict = verdict()
        progress("Done: \(report.verdict)")
        onFinished?(report)
    }

    private func verdict() -> String {
        if report.mode == .list {
            return report.settingsBefore.isEmpty ? "LIST FAILED: no readings."
                : "LIST: \(report.plan.steps.count) would change, \(report.plan.skipped.count) skipped; nothing was sent."
        }
        let notRestored = Set(report.steps.filter { !$0.restored }.map(\.control))
        let left = notRestored.union(report.differences.filter(\.swept).map(\.control)).count
        let unconfirmed = report.steps.filter { !$0.changeConfirmed && $0.restoreNote != "Nothing was sent." }.count
        let other = report.differences.filter { !$0.swept }.count
        if left > 0 { return "FAIL: \(left) control(s) may be left changed. Read the first line." }
        if report.stopped { return "STOPPED: \(report.steps.count) step(s) run, all restored. \(report.trouble)" }
        if unconfirmed > 0 || other > 0 {
            return "CHECK: \(report.steps.count) changed and restored; \(unconfirmed) not confirmed, \(other) other setting(s) changed."
        }
        return "PASS: \(report.steps.count) changed, confirmed and restored; \(report.plan.skipped.count) skipped; nothing left changed."
    }

    private func progress(_ line: String) { onProgress?(line) }
}
#endif
