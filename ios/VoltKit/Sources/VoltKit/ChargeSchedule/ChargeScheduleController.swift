// Port of ChargeScheduleController.java: one-shot charging intentions (manual Scheduled charging, Charge done by and its
// one-time start, the Scheduled charging test), reconciled against what the scooter reports. Reconciliation never sends
// commands or arms another day. The controller talks to the scooter only through a Driver (Java's Driver), reads the
// clock and the zone only from the Context the driver hands it, and saves one record per scooter through a Store in
// Android's exact text ("5|mode|minute|..."), so a record carried in a backup means the same on either phone.
//
// Not here (as on Android, where ScooterService does them): Bluetooth, notifications, the missed-start dialog, the
// diagnostics file. The Battery page drives this controller; work/ios-port/charge-schedule-STATE.md says how.
import Foundation

public final class ChargeScheduleController {
    public static let BUFFER_MS: Int64 = 20 * 60_000
    private static let SETTLE_MS: Int64 = 30_000
    /// A start this recent may still begin charging; charge recordings wait through it.
    public static let START_GRACE_MS: Int64 = 120_000
    /// How an intention ended. Persisted by ordinal (Java's declaration order): append only.
    public enum Outcome: String, CaseIterable, Sendable {
        case none = "NONE", targetReached = "TARGET_REACHED", ended = "ENDED", startPassed = "START_PASSED", missed = "MISSED"
        case startedEarly = "STARTED_EARLY", changedOnScooter = "CHANGED_ON_SCOOTER", turnedOff = "TURNED_OFF"
        public var ordinal: Int { Self.allCases.firstIndex(of: self)! }
        public init?(ordinal: Int) { guard ordinal >= 0, ordinal < Self.allCases.count else { return nil }; self = Self.allCases[ordinal] }
    }
    static let ALERT_NONE = 0, ALERT_PENDING = 1, ALERT_SHOWN = 2
    /// One saved record per scope (Android: the setting "charge_schedule_owned_<scooter id>"; nothing for a simulation).
    public protocol Store: AnyObject { func read(_ scope: String) -> String?; func write(_ scope: String, _ value: String) }
    /// A schedule operation the report diagnostics trace (ChargeEvidence). Ids only: append, never rename.
    public enum Op: String, CaseIterable, Sendable {
        case doneByOn = "DONE_BY_ON", doneByOff = "DONE_BY_OFF", doneByTime = "DONE_BY_TIME", manualOn = "MANUAL_ON", manualOff = "MANUAL_OFF"
        case manualTime = "MANUAL_TIME", missedOff = "MISSED_OFF", testStart = "TEST_START", testCancel = "TEST_CANCEL", testEnd = "TEST_END"
        case testCleanup = "TEST_CLEANUP", measureStart = "MEASURE_START", measureCancel = "MEASURE_CANCEL", measureArm = "MEASURE_ARM"
        case measureNotSet = "MEASURE_NOT_SET"
    }
    /// How an operation ended, as an id: what its completion said, never the shown text. Append only.
    public enum Result: String, CaseIterable, Sendable {
        case ok = "OK", blockedWaitChange = "BLOCKED_WAIT_CHANGE", blockedWaitTest = "BLOCKED_WAIT_TEST"
        case blockedDisableDoneBy = "BLOCKED_DISABLE_DONE_BY", blockedConnectCharger = "BLOCKED_CONNECT_CHARGER"
        case blockedChooseScooter = "BLOCKED_CHOOSE_SCOOTER", blockedConnectScooter = "BLOCKED_CONNECT_SCOOTER"
        case blockedNotOnModel = "BLOCKED_NOT_ON_MODEL", blockedTurnOffDoneBy = "BLOCKED_TURN_OFF_DONE_BY"
        case blockedTurnOffScheduled = "BLOCKED_TURN_OFF_SCHEDULED", blockedWaitReadings = "BLOCKED_WAIT_READINGS"
        case blockedAtLimit = "BLOCKED_AT_LIMIT", blockedControlUnavailable = "BLOCKED_CONTROL_UNAVAILABLE", blockedOther = "BLOCKED_OTHER"
        case estimateUnavailable = "ESTIMATE_UNAVAILABLE", invalidTime = "INVALID_TIME", freshEstimateNeeded = "FRESH_ESTIMATE_NEEDED"
        case waitEstimate = "WAIT_ESTIMATE", atLimit = "AT_LIMIT", outsideRange = "OUTSIDE_RANGE", chargingNow = "CHARGING_NOW"
        case chooseStartFirst = "CHOOSE_START_FIRST", startWithin48h = "START_WITHIN_48H", wholeHour = "WHOLE_HOUR"
        case cancelNotConfirmed = "CANCEL_NOT_CONFIRMED", restoreFailed = "RESTORE_FAILED", clockFailed = "CLOCK_FAILED"
        case batteryChanged = "BATTERY_CHANGED", startNotConfirmed = "START_NOT_CONFIRMED", limitChanged = "LIMIT_CHANGED"
        case startChangedEstimate = "START_CHANGED_ESTIMATE", startPassed = "START_PASSED", passedNotCancelled = "PASSED_NOT_CANCELLED"
        case limitSavedNoEstimate = "LIMIT_SAVED_NO_ESTIMATE", batterySavedNoEstimate = "BATTERY_SAVED_NO_ESTIMATE"
        case enableNotConfirmed = "ENABLE_NOT_CONFIRMED", interrupted = "INTERRUPTED", other = "OTHER"
    }
    /// Why an operation or a test was cut off. Append only.
    public enum Interruption: String, CaseIterable, Sendable {
        case linkNotReady = "LINK_NOT_READY", scooterChanged = "SCOOTER_CHANGED", generationChanged = "GENERATION_CHANGED"
        case timeZoneChanged = "TIME_ZONE_CHANGED", utcOffsetChanged = "UTC_OFFSET_CHANGED", dataMaintenance = "DATA_MAINTENANCE"
        case simulation = "SIMULATION", serviceEnded = "SERVICE_ENDED", phoneClockChanged = "PHONE_CLOCK_CHANGED"
        case readingsStale = "READINGS_STALE", readingsMissing = "READINGS_MISSING", unknown = "UNKNOWN"
        /// The app's process ended while a test ran (the diagnostics file found it still running when it next loaded).
        case processEnded = "PROCESS_ENDED"
    }
    /// Report diagnostics only: hears each saved record (a typed snapshot) and how each operation ended. It cannot send,
    /// change the record or block, and it is never asked anything back.
    public protocol Journal: AnyObject {
        func saved(_ scope: String, _ record: Diagnostics)
        /// testWallMs: the test this belongs to (when it began), else 0; testOutcome nil outside a test.
        func operation(_ scope: String, _ op: Op, _ result: Result, _ why: Interruption?, _ durationMs: Int64, _ testWallMs: Int64,
                       _ testOutcome: ChargeScheduleTest.Outcome?)
    }
    /// The scooter, as the controller sees it. Every completion must be called once, true only for a confirmed write: the
    /// write path's own timeout answers false (Android's BleController does the same), so no operation stays busy for ever.
    public protocol Driver: AnyObject {
        func context() -> Context
        /// Sets the scooter's clock to the phone's.
        func clock(_ completion: @escaping (Bool) -> Void)
        /// Writes the scheduled charge start: wallMs / 1000 + offsetSeconds on the wire.
        func time(_ wallMs: Int64, _ offsetSeconds: Int, _ completion: @escaping (Bool) -> Void)
        /// The same write; sent runs once if and when its frame goes out, before completion, and never for one refused or
        /// dropped unsent. The default (a driver that can't tell) runs it first.
        func time(_ wallMs: Int64, _ offsetSeconds: Int, sent: @escaping () -> Void, _ completion: @escaping (Bool) -> Void)
        /// Scheduled charging's switch.
        func enabled(_ enabled: Bool, _ completion: @escaping (Bool) -> Void)
    }

    // Why the View's controls are blocked, in English: the View keeps these as ids, and reasonText shows them through
    // ChargeScheduleText. State.status stays English too, and so does a failed restore's answer (restoreFailed).
    static let WAIT_CHANGE = "Wait for the current change to finish", WAIT_TEST = "Wait for the schedule test to finish"
    static let DISABLE_DONE_BY = "Disable Charge done by first", CONNECT_CHARGER = "Connect a charger first"
    static let CHOOSE_SCOOTER = "Choose a scooter first", CONNECT_SCOOTER = "Connect the scooter first"
    static let NOT_ON_MODEL = "Not available on this model", TURN_OFF_DONE_BY = "Turn off Charge done by first"
    static let TURN_OFF_SCHEDULED = "Turn off Scheduled charging first", WAIT_READINGS = "Wait for fresh charging readings"
    static let AT_LIMIT = "Battery is already at its charge limit"
    /// A blocked reason as a person reads it, in the current language; nil stays nil, and text with no id shows as it is.
    public static func reasonText(_ reason: String?) -> String? { ChargeScheduleText.shown(reason) }

    /// All readings must come from the current authenticated transport, never a display cache, and each is nil unless
    /// live by its own rule. ready: the scooter can take a write now (every decision to send); linked: the same live
    /// connection (whether work in flight continues and readings are looked at). ready implies linked.
    public struct Context {
        public var scope = ""
        public var timeReason: String?, toggleReason: String?, estimateUnavailableReason: String?
        public var ready = false, linked = false, wholeHours = false
        /// The scooter's settings are live (#418); nothing is reconciled against the saved plan until then.
        public var settingsLive = true
        public var generation = 0
        public var now: Int64 = 0, sampleMs: Int64 = 0
        /// Elapsed realtime when now was read; 0 when unknown.
        public var mono: Int64 = 0
        public var charging: Int?, enabled: Int?
        /// Report diagnostics only: the status frame enabled comes from is older than the readings' freshness rule.
        public var statusStale = false
        public var wireStart: Int64?
        public var soc: Double?, target: Double?, estimateMinutes: Double?
        public var zone = TimeZone.current
        public init() {}
    }
    /// A Volt-armed start that passed without charging; shown once, kept until acknowledged or re-armed.
    public struct Missed: Equatable, Sendable {
        /// doneBy: Charge done by armed it; test: a Scheduled charging test that was interrupted.
        public let doneBy: Bool, test: Bool, shown: Bool
        public let startWallMs: Int64
        public let soc: Int, armedSoc: Int
        init(_ s: State) {
            doneBy = s.outcomeMode == 2; test = ChargeScheduleController.testIntention(s); shown = s.alert == ALERT_SHOWN
            startWallMs = s.outcomeStart; soc = JavaMath.round(s.outcomeSoc); armedSoc = JavaMath.round(s.outcomeArmedSoc)
        }
    }
    /// Numbers and enums only, for the redacted diagnostics bundle. Never a scope or other identity.
    public struct Diagnostics: Equatable, Sendable {
        public let mode: Int, outcomeMode: Int, alert: Int
        public let armedWallMs: Int64, startWallMs: Int64, deadlineWallMs: Int64, wireStart: Int64, outcomeWallMs: Int64, outcomeStartWallMs: Int64
        public let clockOffsetSeconds: Int?, armedSoc: Int?, target: Int?, outcomeArmedSoc: Int?, outcomeSoc: Int?, outcomeEnabled: Int?, readEnabled: Int?
        public let outcomeWireStart: Int64?, readWireStart: Int64?, readWallMs: Int64?
        public let outcome: Outcome
        /// The last Scheduled charging test: testScheduleOff is nil when no cleanup ran (an interruption), else 1 when OFF was confirmed.
        public let testOutcome: ChargeScheduleTest.Outcome
        public let testWallMs: Int64, testStartWallMs: Int64
        public let testOffsetSeconds: Int?, testScheduleOff: Int?
        public let testPaused: Bool
        /// Volt saw the current intention charging at or after its start.
        public let started: Bool
        /// The link generation this record was taken on while the scooter was connected and ready, else -1.
        public let generation: Int
        init(_ s: State, _ c: Context) {
            started = s.started
            mode = s.mode; outcomeMode = s.outcomeMode; alert = s.alert; armedWallMs = s.armed; startWallMs = s.start
            deadlineWallMs = s.mode == 2 ? s.deadline : 0; wireStart = s.wire
            // The offset sent with the start is implied by the two; a pair from different writes is not reported.
            let offset = s.wire - JavaMath.floorDiv(s.start, 1000)
            clockOffsetSeconds = s.wire > 0 && s.start > 0 && abs(offset) <= 18 * 3600 ? Int(offset) : nil
            armedSoc = s.armedSoc < 0 ? nil : JavaMath.round(s.armedSoc); target = JavaMath.round(s.target)
            outcome = Outcome(ordinal: s.outcome)!; outcomeWallMs = s.outcomeMs; outcomeStartWallMs = s.outcomeStart
            outcomeSoc = s.outcomeSoc < 0 ? nil : JavaMath.round(s.outcomeSoc); outcomeArmedSoc = s.outcomeArmedSoc < 0 ? nil : JavaMath.round(s.outcomeArmedSoc)
            outcomeEnabled = s.outcomeEnabled < 0 ? nil : s.outcomeEnabled; outcomeWireStart = s.outcomeWire < 0 ? nil : s.outcomeWire
            testOutcome = ChargeScheduleTest.Outcome(ordinal: s.testOutcome)!; testWallMs = s.testWall; testStartWallMs = s.testStart
            testOffsetSeconds = ChargeScheduleController.testOffset(s); testPaused = s.testPaused; testScheduleOff = s.testOff < 0 ? nil : s.testOff
            let live = ChargeScheduleController.alive(c) && !c.scope.isEmpty
            readEnabled = live && !c.statusStale && (c.enabled == 0 || c.enabled == 1) ? c.enabled : nil
            readWireStart = live ? c.wireStart : nil; readWallMs = live ? c.now : nil
            generation = live ? c.generation : -1
        }
    }
    public struct View {
        public let manualEnabled: Bool, doneByEnabled: Bool, busy: Bool, chargerConnected: Bool
        /// While busy: when the operation began (elapsed ms, 0 when unknown), and the side Scheduled charging was asked
        /// to go to (nil for any other operation).
        public let busySinceMs: Int64
        public let busyManualTarget: Bool?
        public let missed: Missed?
        public let doneByMinuteOfDay: Int
        public let startWallMs: Int64, manualStartWallMs: Int64, doneByWallMs: Int64
        /// Blocked reasons are English ids (show them through reasonText); status is the saved English status.
        public let manualBlockedReason: String?, manualTimeBlockedReason: String?, doneByBlockedReason: String?
        public let timeBlockedReason: String?, testBlockedReason: String?, status: String
        /// A running test's phase, else nil; its start, or the last test's.
        public let testPhase: ChargeScheduleTest.Phase?
        public let testStartWallMs: Int64
        public let lastTest: ChargeScheduleTest.Outcome
        public let lastTestOffsetSeconds: Int?
        init(_ state: State, _ c: Context, _ busy: Bool, _ busySince: Int64, _ manualTarget: Bool?, _ test: ChargeScheduleTest?) {
            typealias C = ChargeScheduleController
            self.busy = busy; busySinceMs = busy ? busySince : 0; busyManualTarget = busy ? manualTarget : nil; doneByEnabled = state.mode == 2
            manualEnabled = state.mode == 1 || state.mode == 0 && !state.retired && c.enabled == 1
            chargerConnected = C.alive(c) && c.charging == 1
            doneByMinuteOfDay = state.minute; startWallMs = state.start; manualStartWallMs = state.manualStart
            doneByWallMs = state.mode == 2 ? state.deadline : 0
            status = state.status; missed = state.alert != C.ALERT_NONE && state.outcome == Outcome.missed.ordinal ? Missed(state) : nil
            testPhase = test?.phase(); testStartWallMs = test == nil ? state.testStart : test!.startWallMs
            lastTest = ChargeScheduleTest.Outcome(ordinal: state.testOutcome)!; lastTestOffsetSeconds = C.testOffset(state)
            let wait: String? = busy ? C.WAIT_CHANGE : test != nil ? C.WAIT_TEST : nil
            manualBlockedReason = wait ?? (doneByEnabled ? C.DISABLE_DONE_BY : C.baseReason(c, false))
            manualTimeBlockedReason = manualBlockedReason ?? C.baseReason(c, true)
            let unavailable: String? = wait ?? (!chargerConnected ? C.CONNECT_CHARGER : C.baseReason(c, true))
            doneByBlockedReason = unavailable ?? c.estimateUnavailableReason
            // The picker remains available offline. Connected active plans are validated and explicitly reprogrammed by setDoneTime instead.
            timeBlockedReason = wait ?? (c.scope.isEmpty ? C.CHOOSE_SCOOTER : nil)
            // Other models take whole-hour starts only, too coarse to time a two-minute resume.
            let manualOn = manualEnabled
            testBlockedReason = {
                if test != nil { return nil }
                if let wait { return wait }
                if c.scope.isEmpty || !c.ready { return C.CONNECT_SCOOTER }
                if c.wholeHours { return C.NOT_ON_MODEL }
                if let base = C.baseReason(c, true) { return base }
                if state.mode == 2 { return C.TURN_OFF_DONE_BY }
                if manualOn || c.enabled == 1 { return C.TURN_OFF_SCHEDULED }
                if !(C.alive(c) && c.charging == 1) { return C.CONNECT_CHARGER }
                if !C.finite(c.soc) || !C.finite(c.target) { return C.WAIT_READINGS }
                return c.soc! >= c.target! ? C.AT_LIMIT : nil
            }()
        }
    }
    final class State {
        var mode = 0, minute = 8 * 60
        var start: Int64 = 0, manualStart: Int64 = 0, wire: Int64 = 0, deadline: Int64 = 0, armed: Int64 = 0, calculatedWire: Int64 = 0
        var target = 100.0, estimate = 0.0, capturedSoc = -1.0
        /// Battery at arming, for every mode; capturedSoc stays done-by's estimate guard.
        var armedSoc = -1.0, outcomeSoc = -1.0, outcomeArmedSoc = -1.0
        /// Volt saw this intention charging at or after its start: a later stop is not a missed start.
        var started = false
        var outcome = 0, outcomeMode = 0, outcomeEnabled = -1, alert = 0
        var outcomeMs: Int64 = 0, outcomeStart: Int64 = 0, outcomeWire: Int64 = -1
        var retired = false
        var status = ""
        var earlyFirst: Int64 = 0, earlyLast: Int64 = 0
        /// The last Scheduled charging test: began, its start, the resume Volt saw (0 none); testOff -1 no cleanup, 0 unconfirmed, 1 OFF confirmed.
        var testWall: Int64 = 0, testStart: Int64 = 0, testResume: Int64 = 0
        var testOutcome = 0, testOff = -1
        var testPaused = false
        func copy() -> State {
            let n = State()
            n.mode = mode; n.minute = minute; n.start = start; n.manualStart = manualStart; n.wire = wire; n.deadline = deadline; n.armed = armed
            n.calculatedWire = calculatedWire; n.target = target; n.estimate = estimate; n.capturedSoc = capturedSoc; n.retired = retired; n.status = status
            n.armedSoc = armedSoc; n.outcomeSoc = outcomeSoc; n.outcomeArmedSoc = outcomeArmedSoc; n.started = started; n.outcome = outcome
            n.outcomeMode = outcomeMode; n.outcomeEnabled = outcomeEnabled; n.alert = alert; n.outcomeMs = outcomeMs; n.outcomeStart = outcomeStart
            n.outcomeWire = outcomeWire
            n.testWall = testWall; n.testStart = testStart; n.testResume = testResume; n.testOutcome = testOutcome; n.testOff = testOff; n.testPaused = testPaused
            return n
        }
    }
    /// How a Scheduled charging test ended, and whether its cleanup left the schedule off.
    public struct TestResult: Equatable, Sendable {
        public let outcome: ChargeScheduleTest.Outcome
        public let startWallMs: Int64
        public let offsetSeconds: Int?
        public let paused: Bool, scheduleOff: Bool
        /// failure: why arming stopped (NOT_STARTED); cleanup: why OFF or the Charge start restore is unconfirmed. Nil when fine.
        public let failure: String?, cleanup: String?
        init(_ t: ChargeScheduleTest, _ off: Bool, _ failure: String?, _ cleanup: String?) {
            outcome = t.outcome(); startWallMs = t.startWallMs; offsetSeconds = t.offsetSeconds(); paused = t.paused(); scheduleOff = off
            self.failure = failure; self.cleanup = cleanup
        }
    }
    public struct Plan: Equatable, Sendable {
        public let deadlineWallMs: Int64, startWallMs: Int64
        public let offsetSeconds: Int
        public let startNow: Bool
    }
    /// Where Java throws IllegalArgumentException from plan() and nextOccurrence().
    public enum PlanError: Error, Equatable { case invalidPlan, noUpcomingTime }

    private let store: Store
    private let driver: Driver
    private var states: [String: State] = [:]
    /// The scopes in the order they were first loaded: Java's HashMap order is derived from it (takeUnshownMissed).
    private var loadOrder: [String] = []
    private var operation: Int64 = 0
    private var busyFlag = false
    /// The busy operation's start (elapsed ms) and, for Scheduled charging on or off, the side asked for (View).
    private var busySince: Int64 = 0
    private var busyManual: Bool?
    /// setManualEnabled's side, taken by the operation it starts (disable or program) and cleared either way.
    private var askedManual: Bool?
    private var pendingContext: Context?
    private var pendingCompletion: ((String?) -> Void)?
    private var test: ChargeScheduleTest?
    private var testContext: Context?
    private var testDone: ((TestResult) -> Void)?
    private var journalStrong: Journal?
    /// The id a completion is about to answer with, and why an interrupted one was cut off; read once by its Trace.
    private var answerId: Result?
    private var cut: Interruption?, lastCut: Interruption?
    /// The traced operation still waiting for its completion.
    private var open: Trace?

    public init(_ store: Store, _ driver: Driver) { self.store = store; self.driver = driver }
    /// Report diagnostics only (ChargeEvidence). It hears saved records and finished operations, and is never asked anything.
    public func journal(_ journal: Journal?) { journalStrong = journal }
    private var journal: Journal? { journalStrong }

    private func context() -> Context { driver.context() }
    private func state(_ c: Context) -> State {
        if let s = states[c.scope] { return s }
        let s = Self.decode(store.read(c.scope))
        states[c.scope] = s; loadOrder.append(c.scope)
        return s
    }
    /// The same live connection: linked, or ready, which implies it. Never a reason to send.
    static func alive(_ c: Context) -> Bool { c.ready || c.linked }
    public func busy() -> Bool { busyFlag }
    public func view() -> View {
        let c = context(); reconcile(c); let s = state(c); var shown = s
        if s.start == 0, let wire = c.wireStart, wire > 0 {
            shown = s.copy(); shown.start = Self.fromWire(wire, ChargeScheduleClock.offsetMs(c.zone, c.now))
            // Without a prior confirmed start, any readback after an attempted calculated write may be ours (including an
            // earlier failed attempt). Only genuinely unowned native times can seed a manual preference.
            if shown.manualStart == 0 && s.calculatedWire == 0 { shown.manualStart = shown.start }
        }
        let running = test != nil && c.scope == testContext!.scope ? test : nil
        return View(shown, c, busyFlag, busySince, busyManual, running)
    }
    /// Fresh observations may retire a remembered intention; this method never touches the radio.
    public func observe() {
        let c = context()
        // A transport can remove its queued callback when it closes between two steps. The service's connection
        // notification must release that operation too.
        if busyFlag, let pending = pendingContext, !Self.sameContext(pending, c) { interrupt(Self.why(pending, c)) }
        observeTest(c); reconcile(c)
    }
    private func reconcile(_ c: Context) {
        // The live connection, not a status fresh enough to write; the settings' own liveness is asked below.
        let s = state(c); if busyFlag || !Self.alive(c) || c.scope.isEmpty { return }
        // A running test judges its own intention; an interrupted one is left to the checks below.
        if test != nil && c.scope == testContext!.scope { return }
        // Nothing is judged against the scooter's settings until they are live. Only a start seen meanwhile is kept.
        if !c.settingsLive {
            if s.mode != 0 && c.charging == 1 && c.now >= s.start && !s.started { s.started = true; save(c, s) }
            return
        }
        // Positive changed readback is useful evidence; absent/zero after reboot is ambiguous.
        if s.wire > 0, let wireStart = c.wireStart, wireStart > 0, wireStart != s.wire {
            var offset = s.wire * 1000 - s.start
            if abs(offset) > 86_400_000 { offset = ChargeScheduleClock.offsetMs(c.zone, c.now) }
            let manualContext = s.mode != 2 && s.manualStart > 0 && s.start == s.manualStart && s.wire != s.calculatedWire && wireStart != s.calculatedWire
            // A start that already passed without charging is still reported, even if the time then changed.
            if s.mode != 0 { Self.settle(c, s, s.mode, Self.missed(c, s) ? .missed : .changedOnScooter) }
            s.mode = 0; s.retired = false; s.start = Self.fromWire(wireStart, offset); s.wire = wireStart; s.armedSoc = -1; s.started = false
            // Follow genuine manual edits made on the scooter/OEM app, but do not mistake a late readback from our
            // calculated write for a manual choice.
            if manualContext { s.manualStart = s.start }
            s.status = "Charging time changed on the scooter"; save(c, s); return
        }
        if s.mode == 0 {
            // An ON whose confirmation was lost still runs the start Volt wrote. Track it, so a start it then misses is reported too.
            if s.retired || s.armedSoc < 0 || s.start <= 0 || c.enabled != 1 || c.wireStart == nil || c.wireStart! != s.wire
                || c.now >= s.start + 24 * 60 * 60_000 { return }
            let armedSoc = c.now < s.start && Self.finite(c.soc) && c.soc! >= 0 && c.soc! <= 100 ? c.soc! : s.armedSoc
            Self.newIntention(s, armedSoc); s.mode = 1; s.deadline = s.start + 24 * 60 * 60_000
            s.target = Self.finite(c.target) && c.target! > 0 && c.target! <= 100 ? c.target! : 100; s.status = ""; save(c, s)
        }
        if Self.finite(c.target) && c.target! > 0 && c.target! <= 100 && c.target! != s.target {
            // A ceiling edit changes the ETA contract. Preserve the actual scheduled start, but stop presenting an
            // obsolete finish deadline as a calculated plan.
            if s.mode == 2 { s.mode = 1; s.deadline = s.start + 24 * 60 * 60_000; s.status = "Charge limit changed; update Charge done by" }
            s.target = c.target!; save(c, s)
        }
        if Self.finite(c.soc) && c.soc! >= s.target { retire(c, s, "Charge target reached", .targetReached); return }
        guard let charging = c.charging else { return }
        if charging == 1 && c.now >= s.start && !s.started { s.started = true; save(c, s) }
        let ended = c.now >= s.deadline + Self.START_GRACE_MS
        // The battery decides whether a passed start ever charged: no rise since arming is a missed start, a rise is a
        // charge that ran and stopped (unplugged or done), and unknown stays quiet.
        if charging == 0 && c.now >= s.start + Self.START_GRACE_MS {
            if Self.missed(c, s) { retire(c, s, "Scheduled charging didn't start", .missed) }
            else { retire(c, s, ended ? "Charging schedule ended" : "Scheduled start has passed", ended ? .ended : .startPassed) }
            return
        }
        if ended { retire(c, s, "Charging schedule ended", .ended); return }
        if charging == 1 && c.now < s.start && c.now >= s.armed + Self.SETTLE_MS {
            if c.sampleMs > 0 && c.sampleMs != s.earlyLast {
                if s.earlyFirst == 0 || c.sampleMs < s.earlyLast { s.earlyFirst = c.sampleMs }
                s.earlyLast = c.sampleMs
                if c.sampleMs - s.earlyFirst >= 5000 { retire(c, s, "Charging started before the schedule", .startedEarly) }
            }
        } else { s.earlyFirst = 0; s.earlyLast = 0 }
    }
    private func retire(_ c: Context, _ s: State, _ status: String, _ outcome: Outcome) {
        if s.mode != 0 { Self.settle(c, s, s.mode, outcome) }
        s.mode = 0; s.retired = true; s.status = status; s.earlyFirst = 0; s.earlyLast = 0; save(c, s)
    }
    private static func missed(_ c: Context, _ s: State) -> Bool {
        s.mode != 0 && !s.started && c.charging == 0 && c.now >= s.start + START_GRACE_MS
            && s.armedSoc >= 0 && finite(c.soc) && c.soc! < s.target && c.soc! <= s.armedSoc + 1
    }
    /// Records how an armed intention ended, with the readback at that moment; a miss raises its one alert.
    private static func settle(_ c: Context, _ s: State, _ mode: Int, _ outcome: Outcome) {
        s.outcome = outcome.ordinal; s.outcomeArmedSoc = s.armedSoc; s.outcomeMs = c.now; s.outcomeStart = s.start; s.outcomeMode = mode
        s.outcomeSoc = finite(c.soc) && c.soc! >= 0 && c.soc! <= 100 ? c.soc! : -1
        s.outcomeEnabled = !c.statusStale && (c.enabled == 0 || c.enabled == 1) ? c.enabled! : -1
        s.outcomeWire = c.wireStart != nil && c.wireStart! >= 0 && c.wireStart! <= 0xffffffff ? c.wireStart! : -1
        if outcome == .missed { s.alert = ALERT_PENDING }
    }
    /// Battery at arming from the freshest reading available; -1 when none is fresh.
    private func armingSoc(_ c: Context) -> Double {
        let now = context().soc
        if Self.finite(now) && now! >= 0 && now! <= 100 { return now! }
        return Self.finite(c.soc) && c.soc! >= 0 && c.soc! <= 100 ? c.soc! : -1
    }
    private static func newIntention(_ s: State, _ soc: Double) {
        s.armedSoc = soc; s.started = false; s.outcomeArmedSoc = -1; s.outcome = Outcome.none.ordinal; s.outcomeMs = 0; s.outcomeStart = 0
        s.outcomeMode = 0; s.outcomeSoc = -1; s.outcomeEnabled = -1; s.outcomeWire = -1; s.alert = ALERT_NONE
    }
    /// The owner saw the dialog or notification for the current scooter's missed start.
    public func missedShown() { let c = context(); let s = state(c); if s.alert == Self.ALERT_PENDING { s.alert = Self.ALERT_SHOWN; save(c, s) } }
    public func acknowledgeMissed() { let c = context(); let s = state(c); if s.alert != Self.ALERT_NONE { s.alert = Self.ALERT_NONE; save(c, s) } }
    /// A missed start not yet shown anywhere, for any loaded scooter; it is marked shown as it is taken. Scooters are
    /// looked at in Java's HashMap order, so with two pending the same one is taken first on both phones.
    public func takeUnshownMissed() -> Missed? { takeUnshownMissedScoped()?.missed }
    /// takeUnshownMissed with the scope of the scooter it belongs to (the iPhone ties its notice to that scooter).
    public func takeUnshownMissedScoped() -> (scope: String, missed: Missed)? {
        for scope in Self.javaHashMapOrder(loadOrder) {
            let s = states[scope]!
            if s.alert == Self.ALERT_PENDING && s.outcome == Outcome.missed.ordinal {
                s.alert = Self.ALERT_SHOWN; if !scope.isEmpty { store.write(scope, Self.encode(s)) }; return (scope, Missed(s))
            }
        }
        return nil
    }
    /// Sends OFF for a missed start's schedule; done-by also restores the manual start time, as its own switch does.
    public func turnOffMissed(_ completion: @escaping (String?) -> Void) {
        let c = context(); let s = state(c); let traced = self.traced(.missedOff, completion)
        disable(s.outcomeMode == 2 || Self.testIntention(s), Self.testIntention(s) ? "Scheduled charging is off; " : "Charge done by is off; ", traced)
    }
    /// A saved record's diagnostics with no live readback: tests and replay tools.
    static func diagnostics(_ encoded: String?) -> Diagnostics { Diagnostics(decode(encoded), Context()) }
    /// Tests: a saved record's diagnostics as saved on live connection generation.
    static func diagnostics(_ encoded: String?, generation: Int) -> Diagnostics {
        var c = Context(); c.ready = true; c.scope = "test"; c.generation = generation; return Diagnostics(decode(encoded), c)
    }
    /// The selected scooter's schedule record, or nil without one.
    public func diagnostics() -> Diagnostics? { let c = context(); return c.scope.isEmpty ? nil : Diagnostics(state(c), c) }
    private func save(_ c: Context, _ s: State) {
        if c.scope.isEmpty { return }
        store.write(c.scope, Self.encode(s))
        journal?.saved(c.scope, Diagnostics(s, c))
    }
    private func journalOp(_ scope: String, _ op: Op, _ result: Result, _ why: Interruption?, _ durationMs: Int64, _ testOutcome: ChargeScheduleTest.Outcome?) {
        guard let j = journal, !scope.isEmpty else { return }
        let testWall = testContext != nil && scope == testContext!.scope && test != nil ? test!.beganWallMs : 0
        j.operation(scope, op, result, why, max(0, durationMs), testWall, testOutcome)
    }
    /// Answers completion with text, tagged with the id the trace records.
    private func answer(_ completion: (String?) -> Void, _ result: Result, _ text: String?) {
        answerId = result; defer { answerId = nil }; completion(text)
    }
    private static let BLOCKED: [String: Result] = [
        WAIT_CHANGE: .blockedWaitChange, WAIT_TEST: .blockedWaitTest, DISABLE_DONE_BY: .blockedDisableDoneBy, CONNECT_CHARGER: .blockedConnectCharger,
        CHOOSE_SCOOTER: .blockedChooseScooter, CONNECT_SCOOTER: .blockedConnectScooter, NOT_ON_MODEL: .blockedNotOnModel,
        TURN_OFF_DONE_BY: .blockedTurnOffDoneBy, TURN_OFF_SCHEDULED: .blockedTurnOffScheduled, WAIT_READINGS: .blockedWaitReadings, AT_LIMIT: .blockedAtLimit,
    ]
    /// A blocked reason's id: one of the English ids above, else the Context's own (a control unavailable) or other text.
    static func blockedResult(_ reason: String?) -> Result {
        guard let reason else { return .ok }
        return BLOCKED[reason] ?? .blockedControlUnavailable
    }
    private func blocked(_ completion: (String?) -> Void, _ reason: String?) { answer(completion, Self.blockedResult(reason), Self.reasonText(reason)) }
    /// Why the original context no longer holds; nil while it does.
    static func why(_ original: Context, _ current: Context) -> Interruption? {
        if !current.ready { return .linkNotReady }
        if original.scope != current.scope { return .scooterChanged }
        if original.generation != current.generation { return .generationChanged }
        if original.zone.identifier != current.zone.identifier { return .timeZoneChanged }
        if ChargeScheduleClock.offsetMs(original.zone, original.now) != ChargeScheduleClock.offsetMs(current.zone, current.now) { return .utcOffsetChanged }
        return nil
    }
    /// One schedule operation's completion, recorded once with the id its answer carried and how long it took. A trace
    /// that never hears back is recorded by cancel() as interrupted.
    private final class Trace {
        unowned let owner: ChargeScheduleController
        let op: Op, scope: String, began: Int64, completion: (String?) -> Void
        var done = false
        init(_ owner: ChargeScheduleController, _ op: Op, _ c: Context, _ completion: @escaping (String?) -> Void) {
            self.owner = owner; self.op = op; scope = c.scope; began = c.mono > 0 ? c.mono : c.now; self.completion = completion
        }
        func elapsed() -> Int64 { let n = owner.context(); return (n.mono > 0 ? n.mono : n.now) - began }
        func accept(_ text: String?) {
            let r = owner.answerId ?? (text == nil ? .ok : .other)
            let w: Interruption? = r == .interrupted ? (owner.cut ?? .unknown) : nil
            owner.answerId = nil; owner.cut = nil; owner.lastCut = w
            if !done { done = true; if owner.open === self { owner.open = nil }; owner.journalOp(scope, op, r, w, elapsed(), nil) }
            completion(text)
        }
        func abandon(_ why: Interruption) {
            if done { return }
            done = true; if owner.open === self { owner.open = nil }; owner.journalOp(scope, op, .interrupted, why, elapsed(), nil)
        }
    }
    private func traced(_ op: Op, _ completion: @escaping (String?) -> Void) -> (String?) -> Void {
        if journal == nil { return completion }
        let t = Trace(self, op, context(), completion); open = t; return t.accept
    }
    /// Why a write is blocked now: ready, the write gate's rule, never linked alone (a stale status would be refused).
    static func baseReason(_ c: Context, _ needsTime: Bool) -> String? {
        if c.scope.isEmpty || !c.ready { return CONNECT_SCOOTER }
        if let toggle = c.toggleReason { return toggle }
        return needsTime ? c.timeReason : nil
    }

    // MARK: Charge done by

    /// confirmed hears the start the scooter just confirmed; a saved preference or a failed edit never reaches it.
    public func setDoneTime(_ hour: Int, _ minute: Int, _ completion: @escaping (String?) -> Void, confirmed: ((Int64) -> Void)? = nil) {
        let c = context(); let view = view(); let completion = traced(.doneByTime, completion)
        if hour < 0 || hour > 23 || minute < 0 || minute > 59 { answer(completion, .invalidTime, Self.t("charging_schedule_choose_valid_time")); return }
        if let reason = view.timeBlockedReason { blocked(completion, reason); return }
        // Reprogram only when the scooter can take the write now (ready); otherwise the time is kept for the next plan.
        if c.ready && view.doneByEnabled { enableDone(hour * 60 + minute, completion, confirmed); return }
        let s = state(c); s.minute = hour * 60 + minute; save(c, s); completion(nil)
    }
    /// confirmed hears the start the scooter just confirmed, only when one was saved: never for charging now or a failure.
    public func setDoneEnabled(_ enabled: Bool, _ completion: @escaping (String?) -> Void, confirmed: ((Int64) -> Void)? = nil) {
        let c = context(); let completion = traced(enabled ? .doneByOn : .doneByOff, completion)
        if enabled { enableDone(state(c).minute, completion, confirmed); return }
        if state(c).mode != 2 { completion(nil); return }
        disable(true, "Charge done by is off; ", completion)
    }
    private func enableDone(_ minute: Int, _ completion: @escaping (String?) -> Void, _ confirmed: ((Int64) -> Void)?) {
        var c = context(); let view = view()
        let blockedReason = view.doneByEnabled ? (busyFlag ? Self.t("common_wait_current_change") : Self.baseReason(c, true)) : view.doneByBlockedReason
        if let blockedReason { blocked(completion, blockedReason); return }
        let previous = state(c); let paused = c.charging != 1
        if !paused, let reason = c.estimateUnavailableReason { answer(completion, .estimateUnavailable, reason); return }
        if paused {
            // Native scheduled charging intentionally pauses current flow. Reuse its captured ETA only while fresh
            // electrical readings still prove that the same amount of charging remains before the owned start time.
            if previous.mode != 2 || c.charging != 0 || c.now >= previous.start || previous.capturedSoc < 0 || !Self.finite(c.soc)
                || c.soc! != previous.capturedSoc || !Self.finite(c.target) || c.target! != previous.target || previous.estimate <= 0 {
                answer(completion, .freshEstimateNeeded, Self.t("charging_schedule_fresh_estimate_needed")); return
            }
            c.estimateMinutes = previous.estimate
        }
        if !Self.finite(c.soc) || c.soc! < 0 || c.soc! > 100 || !Self.finite(c.target) || c.target! <= 0 || c.target! > 100
            || !Self.finite(c.estimateMinutes) || c.estimateMinutes! <= 0 {
            if Self.finite(c.soc) && Self.finite(c.target) && c.soc! >= c.target! { answer(completion, .atLimit, Self.t("charging_schedule_at_limit")) }
            else { answer(completion, .waitEstimate, Self.t("charging_schedule_wait_estimate")) }
            return
        }
        let plan: Plan
        do { plan = try Self.plan(c.now, minute, c.estimateMinutes!, c.zone, c.wholeHours) }
        catch { answer(completion, .outsideRange, Self.t("charging_schedule_outside_range")); return }
        // Keep an unowned native manual time before replacing it with our calculated start. An old owned done-by time is
        // intentionally not treated as manual.
        if state(c).manualStart == 0 && view.manualStartWallMs > 0 { state(c).manualStart = view.manualStartWallMs; save(c, state(c)) }
        if plan.startNow {
            disable { [self] result in
                if result == nil { let s = state(c); s.minute = minute; save(c, s); answer(completion, .chargingNow, Self.t("charging_schedule_charging_now")) }
                else { completion(result) }
            }
            return
        }
        let target = c.target!, soc = c.soc!, estimate = c.estimateMinutes!
        program(c, plan.startWallMs, plan.offsetSeconds, { [self] in
            let s = state(c); s.mode = 2; s.minute = minute; s.start = plan.startWallMs; s.wire = plan.startWallMs / 1000 + Int64(plan.offsetSeconds)
            s.deadline = plan.deadlineWallMs; s.armed = context().now; s.target = target; s.estimate = estimate; s.capturedSoc = soc; s.retired = false
            s.status = ""; Self.newIntention(s, armingSoc(c)); save(c, s)
            startConfirmed(confirmed, plan.startWallMs)
        }, true, target, paused ? soc : nil, completion)
    }

    // MARK: Scheduled charging

    /// confirmed hears a start the scooter just confirmed when turning on; turning off or a failure never reaches it.
    public func setManualEnabled(_ enabled: Bool, _ completion: @escaping (String?) -> Void, confirmed: ((Int64) -> Void)? = nil) {
        let c = context(); let view = view(); let completion = traced(enabled ? .manualOn : .manualOff, completion)
        if let reason = view.manualBlockedReason { blocked(completion, reason); return }
        if !enabled { askedManual = false; disable(completion); return }
        var start = view.manualStartWallMs
        if start <= c.now {
            if start <= 0 { answer(completion, .chooseStartFirst, Self.t("charging_schedule_choose_start_first")); return }
            guard let next = try? Self.nextOccurrence(c.now, ChargeScheduleClock.minuteOfDay(c.zone, start), c.zone) else { return }
            start = next
        }
        let chosen = start; let offset = Int(ChargeScheduleClock.offsetMs(c.zone, c.now) / 1000)
        // Enabling an existing native time is also an explicit manual choice. Keep it even if confirmation fails after
        // the native timestamp was rewritten.
        state(c).manualStart = chosen; save(c, state(c))
        askedManual = true
        program(c, chosen, offset, { [self] in
            state(c).manualStart = chosen; state(c).calculatedWire = 0; armManual(c, chosen, offset); startConfirmed(confirmed, chosen)
        }, true, nil, nil, completion)
    }
    /// confirmed hears the new start only while Scheduled charging is on: with it off, the scooter will not act on the time.
    public func setManualStart(_ wallMs: Int64, _ completion: @escaping (String?) -> Void, confirmed: ((Int64) -> Void)? = nil) {
        let c = context(); let view = view(); let completion = traced(.manualTime, completion)
        if let reason = view.manualTimeBlockedReason { blocked(completion, reason); return }
        if wallMs <= c.now || wallMs - c.now > 48 * 60 * 60_000 { answer(completion, .startWithin48h, Self.t("charging_schedule_start_within_48h")); return }
        if c.wholeHours && ChargeScheduleClock.offWholeHour(c.zone, wallMs) { answer(completion, .wholeHour, Self.t("charging_schedule_whole_hour")); return }
        let offset = Int(ChargeScheduleClock.offsetMs(c.zone, c.now) / 1000)
        let enabled = view.manualEnabled
        program(c, wallMs, offset, { [self] in
            state(c).manualStart = wallMs; state(c).calculatedWire = 0
            // This path writes no ON, and enabled can be a remembered plan: only a live reading of the switch backs the message.
            if enabled { armManual(c, wallMs, offset); if context().enabled == 1 { startConfirmed(confirmed, wallMs) } }
            else { let s = state(c); s.start = wallMs; s.wire = wallMs / 1000 + Int64(offset); s.retired = false; save(c, s) }
        }, false, nil, nil, completion)
    }
    /// Only a start still ahead when the scooter's last confirmation arrives: past it, nothing shows the scooter accepted
    /// the change before that instant, so the plan stays tracked but no one is told it is safe to leave.
    private func startConfirmed(_ confirmed: ((Int64) -> Void)?, _ start: Int64) {
        let now = context(); if let confirmed, start > now.now, !Self.readsOff(now, state(now)) { confirmed(start) }
    }
    /// The switch reading OFF beside the plan's own saved time. A zero with no time, or none readable, may only be a reboot.
    private static func readsOff(_ c: Context, _ s: State) -> Bool { c.enabled == 0 && c.wireStart != nil && c.wireStart! > 0 && c.wireStart! == s.wire }
    /// Whether scope's plan is still the one with this start, for a notice that says so. Away from that scooter nothing
    /// can be known, so an earlier claim stands; a reliable OFF (readsOff) ends it even while the plan stays tracked.
    public func startStillPlanned(_ scope: String, _ start: Int64) -> Bool {
        let c = context(); if !Self.alive(c) || c.scope != scope { return true }
        reconcile(c); let s = state(c); return s.mode != 0 && s.start == start && !Self.readsOff(c, s)
    }
    private func armManual(_ c: Context, _ start: Int64, _ offset: Int) {
        let s = state(c); s.mode = 1; s.start = start; s.wire = start / 1000 + Int64(offset); s.armed = context().now
        s.deadline = start + 24 * 60 * 60_000; s.target = Self.finite(c.target) && c.target! > 0 && c.target! <= 100 ? c.target! : 100
        s.retired = false; s.status = ""; Self.newIntention(s, armingSoc(c)); save(c, s)
    }
    private func disable(_ completion: @escaping (String?) -> Void) { disable(false, "", completion) }
    /// OFF, then optionally the manual Charge start; off names what is off if that restore fails.
    private func disable(_ restoreManual: Bool, _ off: String, _ completion: @escaping (String?) -> Void) {
        let c = context(); let reason = busyFlag ? Self.WAIT_CHANGE : Self.baseReason(c, false); let asked = askedManual; askedManual = nil
        if let reason { blocked(completion, reason); return }
        operation += 1; let token = operation; busyFlag = true; busySince = c.mono; busyManual = asked; pendingContext = c; pendingCompletion = completion
        driver.enabled(false) { [self] success in
            if !valid(c, token) { return }
            if !success { finishBusy(); answer(completion, .cancelNotConfirmed, Self.t("charging_schedule_cancel_not_confirmed")); return }
            // OFF is a confirmed change even if a later clock/time restoration fails. Persist it immediately, and never
            // retry this operation on reconnect.
            let done = state(c); done.alert = Self.ALERT_NONE; if test != nil { done.testOff = 1 }; retire(c, done, "", .turnedOff)
            if !restoreManual || state(c).manualStart == 0 { finishBusy(); completion(nil); return }
            restoreManualStart(c, token, off, completion)
        }
    }
    private func restoreManualStart(_ c: Context, _ token: Int64, _ off: String, _ completion: @escaping (String?) -> Void) {
        let latest = context()
        if let reason = latest.timeReason { restoreFailed(c, off + "Charge start could not be restored: " + reason, completion); return }
        driver.clock { [self] clock in
            if !valid(c, token) { return }
            if !clock { restoreFailed(c, off + "the scooter clock could not be confirmed", completion); return }
            var start = state(c).manualStart; let now = context()
            if start <= now.now {
                guard let next = try? Self.nextOccurrence(now.now, ChargeScheduleClock.minuteOfDay(c.zone, start), c.zone) else { return }
                start = next
            }
            let restored = start; let offset = Int(ChargeScheduleClock.offsetMs(c.zone, c.now) / 1000)
            driver.time(restored, offset) { [self] time in
                if !valid(c, token) { return }
                if !time { restoreFailed(c, off + "restoring Charge start was not confirmed", completion); return }
                let s = state(c); s.manualStart = restored; s.start = restored; s.wire = restored / 1000 + Int64(offset); s.calculatedWire = 0; s.status = ""; save(c, s)
                finishBusy(); completion(nil)
            }
        }
    }
    private func restoreFailed(_ c: Context, _ status: String, _ completion: (String?) -> Void) {
        let s = state(c); s.status = status; save(c, s); finishBusy(); answer(completion, .restoreFailed, s.status)
    }
    private func program(_ c: Context, _ start: Int64, _ offset: Int, _ commit: @escaping () -> Void, _ enable: Bool, _ deadlineTarget: Double?,
                         _ stableSoc: Double?, _ completion: @escaping (String?) -> Void) {
        let asked = askedManual; askedManual = nil
        if busyFlag { answer(completion, .blockedWaitChange, Self.t("common_wait_current_change")); return }
        operation += 1; let token = operation; busyFlag = true; busySince = c.mono; busyManual = asked; pendingContext = c; pendingCompletion = completion
        driver.clock { [self] clock in
            if !valid(c, token) { return }
            if !clock { finishBusy(); answer(completion, .clockFailed, Self.t("charging_schedule_clock_failed")); return }
            if let stableSoc, !JavaMath.boxedEquals(stableSoc, context().soc) {
                finishBusy(); answer(completion, .batteryChanged, Self.t("charging_schedule_battery_changed")); return
            }
            // A transmitted calculated time may apply despite a lost confirmation. Retain its identity across restart so
            // its later readback cannot replace the separate manual preference during reconciliation. Marked as it goes
            // out: a write refused before transmission leaves none.
            let sent: () -> Void = deadlineTarget == nil ? {} : { [self] in let s = state(c); s.calculatedWire = start / 1000 + Int64(offset); save(c, s) }
            driver.time(start, offset, sent: sent) { [self] time in
                if !valid(c, token) { return }
                if !time { finishBusy(); answer(completion, .startNotConfirmed, Self.t("charging_schedule_start_not_confirmed")); return }
                // This is a confirmed partial change even if enabling later fails. Keep its time, but never claim that the
                // calculated deadline was successfully armed.
                let s = state(c); let wasEnabled = s.mode != 0 || c.enabled == 1
                s.start = start; s.wire = start / 1000 + Int64(offset); s.mode = wasEnabled ? 1 : 0; s.retired = false
                s.deadline = start + 24 * 60 * 60_000; s.armed = context().now; s.armedSoc = armingSoc(c); s.started = false; save(c, s)
                if !enable { commit(); finishBusy(); completion(nil); return }
                let latest = context()
                if let deadlineTarget, !Self.finite(latest.target) || !JavaMath.boxedEquals(deadlineTarget, latest.target) {
                    finishBusy(); answer(completion, .limitChanged, Self.t("charging_schedule_limit_changed")); return
                }
                if let stableSoc, !JavaMath.boxedEquals(stableSoc, latest.soc) {
                    finishBusy(); answer(completion, .startChangedEstimate, Self.t("charging_schedule_start_changed_estimate")); return
                }
                if start <= latest.now {
                    // ACK/readback can consume a start only seconds away. Never enable a newly expired timestamp or
                    // silently roll its start to another day.
                    driver.enabled(false) { [self] disabled in
                        if !valid(c, token) { return }
                        finishBusy()
                        if disabled { retire(c, state(c), "", .turnedOff); answer(completion, .startPassed, Self.t("charging_schedule_start_passed")) }
                        else { answer(completion, .passedNotCancelled, Self.t("charging_schedule_passed_not_cancelled")) }
                    }
                    return
                }
                driver.enabled(true) { [self] switched in
                    if !valid(c, token) { return }
                    finishBusy()
                    if switched {
                        let after = context()
                        if let deadlineTarget, !Self.finite(after.target) || !JavaMath.boxedEquals(deadlineTarget, after.target) {
                            armManual(after, start, offset); answer(completion, .limitSavedNoEstimate, Self.t("charging_schedule_limit_saved_no_estimate"))
                        } else if let stableSoc, !JavaMath.boxedEquals(stableSoc, after.soc) {
                            armManual(after, start, offset); answer(completion, .batterySavedNoEstimate, Self.t("charging_schedule_battery_saved_no_estimate"))
                        } else { commit(); completion(nil) }
                    } else { answer(completion, .enableNotConfirmed, Self.t("charging_schedule_enable_not_confirmed")) }
                }
            }
        }
    }
    private func valid(_ original: Context, _ token: Int64) -> Bool {
        if token != operation { return false }
        let current = context()
        if !Self.sameContext(original, current) { interrupt(Self.why(original, current)); return false }
        return true
    }
    private static func sameContext(_ original: Context, _ current: Context) -> Bool {
        alive(current) && original.scope == current.scope && original.generation == current.generation
            && original.zone.identifier == current.zone.identifier
            && ChargeScheduleClock.offsetMs(original.zone, original.now) == ChargeScheduleClock.offsetMs(current.zone, current.now)
    }
    private func finishBusy() { busyFlag = false; busySince = 0; busyManual = nil; pendingContext = nil; pendingCompletion = nil }
    private func interrupt(_ why: Interruption?) {
        let callback = pendingCompletion; operation += 1; finishBusy()
        if let callback { cut = why; answer(callback, .interrupted, Self.t("charging_schedule_connection_changed")); cut = nil }
    }

    // MARK: The Scheduled charging test

    public func testing() -> Bool { test != nil }
    /// Starts the owner's Scheduled charging test: a start about two minutes ahead, armed through the usual clock, time
    /// and ON transaction as a Volt-tracked manual intention, so the missed-start checks cover a test that is cut off.
    /// Returns why it cannot start (shown text), or nil; finished then hears the result once, after OFF and the Charge start restore.
    public func startTest(_ finished: @escaping (TestResult) -> Void) -> String? {
        let c = context(); let view = view()
        if test != nil { journalOp(c.scope, .testStart, .blockedWaitTest, nil, 0, nil); return Self.t("charging_schedule_wait_test") }
        if let reason = view.testBlockedReason { journalOp(c.scope, .testStart, Self.blockedResult(reason), nil, 0, nil); return Self.reasonText(reason) }
        let s = state(c)
        // As Charge done by does: an unowned native time becomes the preference restored afterwards.
        if s.manualStart == 0 && view.manualStartWallMs > 0 { s.manualStart = view.manualStartWallMs }
        let t = ChargeScheduleTest(c.now); test = t; testContext = c; testDone = finished
        s.testWall = c.now; s.testStart = t.startWallMs; s.testResume = 0; s.testPaused = false; s.testOff = -1
        s.testOutcome = ChargeScheduleTest.Outcome.running.ordinal; save(c, s)
        let offset = Int(ChargeScheduleClock.offsetMs(c.zone, c.now) / 1000); let wire = t.startWallMs / 1000 + Int64(offset)
        // A target makes program() record the test's wire as calculated, so its readback never becomes the manual preference.
        var armingCut: Interruption?
        let arming: (String?) -> Void = { [self] result in
            if test !== t { return }
            if result == nil {
                let now = context(); t.armed(now.now)
                if t.cancelRequested() { endTest(.cancelled, true, nil, nil) } else { observeTest(now) }
                return
            }
            // A changed connection gets nothing more; otherwise a start that may have applied is undone.
            let now = context(); let same = Self.sameContext(testContext!, now)
            endTest(same ? .notStarted : .interrupted, same && state(c).calculatedWire == wire, result,
                    same ? nil : armingCut ?? Self.why(testContext!, now))
        }
        program(c, t.startWallMs, offset, { [self] in armManual(c, t.startWallMs, offset) }, true, c.target, nil,
                traced(.testStart) { [self] text in armingCut = lastCut; arming(text) })
        return nil
    }
    /// The owner's Cancel: the same OFF and Charge start restore as a finished test.
    public func cancelTest() {
        guard let t = test else { return }
        journalOp(testContext!.scope, .testCancel, .ok, nil, 0, nil)
        if t.phase() == .arming { t.requestCancel() }
        else if t.phase() != .ending { endTest(.cancelled, true, nil, nil) }
    }
    private func observeTest(_ c: Context) {
        guard let t = test, t.phase() != .arming, t.phase() != .ending else { return }
        // Disconnects and new sessions send nothing: the tracked intention's own checks take over.
        if !Self.sameContext(testContext!, c) { endTest(.interrupted, false, nil, Self.why(testContext!, c)); return }
        let verdict = t.observe(c.now, c.mono, c.charging, c.soc, c.target)
        // The pause is saved when seen, so a test cut off later (even by the process ending) still says it paused.
        if t.paused() { let s = state(testContext!); if !s.testPaused { s.testPaused = true; save(testContext!, s) } }
        if verdict != .none { endTest(t.outcome(), true, nil, t.interruption) }
    }
    /// why: what cut an INTERRUPTED test off (nil for a verdict, a cancel or a failed arming).
    private func endTest(_ reason: ChargeScheduleTest.Outcome, _ cleanup: Bool, _ failure: String?, _ why: Interruption?) {
        guard let t = test, let c = testContext else { return }
        let s = state(c)
        if t.phase() == .ending { test = nil; testContext = nil; deliver(t, s.testOff == 1, failure, Self.t("charging_schedule_stopped_before_finish")); return }
        let verdict = t.outcome() != .none; t.stop(reason)
        let cause: Interruption? = t.outcome() != .interrupted ? nil : why ?? (verdict ? t.interruption : .unknown)
        journalOp(c.scope, .testEnd, t.outcome() == .interrupted ? .interrupted : .ok, cause, max(0, c.now > 0 ? context().now - t.beganWallMs : 0), t.outcome())
        // A resume the test saw is the intention's start: an OFF that fails or a lost link must not later call it missed.
        if t.resumeWallMs() > 0 { s.started = true }
        s.testOutcome = t.outcome().ordinal; s.testPaused = t.paused(); s.testResume = t.resumeWallMs(); s.testOff = cleanup ? 0 : -1; save(c, s)
        if !cleanup { test = nil; testContext = nil; deliver(t, false, failure, nil); return }
        t.ending()
        disable(true, "Scheduled charging is off; ", traced(.testCleanup) { [self] result in
            if test !== t { return }
            test = nil; testContext = nil; deliver(t, state(c).testOff == 1, failure, result)
        })
    }
    private func deliver(_ t: ChargeScheduleTest, _ off: Bool, _ failure: String?, _ cleanup: String?) {
        let done = testDone; testDone = nil; done?(TestResult(t, off, failure, cleanup))
    }
    static func testIntention(_ s: State) -> Bool { s.testStart > 0 && s.outcomeStart == s.testStart }
    static func testOffset(_ s: State) -> Int? {
        s.testResume > 0 && s.testStart > 0 ? JavaMath.round(Double(s.testResume - s.testStart) / 1000) : nil
    }
    /// Stops callback continuations only. It never guesses whether a transmitted command applied. A running test is interrupted.
    public func cancel() { cancel(.unknown) }
    /// As cancel(), naming why for report diagnostics: data maintenance, simulation or the service ending.
    public func cancel(_ why: Interruption) {
        let waiting = open; operation += 1; finishBusy(); waiting?.abandon(why)
        if test != nil { endTest(.interrupted, false, nil, why) }
    }

    // MARK: The plan

    public static func plan(_ now: Int64, _ minute: Int, _ estimateMinutes: Double, _ zone: TimeZone, _ wholeHours: Bool) throws -> Plan {
        if now <= 0 || minute < 0 || minute >= 1440 || !estimateMinutes.isFinite || estimateMinutes <= 0 || estimateMinutes > 48 * 60 {
            throw PlanError.invalidPlan
        }
        let deadline = try nextOccurrence(now, minute, zone)
        var start = deadline - Int64((estimateMinutes * 60_000).rounded(.up)) - BUFFER_MS
        let offset = Int(ChargeScheduleClock.offsetMs(zone, now) / 1000)
        // The scooter RTC retains the offset sent now; it does not perform a later DST change. Round its wire-local hour
        // earlier, including zones with half-hour DST transitions.
        if wholeHours { start = JavaMath.floorDiv(start + Int64(offset) * 1000, 3_600_000) * 3_600_000 - Int64(offset) * 1000 }
        else { start = JavaMath.floorDiv(start, 60_000) * 60_000 }
        return Plan(deadlineWallMs: deadline, startWallMs: max(now, start), offsetSeconds: offset, startNow: start <= now)
    }
    public static func nextOccurrence(_ now: Int64, _ minute: Int, _ zone: TimeZone) throws -> Int64 {
        let today = ChargeScheduleClock.epochDay(zone, now)
        for day in Int64(0)..<3 {
            // Rebuild the requested wall time for each day. Normalizing a spring gap must not carry its shifted hour into
            // tomorrow's perfectly valid time.
            let wall = (today + day) * 86_400_000 + Int64(minute) * 60_000
            let offsets = ChargeScheduleClock.validOffsets(zone, wall)
            if offsets.isEmpty {
                let shifted = ChargeScheduleClock.gapInstant(zone, wall)
                if shifted > now { return shifted } // A nonexistent time moves forward by the gap.
            } else {
                var next = Int64.max
                for offset in offsets { let candidate = wall - offset; if candidate > now { next = min(next, candidate) } }
                if next != Int64.max { return next } // Earliest remaining occurrence in a repeated hour.
            }
        }
        throw PlanError.noUpcomingTime
    }
    private static func fromWire(_ raw: Int64, _ clockOffsetMs: Int64) -> Int64 { raw * 1000 - clockOffsetMs }
    static func finite(_ n: Double?) -> Bool { n != nil && n!.isFinite }
    private static func soc(_ n: Double) -> Bool { n.isFinite && n >= -1 && n <= 100 }
    private static func t(_ key: String) -> String { TextCatalog.string(key) }

    // MARK: The saved record (Android's text, version 5)

    static func encode(_ s: State) -> String {
        let d = JavaText.double
        let fields: [String] = [
            "5", "\(s.mode)", "\(s.minute)", "\(s.start)", "\(s.wire)", "\(s.deadline)", "\(s.armed)", d(s.target), d(s.estimate), "\(s.retired)",
            "\(s.manualStart)", "\(s.calculatedWire)", d(s.capturedSoc), d(s.armedSoc), "\(s.outcome)", "\(s.outcomeMs)", "\(s.outcomeStart)",
            d(s.outcomeSoc), "\(s.outcomeMode)", "\(s.outcomeEnabled)", "\(s.outcomeWire)", "\(s.alert)", d(s.outcomeArmedSoc), "\(s.started)",
            "\(s.testWall)", "\(s.testStart)", "\(s.testResume)", "\(s.testOutcome)", "\(s.testOff)", "\(s.testPaused)",
        ]
        return fields.joined(separator: "|")
    }
    /// Java's decode: versions 1 to 5 load; anything else (a newer Android's record, damaged text, a value out of range)
    /// loads as a fresh record, exactly as Java loads it.
    static func decode(_ text: String?) -> State {
        let fresh = State()
        guard let text else { return fresh }
        let v = text.components(separatedBy: "|")
        let legacy = v.count == 10 && v[0] == "1", v2 = v.count == 11 && v[0] == "2", v3 = v.count == 13 && v[0] == "3"
        let v4 = v.count == 24 && v[0] == "4", v5 = v.count == 30 && v[0] == "5"
        if !legacy && !v2 && !v3 && !v4 && !v5 { return fresh }
        func int(_ i: Int) throws -> Int { guard let x = JavaText.parseInt(v[i]) else { throw PlanError.invalidPlan }; return x }
        func long(_ i: Int) throws -> Int64 { guard let x = JavaText.parseLong(v[i]) else { throw PlanError.invalidPlan }; return x }
        func double(_ i: Int) throws -> Double { guard let x = JavaText.parseDouble(v[i]) else { throw PlanError.invalidPlan }; return x }
        do {
            let n = State()
            n.mode = try int(1); n.minute = try int(2); n.start = try long(3); n.wire = try long(4); n.deadline = try long(5); n.armed = try long(6)
            n.target = try double(7); n.estimate = try double(8); n.retired = JavaText.parseBoolean(v[9])
            // Version 1 did not save manual and calculated starts separately. Only a record without a calculated estimate
            // can safely supply that preference.
            n.manualStart = try legacy ? (n.mode != 2 && n.estimate == 0 ? n.start : 0) : long(10)
            n.calculatedWire = try legacy || v2 ? (n.mode == 2 ? n.wire : 0) : long(11)
            n.capturedSoc = try legacy || v2 ? -1 : double(12)
            // Before version 4 nothing recorded the battery at arming or an outcome: never infer a miss.
            if v4 || v5 {
                n.armedSoc = try double(13); n.outcome = try int(14); n.outcomeMs = try long(15); n.outcomeStart = try long(16); n.outcomeSoc = try double(17)
                n.outcomeMode = try int(18); n.outcomeEnabled = try int(19); n.outcomeWire = try long(20); n.alert = try int(21); n.outcomeArmedSoc = try double(22)
                if v[23] != "true" && v[23] != "false" { return fresh }
                n.started = JavaText.parseBoolean(v[23])
                // Version 4 (#129) had no schedule test.
                if v5 {
                    if v[29] != "true" && v[29] != "false" { return fresh }
                    n.testWall = try long(24); n.testStart = try long(25); n.testResume = try long(26); n.testOutcome = try int(27); n.testOff = try int(28)
                    n.testPaused = JavaText.parseBoolean(v[29])
                    let maxWall: Int64 = 0xffffffff * 1000
                    if n.testWall < 0 || n.testWall > maxWall || n.testStart < 0 || n.testStart > maxWall || n.testResume < 0 || n.testResume > maxWall
                        || n.testOutcome < 0 || n.testOutcome >= ChargeScheduleTest.Outcome.allCases.count || n.testOff < -1 || n.testOff > 1 { return fresh }
                    // A test still running when its record is loaded was cut off by the process ending.
                    if n.testOutcome == ChargeScheduleTest.Outcome.running.ordinal { n.testOutcome = ChargeScheduleTest.Outcome.interrupted.ordinal }
                }
                if !soc(n.armedSoc) || !soc(n.outcomeSoc) || !soc(n.outcomeArmedSoc) || n.outcome < 0 || n.outcome >= Outcome.allCases.count
                    || n.outcomeMs < 0 || n.outcomeMs > 0xffffffff * 1000 || n.outcomeStart < 0 || n.outcomeStart > 0xffffffff * 1000
                    || n.outcomeMode < 0 || n.outcomeMode > 2 || n.outcomeEnabled < -1 || n.outcomeEnabled > 1 || n.outcomeWire < -1
                    || n.outcomeWire > 0xffffffff || n.alert < ALERT_NONE || n.alert > ALERT_SHOWN { return fresh }
            }
            let maxWall: Int64 = 0xffffffff * 1000
            if n.mode < 0 || n.mode > 2 || n.minute < 0 || n.minute >= 1440 || n.start < 0 || n.start > maxWall || n.manualStart < 0
                || n.manualStart > maxWall || n.wire < 0 || n.wire > 0xffffffff || n.calculatedWire < 0 || n.calculatedWire > 0xffffffff
                || n.deadline < 0 || n.deadline > maxWall || n.armed < 0 || n.armed > maxWall || !n.target.isFinite || n.target <= 0 || n.target > 100
                || !n.estimate.isFinite || n.estimate < 0 || n.estimate > 2880 || !n.capturedSoc.isFinite || n.capturedSoc < -1 || n.capturedSoc > 100 { return fresh }
            if n.mode != 0 && (n.start == 0 || n.armed == 0 || n.deadline < n.start) { return fresh }
            return n
        } catch { return fresh }
    }
    /// The order Java's HashMap<String, State> walks keys put in this order (the default table, no removals): by bucket,
    /// String.hashCode spread as HashMap.hash does, then in insertion order within a bucket.
    static func javaHashMapOrder(_ keys: [String]) -> [String] {
        var table = 16
        while keys.count > table * 3 / 4 { table *= 2 }
        func bucket(_ key: String) -> Int {
            var h: Int32 = 0
            for unit in key.utf16 { h = h &* 31 &+ Int32(unit) }
            let spread = UInt32(bitPattern: h) ^ (UInt32(bitPattern: h) >> 16)
            return Int(spread & UInt32(table - 1))
        }
        return keys.enumerated().sorted { a, b in
            let ba = bucket(a.element), bb = bucket(b.element)
            return ba != bb ? ba < bb : a.offset < b.offset
        }.map(\.element)
    }
}
