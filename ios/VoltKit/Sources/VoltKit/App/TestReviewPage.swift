// The review of running and unfinished Experimental controls tries (Android's CompatibilityPanel.tests, liveTest,
// unfinished and orphaned, CompatibilityPanel.java:128-243) and the Scooter pages' unfinished-try banner
// (MainActivity.java:3495-3511), as a pure model the app draws. It never writes: Restore goes through
// Session.restoreTest (the journalled baseline, through the try rule and GUIDED_RESTORE); Keep, Mark restored,
// Continue anyway and Dismiss only record the owner's decision in the journal.
import Foundation

public enum TestReviewPage {
    /// What the review reads, taken once per draw (Android's BleController with its active profile).
    public struct Inputs {
        public let journal: TestJournal
        /// The active saved scooter (BleController.profile), or nil.
        public let profileId: String?
        /// Every saved scooter's profile id (BleController.profileIds).
        public let savedProfiles: Set<String>
        /// The connection's session when it is for the active scooter, else nil: offline, an entry reviews as "connect".
        public let session: Session?
        /// A simulation runs: the review shows and acts on the simulation's own scope only, which journals nothing. No
        /// saved scooter's record shows as a card or can be resolved; they are counted in the "another scooter" note
        /// (#897 r1, the same root as #887 r1 F07).
        public let simulating: Bool

        public init(journal: TestJournal, profileId: String?, savedProfiles: Set<String>, session: Session?, simulating: Bool = false) {
            self.journal = journal
            self.simulating = simulating
            self.profileId = simulating ? nil : profileId
            self.savedProfiles = savedProfiles
            self.session = simulating ? nil : session.flatMap { $0.profileId == profileId && profileId != nil ? $0 : nil }
        }

        /// The running or just-finished try of the active scooter (BleController.guidedTest).
        public var live: GuidedTest? {
            guard let t = session?.test, let profileId, t.profileId == profileId else { return nil }
            return t
        }
        public var testing: Bool { live.map { !$0.terminal } ?? false }

        /// Unresolved tries of the active scooter, the running one's own entry left out (BleController.unresolvedTests).
        public var unresolved: [TestJournal.Entry] {
            if simulating { return [] }
            if let session { return session.unresolvedTests() }
            guard let profileId else { return [] }
            return journal.unresolved(profileId)
        }
        /// Unresolved tries of other saved scooters (BleController.unresolvedTestsElsewhere).
        public var elsewhere: Int {
            // While simulating every saved scooter's unfinished try is another scooter's (removed ones included).
            if simulating { return journal.unresolved().count }
            return journal.unresolved().filter { (profileId == nil || $0.profileId != profileId) && savedProfiles.contains($0.profileId) }.count
        }
        /// Unresolved tries whose scooter was removed: they can only be dismissed (BleController.orphanedTests).
        public var orphaned: [TestJournal.Entry] { simulating ? [] : journal.unresolved().filter { !savedProfiles.contains($0.profileId) } }
        public var healthy: Bool { journal.healthy }

        /// BleController.reviewTest: with no session for this scooter, Android's review with ready false ("connect").
        public func review(_ e: TestJournal.Entry) -> GuidedTest.Review? {
            if let session { return session.reviewTest(e.testId) }
            return GuidedTest.review(e, profileId: profileId ?? "", ready: false, descriptor: nil, status: nil, nowMs: 0, variant: nil,
                                     firmwareConfirmed: false)
        }
        /// CompatibilityPanel.decision: the try rule for a try, the guided-test table for an older test.
        public func decision(_ e: TestJournal.Entry) -> CapabilityResolver.Decision {
            if let session { return session.reviewDecision(e) }
            return e.isTry ? CapabilityResolver.decidePhoneTry(e.feature, nil, nil, nil) : CapabilityResolver.decideTest(e.feature, nil, nil, nil)
        }
        func liveDecision(_ t: GuidedTest) -> CapabilityResolver.Decision {
            guard let session else { return CapabilityResolver.decidePhoneTry(t.feature, nil, nil, nil) }
            return t.keeps ? session.tryDecision(t.feature) : session.testDecision(t.feature)
        }
    }

    // MARK: the banner

    public struct Banner: Equatable, Sendable {
        public let text: String
        /// The Review pill's spoken words.
        public let spoken: String
        /// Review opens Experimental controls (a try is running), else the review page.
        public let opensExperimental: Bool
    }

    /// MainActivity.java:3495-3511: records lost, else the first unfinished try (and how many more), else a removed
    /// scooter's, else another scooter's, else the running try. Nil: no banner.
    public static func banner(_ inputs: Inputs) -> Banner? {
        let unfinished = inputs.unresolved, recordsLost = !inputs.healthy
        let elsewhere = inputs.elsewhere, orphaned = inputs.orphaned.count, testing = inputs.testing
        guard recordsLost || !unfinished.isEmpty || elsewhere > 0 || orphaned > 0 || testing else { return nil }
        let text: String
        if recordsLost { text = s("main_test_records_unavailable") }
        else if let first = unfinished.first {
            let label = ScooterCommands.find(first.feature).label
            if first.isTry {
                text = unfinished.count > 1 ? s("main_test_try_more", label, unfinished.count - 1) : s("main_test_try", label)
            } else {
                text = unfinished.count > 1 ? s("main_test_test_more", label, unfinished.count - 1) : s("main_test_test", label)
            }
        } else if orphaned > 0 { text = s("main_test_removed") }
        else if elsewhere > 0 { text = s("main_test_another") }
        else if let t = inputs.live, t.keeps { text = s("main_test_trying", inSentence(t.feature)) }
        else { text = s("main_test_in_progress") }
        let spoken = recordsLost ? s("main_test_review_records") : testing ? s("main_test_review_setting")
            : unfinished.first?.isTry == true ? s("main_test_review_try") : s("main_controls_review_unfinished")
        // MainActivity.java:3064: a running try opens Experimental controls, anything else the review.
        let opens = inputs.live.map { !$0.terminal && $0.keeps } ?? false
        return Banner(text: text, spoken: spoken, opensExperimental: opens)
    }

    /// A control's name inside a sentence (MainActivity.inSentence): English lower-cases it.
    static func inSentence(_ key: String) -> String {
        let label = ScooterCommands.find(key).label
        return TextCatalog.language == AppLanguages.english ? label.lowercased() : label
    }

    // MARK: the cards

    public enum ActionKind: String, Sendable { case restore, keep, markRestored, continueAnyway, dismiss, cancel, yes, no, skip, close }

    public struct Action: Equatable, Sendable {
        public let kind: ActionKind
        public let title: String
        public let enabled: Bool
        /// Drawn as the filled button (ui.button) rather than the outlined one.
        public let primary: Bool
        public let spoken: String?
    }

    public struct Line: Equatable, Sendable { public let label: String; public let value: String }

    public enum CardKind: Sendable { case live, unfinished, orphaned }

    public struct Card: Equatable, Sendable, Identifiable {
        public let kind: CardKind
        public let testId: String
        public var id: String { (kind == .live ? "live-" : "") + testId }
        public let title: String
        public let lines: [Line]
        /// The steps so far, " · " between them.
        public let outcomes: String?
        /// The review's words (unfinished), or the running try's progress (live).
        public let message: String?
        /// Read aloud as it changes (a live card's progress).
        public let live: Bool
        /// The observation question (live, OBSERVE).
        public let question: String?
        /// Restoration's line on a finished live card, and whether it reads as done (green).
        public let restoration: String?
        public let restorationOK: Bool
        /// The "Scooter is parked" tick (a restore held only by an unconfirmed park), and its state.
        public let parked: Bool?
        /// Why Restore can't go now (muted under the message).
        public let reason: String?
        public let actions: [Action]
    }

    public struct Screen: Equatable, Sendable {
        /// Connect shows (recovery route, not connected).
        public let connect: Bool
        public let cards: [Card]
        /// Notes after the cards: another scooter's, the records lost, "No unfinished tries".
        public let notes: [String]
    }

    /// CompatibilityPanel.tests (and rebuild's recovery route): the running try, each unfinished one, another
    /// scooter's, removed scooters', the records note; recovery adds Connect and "nothing unfinished".
    public static func screen(_ inputs: Inputs, recovery: Bool, parked: Bool) -> Screen {
        var cards: [Card] = []
        if let t = inputs.live { cards.append(liveCard(inputs, t)) }
        for e in inputs.unresolved { cards.append(unfinishedCard(inputs, e, parked: parked)) }
        var notes: [String] = []
        let elsewhere = inputs.elsewhere
        // While simulating, the saved scooters' tries are reviewed after the simulation ends, not by selecting one (the
        // selected scooter's own try would read "another scooter. Select it"): Android's "Exit simulation first"
        // (#897 r2 F02).
        if elsewhere > 0 {
            notes.append(inputs.simulating ? s("main_scan_exit_simulation")
                : elsewhere == 1 ? s("compat_test_elsewhere_one") : TextCatalog.plural("compat_tests_elsewhere", elsewhere, elsewhere))
        }
        for e in inputs.orphaned { cards.append(orphanedCard(e)) }
        // An unreadable journal may hide an unfinished try, so say so whether or not a scooter is connected.
        if !inputs.healthy { notes.append(s("compat_test_records_unavailable")) }
        let ready = inputs.session?.state == .ready
        if recovery && inputs.live == nil && inputs.unresolved.isEmpty && elsewhere == 0 && inputs.orphaned.isEmpty && inputs.healthy {
            notes.append(s("compat_no_unfinished_tests"))
        }
        // While simulating there is nothing to connect to for a review (the simulation reviews nothing against a scooter).
        return Screen(connect: recovery && !ready && !inputs.simulating, cards: cards, notes: notes)
    }

    /// CompatibilityPanel.question: the observation question, a whole sentence per case.
    /// value is the English label id (Decision.label), compared with ModelRegistry.offOn's ids as Android compares "On"/"Off";
    /// display units has two labels, km/h and mph.
    static func question(_ feature: String, _ value: String, _ shown: String) -> String {
        let off = ModelRegistry.offOn[0], on = ModelRegistry.offOn[1]
        switch feature {
        case "display_units": return value.contains("km") ? s("compat_question_units_kmh") : s("compat_question_units_mph")
        case "headlight": return value == on ? s("compat_question_tail_light_on") : value == off ? s("compat_question_tail_light_off") : s("compat_question_tail_light", shown)
        case "turn_sound": return value == on ? s("compat_question_turn_sound_on") : value == off ? s("compat_question_turn_sound_off") : s("compat_question_turn_sound", shown)
        case "auto_sensor": return value == on ? s("compat_question_auto_lights_on") : value == off ? s("compat_question_auto_lights_off") : s("compat_question_auto_lights", shown)
        case "range_algorithm": return s("compat_question_range")
        default: return s("compat_question_default")
        }
    }

    /// CompatibilityPanel.liveTest.
    static func liveCard(_ inputs: Inputs, _ t: GuidedTest) -> Card {
        let label = ScooterCommands.find(t.feature).label, d = inputs.liveDecision(t)
        let title = t.keeps ? s("compat_try_title", label) : s("compat_unfinished_test_title", label)
        func text(_ v: Int) -> String { d.variant?.text(v) ?? String(v) }
        func card(message: String? = nil, live: Bool = false, question: String? = nil, outcomes: String? = nil, restoration: String? = nil,
                  ok: Bool = false, actions: [Action]) -> Card {
            Card(kind: .live, testId: t.testId, title: title, lines: [], outcomes: outcomes, message: message, live: live, question: question,
                 restoration: restoration, restorationOK: ok, parked: nil, reason: nil, actions: actions)
        }
        switch t.phase {
        // A try approves itself once its baseline matches: until then it can be cancelled with nothing written.
        case .precheck, .baseline:
            return card(message: s("compat_reading_current"), actions: [Action(kind: .cancel, title: s("common_cancel"), enabled: true, primary: false, spoken: nil)])
        case .targetPending, .targetAwait:
            return card(message: s("compat_changing_to", text(t.target)), live: true, actions: [])
        case .restorePending, .restoreAwait:
            let back = t.baseline.map(text) ?? ""
            return card(message: t.verifying ? s("compat_checking_unchanged") : s("compat_setting_back", back), live: true, actions: [])
        case .observe:
            return card(question: question(t.feature, d.label(t.target), text(t.target)), actions: [
                Action(kind: .yes, title: s("compat_yes"), enabled: true, primary: true, spoken: nil),
                Action(kind: .no, title: s("compat_no"), enabled: true, primary: false, spoken: nil),
                Action(kind: .skip, title: s("compat_skip"), enabled: true, primary: false, spoken: nil)])
        default:
            var outcomes: String?, restoration: String?, ok = false
            if !t.nothingWritten {
                outcomes = join(t.outcomeLabels)
                let r = t.restorationStatus, kept = t.keeps && r == TestJournal.declined
                // A try that left a value Volt doesn't offer here has no Set back.
                let keptText = inputs.session?.setBackValue(t.feature) != nil ? s("compat_kept_set_back") : s("compat_kept")
                restoration = kept ? keptText : r == TestJournal.confirmed ? s("compat_restoration_confirmed") : s("compat_restoration_outstanding")
                ok = r == TestJournal.confirmed || kept
            }
            return card(message: t.note.key.isEmpty ? nil : t.note.text, outcomes: outcomes, restoration: restoration, ok: ok,
                        actions: [Action(kind: .close, title: s("common_close"), enabled: true, primary: false, spoken: nil)])
        }
    }

    /// CompatibilityPanel.unfinished (java:200-229). The only write it offers is Restore to / Set to, which writes the
    /// entry's journalled baseline (BleController.restoreTest); every other action records a decision and writes nothing.
    static func unfinishedCard(_ inputs: Inputs, _ e: TestJournal.Entry, parked: Bool) -> Card {
        let label = ScooterCommands.find(e.feature).label, d = inputs.decision(e)
        func text(_ v: Int) -> String { d.variant?.text(v) ?? String(v) }
        let title = e.isTry ? s("compat_unfinished_try_title", label) : s("compat_unfinished_test_title", label)
        let lines = [Line(label: e.isTry ? s("compat_before_try") : s("compat_before_test"), value: text(Int(e.baseline))),
                     Line(label: e.isTry ? s("compat_value_tried") : s("compat_test_value"), value: text(Int(e.target)))]
        let outcomes = e.outcomes.isEmpty ? nil : join(e.outcomes.map { GuidedTest.Outcome.label($0) })
        let dismiss = Action(kind: .dismiss, title: s("compat_dismiss_leave"), enabled: true, primary: false,
                             spoken: e.isTry ? s("compat_dismiss_try_description", label) : s("compat_dismiss_test_description", label))
        guard let r = inputs.review(e) else {
            return Card(kind: .unfinished, testId: e.testId, title: title, lines: lines, outcomes: outcomes, message: nil, live: false, question: nil,
                        restoration: nil, restorationOK: false, parked: nil, reason: nil, actions: [dismiss])
        }
        let restore = (r.state == .restoreNeeded || r.state == .changedOutside) && r.restorable
        var parkedTick: Bool?, reason: String?
        if restore && d.reason == .parkedUnconfirmed { parkedTick = parked }
        else if restore && !d.available { reason = d.reasonText }
        var actions: [Action] = []
        switch r.state {
        case .firmwareChanged:
            actions.append(Action(kind: .continueAnyway, title: s("compat_continue_anyway"), enabled: true, primary: false, spoken: nil))
        case .alreadyRestored:
            actions.append(Action(kind: .markRestored, title: s("compat_mark_restored"), enabled: true, primary: true, spoken: nil))
        case .restoreNeeded:
            // java:216-219: Restore to <before the try>; a try may have worked, so it can be kept as tried.
            if restore { actions.append(Action(kind: .restore, title: s("compat_restore_to", text(Int(e.baseline))), enabled: d.available, primary: true, spoken: nil)) }
            if e.isTry { actions.append(Action(kind: .keep, title: s("compat_keep_value", text(Int(e.target))), enabled: true, primary: false, spoken: nil)) }
        case .changedOutside:
            // java:221-223: keep what it shows now, or Set to <before the try> (the same baseline write, restoreTest).
            if let current = r.current { actions.append(Action(kind: .keep, title: s("compat_keep_value", text(current)), enabled: true, primary: false, spoken: nil)) }
            if restore { actions.append(Action(kind: .restore, title: s("compat_set_value", text(Int(e.baseline))), enabled: d.available, primary: true, spoken: nil)) }
        default: break
        }
        actions.append(dismiss)
        return Card(kind: .unfinished, testId: e.testId, title: title, lines: lines, outcomes: outcomes, message: r.message.text, live: false, question: nil,
                    restoration: nil, restorationOK: false, parked: parkedTick, reason: reason, actions: actions)
    }

    /// CompatibilityPanel.orphaned: a removed scooter's unfinished try can only be dismissed.
    static func orphanedCard(_ e: TestJournal.Entry) -> Card {
        let label = ScooterCommands.find(e.feature).label
        return Card(kind: .orphaned, testId: e.testId, title: s("compat_unfinished_test_title", label), lines: [],
                    outcomes: e.outcomes.isEmpty ? nil : join(e.outcomes.map { GuidedTest.Outcome.label($0) }), message: s("compat_orphan_body"),
                    live: false, question: nil, restoration: nil, restorationOK: false, parked: nil, reason: nil,
                    actions: [Action(kind: .dismiss, title: s("compat_dismiss"), enabled: true, primary: false, spoken: s("compat_dismiss_orphan_description", label))])
    }

    /// Keep or Dismiss (BleController.keepTest / dismissTest): recorded as declined, never written. With no session for
    /// this scooter (offline, or a removed scooter's entry) the journal records it directly: no try runs then. Refused
    /// while simulating.
    @discardableResult
    public static func decline(_ inputs: Inputs, _ testId: String, kept: Bool, wallMs: Int64) -> Bool {
        // Nothing in a simulation resolves a saved scooter's record.
        if inputs.simulating { return false }
        if let session = inputs.session { return kept ? session.keepTest(testId, wallMs: wallMs) : session.dismissTest(testId, wallMs: wallMs) }
        do { try inputs.journal.resolve(testId, how: TestJournal.declined, note: kept ? "kept" : "dismissed", wallMs: wallMs); return true }
        catch { return false }
    }

    static func join(_ parts: [String]) -> String { parts.joined(separator: " · ") }

    private static func s(_ key: String, _ args: TextArgument...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map(\.textArg))
    }
}
