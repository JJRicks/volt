// GuidedTest.java: one owner-approved, reversible setting change. It captures a fresh baseline, writes the target once,
// and confirms it by a readback that can't be a reply to a poll sent before the write. Then it asks the owner what they
// saw. A guided test writes the baseline back by itself and confirms that too; an Experimental controls try keeps its
// value, and Set back is the owner's separate tap.
// Every write is journalled (TestJournal, committed) before writeNow() hands it out. Any interruption leaves the test
// OUTSTANDING with its restoration outstanding. Nothing is ever written again on reconnect or restart, only after a new
// explicit decision from the owner (restoreFrom). Pure: the Session feeds it on its queue and sends what writeNow() asks
// through its own gated change path.
import Foundation

public final class GuidedTest {
    /// The journal's phase names (TestJournal.phases).
    public enum Phase: String, Sendable {
        case precheck = "PRECHECK", baseline = "BASELINE", targetPending = "TARGET_PENDING", targetAwait = "TARGET_AWAIT"
        case observe = "OBSERVE", restorePending = "RESTORE_PENDING", restoreAwait = "RESTORE_AWAIT", done = "DONE"
        case outstanding = "OUTSTANDING", conflict = "CONFLICT"
    }

    /// The compatibility outcome vocabulary (handoff docs/03). The raw value is the journal token's name.
    public enum Outcome: String, CaseIterable, Sendable {
        case readSupported = "read_supported", rejected = "rejected", ackUnconfirmed = "ack_unconfirmed"
        case readbackUnchanged = "readback_unchanged", readbackDifferent = "readback_different"
        case settingConfirmed = "setting_confirmed", effectObserved = "effect_observed"
        case restorationConfirmed = "restoration_confirmed", interrupted = "interrupted"
        /// A try's write Volt refused or couldn't send, so nothing reached the scooter (guided tests record INTERRUPTED).
        case notSent = "not_sent"

        /// The English text (command results, the journal and reports keep it).
        var english: String {
            switch self {
            case .readSupported: return "Read supported"
            case .rejected: return "Rejected, code N"
            case .ackUnconfirmed: return "Acknowledged, unconfirmed"
            case .readbackUnchanged: return "Readback unchanged"
            case .readbackDifferent: return "Readback different"
            case .settingConfirmed: return "Setting confirmed"
            case .effectObserved: return "Effect observed"
            case .restorationConfirmed: return "Restoration confirmed"
            case .interrupted: return "Interrupted/no response"
            case .notSent: return "Not sent"
            }
        }
        /// A rejection carries its code; a readback carries the value the scooter actually showed.
        public var carries: Bool { self == .rejected || self == .readbackUnchanged || self == .readbackDifferent }
        /// REJECTED substitutes its code for N; a readback shows the value read.
        public func text(_ code: Int) -> String {
            self == .rejected ? "Rejected, code \(code)" : carries ? english + ", value \(code)" : english
        }
        /// Journal token: the lower-case name, with "_N" (0..255) appended when it carries a code or value.
        public func token(_ code: Int) -> String { carries ? rawValue + "_\(code)" : rawValue }
        public static func parse(_ token: String?) -> Outcome? {
            guard let token else { return nil }
            let split = token.lastIndex(of: "_")
            for o in allCases {
                if !o.carries { if o.rawValue == token { return o }; continue }
                guard let split, token[..<split] == o.rawValue else { continue }
                let digits = String(token[token.index(after: split)...])
                guard JavaRegex.matches(digits, "0|[1-9][0-9]{0,2}"), let n = Int(digits) else { continue }
                return n <= 255 ? o : nil
            }
            return nil
        }
        /// The code or value of a carrying token ("rejected_N", "readback_different_N"), else -1.
        public static func code(_ token: String) -> Int {
            guard let o = parse(token), o.carries, let split = token.lastIndex(of: "_") else { return -1 }
            return Int(token[token.index(after: split)...]) ?? -1
        }
        /// Display text for a journal token, in English.
        public static func describe(_ token: String) -> String { parse(token).map { $0.text(code(token)) } ?? "" }
        /// The outcome as the panel shows it, in the current language (text(code) stays the English).
        public func label(_ code: Int) -> String {
            switch self {
            case .readSupported: return TextCatalog.string("compat_outcome_read_supported")
            case .rejected: return TextCatalog.string("compat_outcome_rejected", code)
            case .ackUnconfirmed: return TextCatalog.string("compat_outcome_ack_unconfirmed")
            case .readbackUnchanged: return TextCatalog.string("compat_outcome_readback_unchanged", code)
            case .readbackDifferent: return TextCatalog.string("compat_outcome_readback_different", code)
            case .settingConfirmed: return TextCatalog.string("compat_outcome_setting_confirmed")
            case .effectObserved: return TextCatalog.string("compat_outcome_effect_observed")
            case .restorationConfirmed: return TextCatalog.string("compat_outcome_restoration_confirmed")
            case .interrupted: return TextCatalog.string("compat_outcome_interrupted")
            case .notSent: return TextCatalog.string("compat_outcome_not_sent")
            }
        }
        /// describe(token) as the panel shows it, in the current language.
        public static func label(_ token: String) -> String { parse(token).map { $0.label(code(token)) } ?? "" }
        /// An outcome's exact English text (text(code), a try's result token in Connection activity) in the current
        /// language, or nil for any other text. Android shows that token as it is (displayResult's OTHER); the iPhone
        /// says it in the compatibility card's words (#1035 r1).
        public static func label(english: String) -> String? {
            let digits = String(english.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
            let code = Int(digits) ?? -1
            for o in allCases where o.carries ? !digits.isEmpty && o.text(code) == english : o.english == english {
                return o.label(o.carries ? code : -1)
            }
            return nil
        }
        /// Report token (the docs/03 wording in snake case); the code or value travels separately.
        public var reportToken: String { self == .ackUnconfirmed ? "acknowledged_unconfirmed" : rawValue }
    }

    /// A catalog message with its arguments (Android's Msg): `text` in the shown language, `english` for notices kept
    /// in English (the event log).
    public struct Note: Equatable, Sendable {
        public let key: String
        public let args: [TextArg]
        init(_ key: String, _ args: TextArgument...) { self.key = key; self.args = args.map(\.textArg) }
        init(key: String, args: [TextArg]) { self.key = key; self.args = args }
        public static let none = Note(key: "", args: [])
        public var text: String { key.isEmpty ? "" : TextCatalog.render(key, language: TextCatalog.language, args: args) }
        public var english: String { key.isEmpty ? "" : TextCatalog.render(key, language: "en", args: args) }
    }

    /// Sees each journalled outcome as it is added (the command log); never changes the test.
    public typealias Observer = (GuidedTest, Outcome, Int, _ writeInFlight: Bool, _ restoring: Bool) -> Void

    private let journal: TestJournal
    public let profileId: String, feature: String
    public let variant: FeatureVariant?
    public let target: Int
    private let descriptor: DeviceDescriptor?
    private let wallOffset: Int64
    private let random: (() -> Int)?
    public private(set) var phase: Phase = .precheck
    public private(set) var baseline: Int?
    private var related = -1
    /// The value the scooter should show until the restore write: the target, or the value the owner reviewed.
    public private(set) var expected: Int
    private var entry: TestJournal.Entry?
    private var approvedMs: Int64 = -1
    private var writeIssued = false, acked = false, verifyOnly = false, readWanted = false
    // There are no wire request IDs. Drain older requests first, THEN transmit the post-ACK (or post-start) probe.
    // Counting a mixed batch would let an older reply arriving last win.
    private var outstandingReads = 0, needed = -1, replies = 0, armed = false
    /// TestJournal.test for an older guided test, else an Experimental controls try (experimental or verify), and its layer.
    public private(set) var kind = TestJournal.test
    private var layer = ""
    private var observer: Observer?
    /// Why the test ended or what it waits for.
    public private(set) var note = Note.none
    /// A try starts from the value the owner saw in its sheet; any other baseline ends it with nothing written.
    private var expectedBaseline: Int?
    static let readWaitMs: Int64 = 10_000
    private var readDeadlineMs: Int64

    public func observe(_ o: @escaping Observer) { observer = o }

    private init(journal: TestJournal, profileId: String?, descriptor: DeviceDescriptor?, variant: FeatureVariant?, feature: String,
                 target: Int, nowMs: Int64, wallMs: Int64, random: (() -> Int)?) {
        self.journal = journal; self.profileId = profileId ?? ""; self.descriptor = descriptor; self.variant = variant
        self.feature = feature; self.target = target; self.wallOffset = wallMs - nowMs; self.random = random
        self.expected = target; self.readDeadlineMs = nowMs + GuidedTest.readWaitMs
    }

    /// Prepares an Experimental controls try (kind experimental or verify) of one value, from the value the owner saw
    /// (expectedBaseline). It runs like a guided test (fresh baseline, journal before every write, readback, the owner's
    /// answer) except that the value stays afterwards: Set back is the owner's separate tap. The caller approves it as soon
    /// as the baseline is captured (the Try tap was the owner's consent). Nil where the try isn't offered.
    public static func trial(_ journal: TestJournal, profileId: String, descriptor d: DeviceDescriptor?, variant v: FeatureVariant,
                             kind: String, target: Int, expectedBaseline: Int, nowMs: Int64, wallMs: Int64,
                             random: @escaping () -> Int = { Int.random(in: 0..<16) }) -> GuidedTest? {
        guard kind == TestJournal.experimental || kind == TestJournal.verify, v.readable, v.allows(target) else { return nil }
        let t = GuidedTest(journal: journal, profileId: profileId, descriptor: d, variant: v, feature: v.feature, target: target,
                           nowMs: nowMs, wallMs: wallMs, random: random)
        t.kind = kind
        t.layer = d.map { ModelRegistry.resolve($0).layer.rawValue.lowercased() } ?? ""
        t.expectedBaseline = expectedBaseline
        t.phase = .precheck
        t.arm()
        return t
    }

    /// The value Set back would write for this try, or nil: a kept try whose baseline the current try variant (v) still
    /// offers, under the same variant it was journalled with. restoreFrom refuses anything else ("Test rules changed",
    /// "Nothing to restore"), so Set back isn't offered then.
    public static func setBackValue(_ e: TestJournal.Entry?, _ v: FeatureVariant?) -> Int? {
        guard let e, e.resolved, e.isTry, e.resolution == "kept", let v, v.id == e.variantId, v.allows(Int(e.baseline)) else { return nil }
        return Int(e.baseline)
    }

    /// A try keeps the value after the owner's answer; a guided test sets it back by itself.
    public var keeps: Bool { kind != TestJournal.test }

    /// A journal entry after a restart or for display: OUTSTANDING (or CONFLICT, DONE). It never writes.
    public static func fromJournal(_ journal: TestJournal, _ e: TestJournal.Entry) -> GuidedTest {
        let t = GuidedTest(journal: journal, profileId: e.profileId, descriptor: nil, variant: nil, feature: e.feature,
                           target: Int(e.target), nowMs: 0, wallMs: 0, random: nil)
        t.entry = e; t.baseline = Int(e.baseline); t.related = Int(e.related); t.kind = e.kind; t.layer = e.layer
        let p = Phase(rawValue: e.phase)
        t.phase = e.resolved ? .done : p == .conflict ? .conflict : .outstanding
        return t
    }

    /// App start: every unresolved entry still in a pending, awaiting or observing phase becomes OUTSTANDING with
    /// "Interrupted/no response". No write is issued. Returns how many changed.
    @discardableResult
    public static func recover(_ journal: TestJournal, wallMs: Int64) -> Int {
        var changed = 0
        for var e in journal.unresolved() {
            let p = Phase(rawValue: e.phase)
            if p == .outstanding || p == .conflict { continue }
            e.phase = Phase.outstanding.rawValue
            TestJournal.append(&e, Outcome.interrupted.token(0), max(0, min(24 * 3600 * 1000, wallMs - e.createdWall)))
            e.updatedWall = max(e.updatedWall, wallMs)
            do { try journal.commit(e); changed += 1 } catch { /* the saved phase still reads as interrupted */ }
        }
        return changed
    }

    public enum RestoreError: Error, Equatable { case rulesChanged, nothingToRestore, relatedChanged }

    /// The owner's explicit decision to restore an unfinished test after review, or Set back a kept try: the current
    /// value (fresh, present) is what the owner saw. The restore write is journalled before writeNow().
    public static func restoreFrom(_ journal: TestJournal, _ e: TestJournal.Entry, variant v: FeatureVariant?, descriptor d: DeviceDescriptor?,
                                   status s: StatusFields?, nowMs: Int64, wallMs: Int64) throws -> GuidedTest {
        // A kept try is set back the same way (Set back), reopened in the journal before the write.
        let kept = e.resolved && e.isTry && e.resolution == "kept"
        guard !(e.resolved && !kept), let v, v.id == e.variantId else { throw RestoreError.rulesChanged }
        let baseline = Int(e.baseline)
        guard let current = v.read(s), current != baseline, offered(v, s, baseline) else { throw RestoreError.nothingToRestore }
        // The coupled field must be as journalled: a change made meanwhile is a conflict for the owner, never overwritten.
        // A kept try may be set back much later, after the owner changed a coupled setting on purpose: it starts from now.
        if !kept && e.related >= 0 && relatedValue(e.feature, v, s) != Int(e.related) { throw RestoreError.relatedChanged }
        let t = GuidedTest(journal: journal, profileId: e.profileId, descriptor: d, variant: v, feature: e.feature, target: Int(e.target),
                           nowMs: nowMs, wallMs: wallMs, random: nil)
        t.kind = e.kind; t.layer = e.layer
        var next = e
        t.baseline = baseline
        t.related = e.related >= 0 && !kept ? Int(e.related) : t.relatedValue(s)
        t.expected = current
        t.approvedMs = nowMs - max(0, wallMs - e.createdWall)
        // New evidence no sent report contains yet (the journal enforces this on every commit too).
        next.related = Int32(t.related); next.reported = false
        if kept { next.resolved = false; next.restoration = TestJournal.outstanding; next.resolution = "" }
        t.entry = next
        t.phase = .restorePending
        try t.commit(nowMs)
        return t
    }

    // MARK: owner actions

    /// The owner approves the shown baseline, target and restoration. The entry is committed as TARGET_PENDING before
    /// anything is written; if that fails the test ends with no write.
    @discardableResult
    public func approve(_ nowMs: Int64) -> Bool {
        guard phase == .baseline, let baseline, let variant else { return false }
        var e = TestJournal.Entry()
        let draw = random ?? { Int.random(in: 0..<16) }
        e.testId = String((0..<16).map { _ in Character(String(draw() & 15, radix: 16)) })
        e.profileId = profileId; e.feature = feature; e.variantId = variant.id
        e.pidPrefix = descriptor?.family ?? ""
        e.pidSource = descriptor?.pidSource.rawValue.lowercased() ?? "none"
        if let d = descriptor, d.firmwareThisSession, let meter = d.firmware.meter, JavaRegex.matches(meter, "[0-9A-Za-z.]{1,16}") {
            e.meterFw = meter
        }
        e.registryVersion = Int32(ModelRegistry.version); e.baseline = Int32(baseline); e.target = Int32(target)
        e.related = Int32(related); e.kind = kind; e.layer = layer
        e.createdWall = max(0, nowMs + wallOffset); e.updatedWall = e.createdWall
        entry = e; approvedMs = nowMs; phase = .targetPending; writeIssued = false
        do { try commit(nowMs); return true } catch {
            entry = nil; phase = .done; note = Note("compat_note_not_saved"); return false
        }
    }

    /// Before approval only: ends the test with nothing written.
    @discardableResult
    public func cancel() -> Bool {
        guard phase == .precheck || phase == .baseline else { return false }
        phase = .done; note = Note("compat_note_cancelled"); return true
    }

    /// Answer to the effect prompt: true observed, false not observed, nil skipped. A guided test then writes the
    /// baseline back; a try keeps its value.
    public func ownerEffect(_ observed: Bool?, _ nowMs: Int64) {
        guard phase == .observe, entry != nil else { return }
        entry!.effect = observed == nil ? "not_checked" : observed! ? "observed" : "not_observed"
        if observed == true { add(.effectObserved, 0, nowMs) }
        if keeps { kept(nowMs); return }
        phase = .restorePending; writeIssued = false
        do { try commit(nowMs) } catch { phase = .outstanding; note = Note("compat_note_not_saved_not_set_back") }
    }

    // MARK: inputs from the session

    /// Seed before stepping a newly created test or restore: the session's older polls must drain too.
    public func inheritOutstandingReads(_ count: Int) {
        precondition(outstandingReads == 0 && needed == -1 && !writeIssued, "Test already started")
        outstandingReads = max(0, count)
    }

    /// A read frame was transmitted. Only 0x70 matters.
    public func onReadRequested(_ cmd: Int, _ nowMs: Int64) {
        guard cmd == 0x70 else { return }
        outstandingReads += 1
        if armed { if outstandingReads == 1 { armed = false; needed = 1; replies = 0; readWanted = false } } else { readWanted = false }
    }

    /// Every 0x70 reply (an unaccepted one is still an answer).
    public func onStatus(_ s: StatusFields?, _ nowMs: Int64) {
        tick(nowMs)
        let requested = outstandingReads > 0
        if requested { outstandingReads -= 1 }
        if requested && needed > 0 { replies += 1 }
        if terminal { return }
        let conclusive = requested && needed > 0 && replies >= needed
        guard let s, s.accepted, let variant else { if conclusive { arm() }; return }
        let value = variant.read(s)
        switch phase {
        case .precheck: if conclusive { needed = -1; capture(s) }
        case .baseline: if value == nil || value != baseline { capture(s) }
        case .targetAwait: if conclusive && acked { needed = -1; confirmTarget(s, value, nowMs) } // before the ACK every reply is stale
        case .restoreAwait:
            if conclusive && (acked || verifyOnly) {
                needed = -1
                if verifyOnly { verify(s, value, nowMs) } else { confirmRestore(s, value, nowMs) }
            }
        case .observe, .restorePending:
            if let value, value != expected || relatedChanged(s) { conflict(Note("compat_note_changed_outside", variant.text(value)), nowMs) }
        default: break
        }
    }

    /// A reply with the mutation's command: status 0 is an ACK, anything else a rejection with that code.
    public func onAck(_ cmd: Int, _ status: Int, _ nowMs: Int64) {
        guard let variant, cmd == variant.cmd, !acked, !verifyOnly, writeIssued else { return }
        guard phase == .targetAwait || phase == .restoreAwait else { return }
        if status != 0 {
            add(.rejected, status, nowMs)
            if phase == .targetAwait {
                // Restoration is not needed, but it is verified: a fresh readback must equal the baseline.
                verifyOnly = true; phase = .restoreAwait; readDeadlineMs = nowMs + GuidedTest.readWaitMs; arm(); save(nowMs)
            } else {
                outstanding(Note("compat_note_restore_rejected", status), nowMs)
            }
            return
        }
        acked = true; arm()
    }

    /// The session's 6.5 s change timeout for our write: inconclusive, restoration outstanding.
    public func onMutationTimeout(ackSeen: Bool, _ nowMs: Int64) {
        guard phase == .targetAwait || phase == .restoreAwait else { return }
        if verifyOnly { outstanding(Note("compat_note_no_fresh_reading"), nowMs); return }
        add(ackSeen || acked ? .ackUnconfirmed : .interrupted, 0, nowMs)
        outstanding(ackSeen || acked ? Note("compat_note_accepted_unconfirmed") : Note("compat_note_no_reply"), nowMs)
    }

    /// The session refused or could not send the value writeNow() returned.
    public func onWriteRefused(_ nowMs: Int64) {
        if phase == .targetAwait && !acked && !verifyOnly {
            add(keeps ? .notSent : .interrupted, 0, nowMs)
            verifyOnly = true; phase = .restoreAwait; readDeadlineMs = nowMs + GuidedTest.readWaitMs; arm(); save(nowMs)
        } else if phase == .restoreAwait && !acked && !verifyOnly {
            add(.interrupted, 0, nowMs); outstanding(Note("compat_note_restore_not_sent"), nowMs)
        }
    }

    /// An unanswered older poll must never leave preparation or verification spinning forever. The read counter is kept:
    /// a late old reply must never become restoration evidence.
    public func tick(_ nowMs: Int64) {
        guard phase == .precheck || verifying, nowMs >= readDeadlineMs else { return }
        if phase == .precheck { end(Note("compat_note_no_baseline")) }
        else { add(.interrupted, 0, nowMs); outstanding(Note("compat_note_not_verified"), nowMs) }
    }

    /// Disconnect, Bluetooth off, background suspension or the session's end.
    public func onDisconnect(_ nowMs: Int64) { interrupt(Note("compat_note_disconnected"), nowMs) }
    public func onProfileSwitch(_ nowMs: Int64) { interrupt(Note("compat_note_profile_switched"), nowMs) }
    /// A replayed test is already OUTSTANDING; a live one is interrupted like a disconnect.
    public func onProcessStart(_ nowMs: Int64) { interrupt(Note("compat_note_restarted"), nowMs) }

    // MARK: outputs

    /// The value to send now, exactly once per pending phase and only after its journal commit; else nil.
    public func writeNow() -> Int? {
        guard !writeIssued, entry != nil else { return nil }
        if phase == .targetPending { writeIssued = true; acked = false; phase = .targetAwait; return target }
        if phase == .restorePending, let baseline { writeIssued = true; acked = false; verifyOnly = false; phase = .restoreAwait; return baseline }
        return nil
    }
    /// Whether the write handed out by writeNow() is the restore (GUIDED_RESTORE) rather than the target.
    public var restoring: Bool { phase == .restorePending || phase == .restoreAwait }

    /// The last read-only precondition at actual transmission, after any queue delay.
    public func admitsQueuedWrite(_ s: StatusFields?, _ nowMs: Int64) -> Bool {
        guard awaitingWrite, !terminal, let variant else { return false }
        let value = variant.read(s), wanted = phase == .targetAwait ? baseline : expected
        if value == nil || value != wanted || relatedChanged(s) {
            conflict(Note("compat_note_changed_waiting"), nowMs); return false
        }
        return true
    }
    /// The test wants a 0x70 read sent (baseline or verification).
    public var wantsRead: Bool { readWanted && outstandingReads == 0 && !terminal }
    /// Waiting for the ACK or readback of our own write.
    public var awaitingWrite: Bool { (phase == .targetAwait || phase == .restoreAwait) && writeIssued && !verifyOnly }
    /// Checking by a fresh read that nothing changed after a rejected or unsent write (no restore write).
    public var verifying: Bool { verifyOnly && phase == .restoreAwait }
    public var terminal: Bool { phase == .done || phase == .outstanding || phase == .conflict }
    /// Nothing was written (cancelled, not testable now, or the record could not be saved).
    public var nothingWritten: Bool { entry == nil }
    public var testId: String { entry?.testId ?? "" }
    public var outcomes: [Outcome] { entry?.outcomes.compactMap { Outcome.parse($0) } ?? [] }
    /// Outcome texts in English, with the rejection code.
    public var outcomeTexts: [String] { entry?.outcomes.map(Outcome.describe) ?? [] }
    /// outcomeTexts as the panel shows them, in the current language.
    public var outcomeLabels: [String] { entry?.outcomes.map { Outcome.label($0) } ?? [] }
    /// "confirmed", "outstanding" or "declined"; "none" before anything was written.
    public var restorationStatus: String { entry?.restoration ?? "none" }
    public var journalEntry: TestJournal.Entry? { entry }

    // MARK: review after an interruption (C4.2)

    public enum ReviewState: String, Sendable {
        case waiting = "WAITING", modelChanged = "MODEL_CHANGED", firmwareChanged = "FIRMWARE_CHANGED"
        case alreadyRestored = "ALREADY_RESTORED", restoreNeeded = "RESTORE_NEEDED", changedOutside = "CHANGED_OUTSIDE"
    }
    public struct Review: Equatable, Sendable {
        public let state: ReviewState
        public let message: Note
        public let current: Int?
        public let restorable: Bool
        public var text: String { message.english }
    }

    /// What an unfinished test needs now. It requires the same profile, ready, the same model evidence and test rules, the
    /// same meter firmware when one was recorded (else confirmation), and a fresh 0x70 with the field present. It never
    /// writes; Restore is a separate explicit tap.
    public static func review(_ e: TestJournal.Entry, profileId: String, ready: Bool, descriptor d: DeviceDescriptor?, status s: StatusFields?,
                              nowMs: Int64, variant given: FeatureVariant?, firmwareConfirmed: Bool) -> Review {
        guard ready, let d, e.profileId == profileId else { return Review(state: .waiting, message: Note("compat_review_connect"), current: nil, restorable: false) }
        if e.pidPrefix != d.family || e.pidSource != d.pidSource.rawValue.lowercased() {
            return Review(state: .modelChanged, message: Note("compat_review_model_changed"), current: nil, restorable: false)
        }
        // Java's review: a try this model's firmware is known to ignore (ModelRegistry.triedIgnoredTries, 2.0.8) is read by the
        // variant it ran with, so a fresh reading of its earlier value resolves it as already restored; never restorable.
        let retired = e.isTry ? ModelRegistry.retiredTry(e.feature, d) : nil
        var v = given
        if let retired, retired.id == e.variantId { v = retired }
        guard let v, v.id == e.variantId else { return Review(state: .modelChanged, message: Note("compat_review_rules_changed"), current: nil, restorable: false) }
        if !e.meterFw.isEmpty && !firmwareConfirmed && !(d.firmwareThisSession && e.meterFw == d.firmware.meter) {
            return Review(state: .firmwareChanged, message: Note(d.firmwareThisSession ? "compat_review_firmware_changed" : "compat_review_firmware_not_read"),
                          current: nil, restorable: false)
        }
        guard let s, s.fresh(nowMs, CapabilityResolver.statusMaxAgeMs) else {
            return Review(state: .waiting, message: Note("compat_review_waiting"), current: nil, restorable: false)
        }
        guard let current = v.read(s) else { return Review(state: .waiting, message: Note("compat_review_not_reported"), current: nil, restorable: false) }
        if e.related >= 0 {
            let related = relatedValue(e.feature, v, s)
            if related < 0 { return Review(state: .waiting, message: Note("compat_review_related_not_reported"), current: nil, restorable: false) }
            // Another actor changed the coupled field: not restorable here; the owner keeps or dismisses it.
            if related != Int(e.related) { return Review(state: .changedOutside, message: Note("compat_review_related_changed"), current: current, restorable: false) }
        }
        let restorable = v !== retired && offered(v, s, Int(e.baseline))
        if current == Int(e.baseline) {
            return Review(state: .alreadyRestored, message: Note("compat_review_already_back", v.text(Int(e.baseline))), current: current, restorable: false)
        }
        if current == Int(e.target) {
            return Review(state: .restoreNeeded, message: Note("compat_review_still_test_value", v.text(Int(e.target))), current: current, restorable: restorable)
        }
        return Review(state: .changedOutside, message: Note("compat_review_changed_outside", v.text(current)), current: current, restorable: restorable)
    }

    /// Already back to the baseline: restoration confirmed by a fresh readback, no write.
    public static func confirmAlreadyRestored(_ journal: TestJournal, _ e: TestJournal.Entry, wallMs: Int64) throws {
        var next = e
        TestJournal.append(&next, Outcome.restorationConfirmed.token(0), max(0, min(24 * 3600 * 1000, wallMs - e.createdWall)))
        next.phase = Phase.done.rawValue; next.updatedWall = max(next.createdWall, wallMs)
        try journal.commit(next)
        try journal.resolve(e.testId, how: TestJournal.confirmed, note: "already_restored", wallMs: wallMs)
    }

    // MARK: internals

    private func arm() { armed = true; needed = -1; replies = 0; readWanted = true }

    private func capture(_ s: StatusFields) {
        guard let variant, let value = variant.read(s) else { end(Note("compat_note_not_reported")); return }
        // A try may start from a setting its variant shows but doesn't offer (a kick-start below 3 km/h where only 3–5 km/h
        // is offered): it moves to an offered value, and Set back is never offered for it. A guided test always writes
        // its baseline back, so it still needs an offered one.
        let shown = keeps && variant.shows(value)
        if !variant.allows(value) && !shown { end(Note("compat_note_value_unknown")); return }
        if let expectedBaseline, value != expectedBaseline { end(Note("compat_note_baseline_moved", variant.text(value))); return }
        if value == target { end(Note("compat_note_already_set", variant.text(target))); return }
        if !GuidedTest.offered(variant, s, target) { end(Note("compat_note_target_not_offered", variant.text(target))); return }
        if !shown && !GuidedTest.offered(variant, s, value) { end(Note("compat_note_cannot_set_back")); return }
        baseline = value; related = relatedValue(s); phase = .baseline
    }

    private func confirmTarget(_ s: StatusFields, _ value: Int?, _ nowMs: Int64) {
        guard let value, let variant else { arm(); return } // absent: inconclusive, wait for the next reading
        if relatedChanged(s) { conflict(Note("compat_note_related_changed"), nowMs); return }
        if value == target { add(.settingConfirmed, 0, nowMs); phase = .observe; save(nowMs); return }
        if value == baseline {
            add(.readbackUnchanged, value, nowMs); add(.restorationConfirmed, 0, nowMs)
            note = Note("compat_note_unchanged", variant.text(value)); finish(nowMs); return
        }
        add(.readbackDifferent, value, nowMs); conflict(Note("compat_note_now_shows", variant.text(value)), nowMs)
    }

    private func confirmRestore(_ s: StatusFields, _ value: Int?, _ nowMs: Int64) {
        guard let value, let variant else { arm(); return }
        if relatedChanged(s) { conflict(Note("compat_note_related_changed"), nowMs); return }
        if value == baseline { add(.restorationConfirmed, 0, nowMs); finish(nowMs); return }
        if value == expected { add(.readbackUnchanged, value, nowMs); outstanding(Note("compat_note_still_shows", variant.text(value)), nowMs); return }
        add(.readbackDifferent, value, nowMs); conflict(Note("compat_note_now_shows", variant.text(value)), nowMs)
    }

    /// After a rejection or an unsent write: nothing should have changed; a fresh readback must show the baseline.
    private func verify(_ s: StatusFields, _ value: Int?, _ nowMs: Int64) {
        guard let value, let variant else { arm(); return }
        if value == baseline && !relatedChanged(s) { add(.restorationConfirmed, 0, nowMs); finish(nowMs); return }
        if value == expected { outstanding(Note("compat_note_shows_test_value", variant.text(value)), nowMs); return }
        conflict(Note("compat_note_now_shows", variant.text(value)), nowMs)
    }

    private func interrupt(_ why: Note, _ nowMs: Int64) {
        if phase == .precheck || phase == .baseline { phase = .done; note = Note("compat_note_stopped"); return }
        if terminal { return }
        add(.interrupted, 0, nowMs); outstanding(why, nowMs)
    }

    private func end(_ why: Note) { phase = .done; note = why }

    private func finish(_ nowMs: Int64) {
        phase = .done
        guard entry != nil else { return }
        entry!.phase = Phase.done.rawValue; entry!.restoration = TestJournal.confirmed; entry!.resolved = true; entry!.resolution = "restored"
        entry!.updatedWall = max(entry!.createdWall, nowMs + wallOffset)
        do { try journal.commit(entry!) } catch { note = Note("compat_note_restored_not_saved") }
    }

    /// A try's value stays after the owner's answer: resolved as kept (declined restoration); Set back can reopen it.
    private func kept(_ nowMs: Int64) {
        phase = .done
        guard entry != nil else { return }
        entry!.phase = Phase.done.rawValue; entry!.restoration = TestJournal.declined; entry!.resolved = true; entry!.resolution = "kept"
        entry!.updatedWall = max(entry!.createdWall, nowMs + wallOffset)
        do { try journal.commit(entry!) } catch { note = Note("compat_note_kept_not_saved") }
    }

    private func outstanding(_ why: Note, _ nowMs: Int64) {
        phase = .outstanding; note = why; entry?.restoration = TestJournal.outstanding; save(nowMs)
    }

    private func conflict(_ why: Note, _ nowMs: Int64) {
        phase = .conflict; note = why; entry?.restoration = TestJournal.outstanding; save(nowMs)
    }

    private func add(_ o: Outcome, _ code: Int, _ nowMs: Int64) {
        guard entry != nil else { return }
        TestJournal.append(&entry!, o.token(code), max(0, min(24 * 3600 * 1000, nowMs - approvedMs)))
        observer?(self, o, code, awaitingWrite, restoring)
    }

    /// Commit failures after a write leave the earlier phase in the journal, which replays as OUTSTANDING.
    private func save(_ nowMs: Int64) { try? commit(nowMs) }

    private func commit(_ nowMs: Int64) throws {
        guard entry != nil else { return }
        entry!.phase = phase.rawValue
        entry!.updatedWall = max(entry!.createdWall, nowMs + wallOffset)
        try journal.commit(entry!)
    }

    /// The coupled value captured with the baseline: the range choice set (offset 15) or the other bits of a masked byte
    /// (never a cap's enable bit).
    private func relatedValue(_ s: StatusFields?) -> Int { GuidedTest.relatedValue(feature, variant, s) }
    static func relatedValue(_ feature: String, _ variant: FeatureVariant?, _ s: StatusFields?) -> Int {
        guard let variant else { return -1 }
        if feature == "range_algorithm" { return s?.u8(15) ?? -1 }
        let bits = variant.valueMask
        if variant.offset >= 0 && bits != 255 { return s?.u8(variant.offset).map { $0 & ~bits & 255 } ?? -1 }
        return -1
    }
    private func relatedChanged(_ s: StatusFields?) -> Bool { related >= 0 && relatedValue(s) != related }

    /// A value Volt may send now, as CapabilityResolver.Decision.allows has it: inside the variant's domain and, for
    /// dynamic choices, offered by this status.
    static func offered(_ v: FeatureVariant, _ s: StatusFields?, _ value: Int) -> Bool {
        v.allows(value) && (!v.dynamicChoices || v.choices(s).contains(value))
    }
}
