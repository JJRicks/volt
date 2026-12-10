// Service › Experimental controls (Android's MoreScreen.lab, refreshLab, buildLab, labRow, refreshLabRow, labStatus and
// LabSheet.refresh), as a pure model the page and its try sheet draw: the intro card, the one notice that holds every
// row, the controls to try (ModelRegistry.experimental, most likely to work first) and those this scooter doesn't
// report, then Help verify (controls the official app offers on this model that Volt hasn't verified here:
// ModelRegistry.verifiable, MoreScreen.java:2098-2150), each row's status, value and action, and one control's try
// sheet. An unfinished try's Review opens the review (TestReviewPage: Restore, Keep, Dismiss); the journal refuses a new
// try meanwhile. Every write goes through ControlPanel.tryValue / setBack (Session's journalled guided write on a
// scooter, a plain change on the simulator), never from here.
import Foundation

public enum ExperimentalPage {
    /// What the page and the sheet read, taken once per draw.
    public struct Inputs {
        public let descriptor: DeviceDescriptor?
        public let ready: Bool
        /// No connection at all (Android's State.DISCONNECTED): the Connect button shows, not the held notice.
        public let disconnected: Bool
        public let simulated: Bool
        public let units: String
        let decision: (String) -> CapabilityResolver.Decision
        /// Help verify's decision (BleController.verifyDecision): the guided-test table's rule for a control the official
        /// app offers here.
        let verifyDecision: (String) -> CapabilityResolver.Decision
        let latestTry: (String) -> TestJournal.Entry?
        let triedBefore: (String) -> Bool
        let before: (String) -> Int?
        public let test: GuidedTest?
        /// A change in flight (BleController.pending) or a try running (testing).
        public let pending: Bool
        public let testing: Bool

        /// With no session: the saved active scooter (Android's BleController.descriptor offline is the profile's,
        /// java:535-544) and its journal, so the page names its model's tries and an unfinished one still reads so.
        public struct Offline {
            public let descriptor: DeviceDescriptor?
            public let journal: TestJournal?
            public let profileId: String?
            public init(descriptor: DeviceDescriptor?, journal: TestJournal?, profileId: String?) {
                self.descriptor = descriptor; self.journal = journal; self.profileId = profileId
            }
        }

        /// `disconnected`: no connection at all (nil: no session). `offline`: the saved scooter, read when there is no
        /// session.
        public init(session: Session?, panel: ControlPanel, units: String, disconnected: Bool? = nil, offline: Offline? = nil) {
            let saved = session == nil ? offline : nil
            let d = session?.descriptor ?? saved?.descriptor
            descriptor = d
            ready = session?.state == .ready
            self.disconnected = disconnected ?? (session == nil)
            simulated = session?.simulated ?? false
            self.units = units
            decision = { key in session?.tryDecision(key) ?? CapabilityResolver.decidePhoneTry(key, d, nil, nil) }
            verifyDecision = { key in session?.verifyDecision(key) ?? CapabilityResolver.decideVerify(key, d, nil, nil) }
            latestTry = { key in
                if let session { return session.latestTry(key) }
                guard let saved, let journal = saved.journal, let id = saved.profileId else { return nil }
                return journal.latestTry(id, key)
            }
            triedBefore = { key in
                if let session { return session.triedBefore(key) }
                guard let saved, let journal = saved.journal, let id = saved.profileId else { return false }
                return journal.triedBefore(id, key)
            }
            before = { panel.setBackValue($0) }
            test = session?.test
            pending = session?.pendingChange != nil
            testing = session?.testing ?? false
        }

        /// For tests: any inputs.
        init(descriptor: DeviceDescriptor?, ready: Bool, disconnected: Bool, simulated: Bool, units: String,
             decision: @escaping (String) -> CapabilityResolver.Decision, latestTry: @escaping (String) -> TestJournal.Entry? = { _ in nil },
             triedBefore: @escaping (String) -> Bool = { _ in false }, before: @escaping (String) -> Int? = { _ in nil },
             test: GuidedTest? = nil, pending: Bool = false, testing: Bool = false,
             verifyDecision: ((String) -> CapabilityResolver.Decision)? = nil) {
            self.descriptor = descriptor; self.ready = ready; self.disconnected = disconnected; self.simulated = simulated
            self.verifyDecision = verifyDecision ?? { CapabilityResolver.decideVerify($0, descriptor, nil, nil) }
            self.units = units; self.decision = decision; self.latestTry = latestTry; self.triedBefore = triedBefore
            self.before = before; self.test = test; self.pending = pending; self.testing = testing
        }

        /// The value the scooter reports now (BleController.featureValue while ready), or nil.
        func current(_ key: String) -> Int? { ready ? decision(key).current : nil }
    }

    // MARK: status

    public enum Tone: String, Equatable, Sendable { case muted, ok, danger, orange }
    /// A row's or the sheet's status (LadderPill): its words from longest to shortest (the first that fits shows, the
    /// first is spoken; an empty last rung takes no room), its colour, and whether it is a filled pill or quiet words.
    public struct Status: Equatable, Sendable {
        public let rungs: [String]
        public let tone: Tone
        public let filled: Bool
        public let quiet: Bool
        static func pill(_ tone: Tone, _ filled: Bool, _ rungs: String...) -> Status { Status(rungs: rungs, tone: tone, filled: filled, quiet: false) }
        static func words(_ tone: Tone, _ rungs: [String]) -> Status { Status(rungs: rungs, tone: tone, filled: false, quiet: true) }
        public var spoken: String { rungs.first ?? "" }
    }

    /// labStatus: the running try of this control, what its last journalled try read back, or quiet words before any.
    static func status(_ inputs: Inputs, _ key: String, sheet: Bool) -> Status {
        if let live = live(inputs, key) {
            switch live.phase {
            case .observe:
                return sheet ? .pill(.orange, true, s("more_lab_status_waiting"), s("more_lab_status_waiting_short"))
                    : .pill(.orange, true, s("more_lab_status_ask"), s("more_lab_status_ask_short"))
            case .restorePending, .restoreAwait: return .pill(.muted, false, s("more_lab_status_setting_back"))
            default: return .pill(.muted, false, s("more_lab_status_checking"))
            }
        }
        // The simulator changes the simulated scooter only: no scooter evidence either way.
        if inputs.simulated && inputs.before(key) != nil { return .words(.muted, [s("more_lab_status_simulated"), s("more_lab_status_simulated_short")]) }
        let last = inputs.simulated ? nil : inputs.latestTry(key)
        if let last, !last.resolved { return .pill(.danger, true, s("more_lab_status_unfinished"), s("more_lab_status_unfinished_short")) }
        // A pruned try leaves Tried before (LabStatusRungs.triedBefore), never Not tried yet.
        if last == nil && !inputs.simulated && inputs.triedBefore(key) {
            return .words(.muted, [s("more_lab_status_tried_before"), s("more_lab_status_tried_before_short"), ""])
        }
        guard let last else { return .words(.muted, [s("more_lab_status_not_tried"), ""]) }
        switch tryResult(last) {
        case "worked_here": return .pill(.ok, true, s("more_lab_status_worked"), s("more_lab_status_worked_short"))
        case "refused": return .pill(.danger, true, s("more_lab_status_refused"), s("more_lab_status_refused_short"))
        case "other_value": return .pill(.orange, true, s("more_lab_status_other_value"), s("more_lab_status_other_value_short"))
        case "not_sent": return .pill(.muted, false, s("more_lab_status_not_sent"))
        case "no_change_seen": return .pill(.muted, false, s("more_lab_status_no_change"), s("more_lab_status_no_change_short"))
        // Sent, but no conclusive readback (or interrupted): never called no change or not sent.
        default:
            return .pill(.orange, true, sheet ? s("more_lab_status_unconfirmed_sheet") : s("more_lab_status_unconfirmed"), s("more_lab_status_unconfirmed"))
        }
    }

    /// CompatibilityReport.tryResult(Entry): the first wire outcome, the owner's "effect observed" left out.
    static func tryResult(_ e: TestJournal.Entry) -> String {
        CompatibilityReport.tryResult(e.outcomes.compactMap { GuidedTest.Outcome.parse($0) }.filter { $0 != .effectObserved }.map(\.reportToken))
    }

    /// The running (not finished) try of this control, or nil.
    static func live(_ inputs: Inputs, _ key: String) -> GuidedTest? {
        guard let t = inputs.test, !t.terminal, t.keeps, t.feature == key else { return nil }
        return t
    }
    /// This control's latest try when it didn't finish (it waits for the owner's review), or nil.
    static func unfinished(_ inputs: Inputs, _ key: String) -> TestJournal.Entry? {
        if inputs.simulated || live(inputs, key) != nil { return nil }
        guard let e = inputs.latestTry(key), !e.resolved else { return nil }
        return e
    }
    /// Set back is offered once a try left the control on another valid value than before the first try.
    static func setBackShown(_ d: CapabilityResolver.Decision, _ current: Int?, _ before: Int?) -> Bool {
        guard let before, let current, before != current, let v = d.variant else { return false }
        return v.allows(before)
    }

    // MARK: values

    /// labValue: the value as the rider reads it (another model's labels, speeds in the rider's units, a 0 km/h
    /// kick-start as Standing start).
    public static func value(_ key: String, _ d: CapabilityResolver.Decision, _ value: Int, units: String) -> String {
        if key == "start_speed" && value == 0 { return s("more_lab_standing_start") }
        if d.oemLabel(value) != nil, let v = d.variant { return v.text(value) }
        guard let f = ScooterCommands.feature(key) else { return String(value) }
        return OptionText.shown(DisplayUnits.featureValueText(f, value, units: units))
    }

    // MARK: the page

    public struct Row: Equatable, Identifiable, Sendable {
        public let key: String
        public let label: String
        /// The icon's key (Ui.featureIcon).
        public var id: String { key }
        /// False: a control this scooter doesn't report (muted, no status, no action).
        public let reported: Bool
        public let status: Status?
        /// "Now 3 km/h", "Now 1 km/h · was 3 km/h", and why it can't be tried now; nil for none.
        public let now: String?
        public let action: Action?
        public let actionEnabled: Bool
        public let actionSpoken: String
        public let spoken: String
    }
    public enum Action: String, Equatable, Sendable {
        case tryIt, setBack, review
        public var title: String {
            switch self {
            case .tryIt: return s("more_lab_try")
            case .setBack: return s("more_lab_set_back")
            case .review: return s("more_lab_review")
            }
        }
    }

    public struct Page: Equatable, Sendable {
        public let title: String
        public let intro: String
        public let connect: Bool
        public let notice: String?
        public let tryRows: [Row]
        /// Help verify's rows (MoreScreen.buildLab's "lab-verify" group).
        public let verifyRows: [Row]
        public let absentRows: [Row]
        public let footer: String
    }

    /// The reasons that hold every row at once: the page says them once (labHeld), not on each row.
    static let held: [CapabilityResolver.Reason] = [.notConnected, .statusStale, .moving, .noMotionReport, .warningActive, .locked,
                                                     .ownerOnly, .discoveryActive, .testActive, .recording, CapabilityResolver.offReason]
    static func heldWords(_ reason: CapabilityResolver.Reason) -> String {
        switch reason {
        case .notConnected: return s("more_lab_held_connect")
        case .statusStale: return s("more_lab_held_stale")
        case .moving: return s("more_lab_held_moving")
        case .noMotionReport: return s("more_lab_held_parked")
        case .warningActive: return s("more_lab_held_warning")
        case .locked: return s("more_lab_held_locked")
        case .ownerOnly: return s("more_lab_held_owner")
        case .discoveryActive: return s("more_lab_held_discovery")
        case .testActive: return s("more_lab_held_test")
        case .recording: return s("more_lab_held_recording")
        default: return CapabilityResolver.text(reason)
        }
    }

    /// The model the page names: "the UT5 MAX", "the N65i", "Model 24431" or "your model".
    public static func modelWords(_ d: DeviceDescriptor?) -> String {
        let name = ModelRegistry.modelName(d)
        if !name.isEmpty { return s("more_lab_model_named", name) }
        let line = ModelRegistry.modelLine(d)
        return line.isEmpty ? s("more_lab_model_yours") : line
    }

    /// labEmpty: why there's nothing to try.
    static func empty(_ d: DeviceDescriptor?) -> String {
        let r = ModelRegistry.resolve(d)
        switch r.layer {
        case .unsupportedProduct, .unsupportedTransport: return s("more_lab_empty_product")
        case .oemGroup: return s("more_lab_empty_oem", modelWords(d))
        case .ut5Max: return s("more_lab_empty_ut5")
        case .shared:
            if r.conflict { return s("more_lab_empty_conflict") }
            if d?.pidSource == .advertised { return s("more_lab_empty_unlisted") }
            if d?.pidSource == .serial { return s("more_lab_empty_identify") }
            return s("more_lab_empty_connect")
        }
    }

    /// The controls ModelRegistry.experimental lists for this model, then those ModelRegistry.verifiable lists (Help
    /// verify), split into those to try, to help verify, and those this scooter doesn't report (refreshLab,
    /// MoreScreen.java:2098-2135). A control whose try decision isn't experimental (the iPhone's never-tried ones
    /// included) isn't listed as a try; a Help verify control needs a known encoding.
    public static func page(_ inputs: Inputs) -> Page {
        let d = inputs.descriptor
        let r = ModelRegistry.resolve(d)
        let labKeys = ModelRegistry.experimental(d)
        var tryable: [String] = [], verify: [String] = [], absent: [String] = []
        for key in labKeys {
            let decision = inputs.decision(key)
            guard decision.experimental else { continue }
            if inputs.ready && decision.reason == .fieldAbsent { absent.append(key) } else { tryable.append(key) }
        }
        // Disconnected with no saved scooter, or one saved with no identity yet (no serial, no Model ID), there is no
        // model to name: no Help verify (main's "Connect your scooter" state), never the shared layer's guess presented
        // as "your model" (#908 r1 F03, r2 F03; Android lists it then).
        let anonymous = d.map { $0.pidSource == .none } ?? true
        let verifiable = anonymous && inputs.disconnected ? [] : ModelRegistry.verifiable(d)
        for key in verifiable where !CapabilityResolver.neverTriedOnPhone.contains(key) {
            let decision = inputs.verifyDecision(key)
            guard decision.support == .knownEncoding else { continue }
            if inputs.ready && decision.reason == .fieldAbsent { absent.append(key) } else { verify.append(key) }
        }
        let experimental = !tryable.isEmpty || absent.contains { labKeys.contains($0) }
        let rows = experimental || !verify.isEmpty || !absent.isEmpty
        let footer = (r.layer == .oemGroup ? s("more_lab_foot_oem") : r.layer == .ut5Max ? s("more_lab_foot_elsewhere") : s("more_lab_foot"))
            + (rows ? s("more_lab_kept") : "")
        // Disconnected, the Connect button says it; while connecting, the notice does.
        var heldReason: CapabilityResolver.Reason?
        for key in tryable + verify where heldReason == nil {
            let reason = inputs.decision(key).reason
            if held.contains(reason) { heldReason = reason }
        }
        let notice: String? = {
            guard let reason = heldReason, !(reason == .notConnected && inputs.disconnected) else { return nil }
            return reason == .notConnected ? s("more_connecting") : heldWords(reason)
        }()
        return Page(title: experimental ? s("more_lab_untested") : rows ? s("more_lab_help_verify") : s("more_lab_nothing"),
                    intro: experimental ? s("more_lab_intro_untested", modelWords(d)) : rows ? s("more_lab_intro_verify", modelWords(d)) : empty(d),
                    connect: inputs.disconnected, notice: notice,
                    tryRows: tryable.map { row(inputs, $0) }, verifyRows: verify.map { row(inputs, $0) }, absentRows: absent.map(absentRow),
                    footer: footer)
    }

    static func row(_ inputs: Inputs, _ key: String) -> Row {
        let f = ScooterCommands.find(key)
        let d = inputs.decision(key)
        let current = inputs.current(key), before = inputs.before(key)
        let status = self.status(inputs, key, sheet: false)
        let back = setBackShown(d, current, before), review = unfinished(inputs, key) != nil
        var text = current.map { c in back ? s("more_lab_now_was", value(key, d, c, units: inputs.units), value(key, d, before!, units: inputs.units))
                                           : s("more_lab_now", value(key, d, c, units: inputs.units)) } ?? ""
        if !d.available && d.reason != .busy && !held.contains(d.reason) {
            text = text.isEmpty ? s("more_plain", d.reasonText) : s("more_lab_value_reason", text, d.reasonText)
        }
        // Ride-blocked stays tappable so the tap can say why; the write gate still refuses it. Review always opens the
        // review (restore, keep or dismiss: MoreScreen.java:2241).
        let usable = review || (d.available || d.blockedByRide) && !inputs.pending
        let action: Action = review ? .review : back ? .setBack : .tryIt
        // The name inside the spoken sentence: lower-cased in English only (Feature.inSentence, #981).
        let lower = f.inSentence
        let actionSpoken = review ? s("more_lab_review_row", lower)
            : back ? s("more_lab_set_back_row", lower, value(key, d, before!, units: inputs.units)) : s("more_lab_try_row", lower)
        let spoken = text.isEmpty ? s("more_lab_row", f.label, status.spoken) : s("more_lab_row_value", f.label, status.spoken, text)
        return Row(key: key, label: f.label, reported: true, status: status, now: text.isEmpty ? nil : text, action: action,
                   actionEnabled: usable, actionSpoken: actionSpoken, spoken: spoken)
    }

    static func absentRow(_ key: String) -> Row {
        let f = ScooterCommands.find(key)
        return Row(key: key, label: f.label, reported: false, status: nil, now: nil, action: nil, actionEnabled: false, actionSpoken: "",
                   spoken: s("more_lab_absent_row", f.label))
    }

    /// Whether a control's try sheet opens (inspectQuickFeature, and a refresh keeps it open): a try decision with a
    /// known encoding, Experimental or Help verify (MoreScreen.java:2348, 2529).
    public static func sheetOpens(_ inputs: Inputs, _ key: String) -> Bool {
        inputs.decision(key).support == .knownEncoding
    }

    // MARK: the try sheet

    public struct Option: Equatable, Sendable {
        public let value: Int
        public let label: String
        public let isNow: Bool
        public let selected: Bool
    }
    public struct Sheet: Equatable, Sendable {
        public let title: String
        public let cautionTitle: String
        public let why: String
        public let now: String
        public let status: Status
        public let refusedNote: Bool
        /// Energy recovery read back as set (Worked here): the scooter accepted it, but some models ride the same
        /// (MoreScreen.java:2636-2640, 2775-2776; CompatibilityReport.acceptedOnly).
        public let acceptedNote: Bool
        /// What Volt is doing now (reading, sending, setting back), or why a try ended with nothing written.
        public let progress: String?
        /// "Did you see it change?" while the try waits for the owner's answer.
        public let question: String?
        /// The unfinished try's words and its Review button (MoreScreen.java:2445-2449).
        public let unfinished: Bool
        /// The value controls (hidden while a try runs or one is unfinished).
        public let controls: Bool
        /// A slider over the allowed range (a range without listed values), else radio rows.
        public let sliding: Bool
        public let options: [Option]
        /// The slider's values (allowed only) and its shown value.
        public let range: [Int]
        public let sliderText: String
        /// The value the controls hold now (the selection, or the default pick).
        public let selected: Int?
        public let goTitle: String
        public let goShown: Bool
        public let goEnabled: Bool
        public let caution: String?
        public let reason: String?
        public let backShown: Bool
        public let backTitle: String
        public let backEnabled: Bool
        /// The source line ("Command 0x6A · status byte 19"): Android writes it in English (MoreScreen, its l10n
        /// baseline); the iPhone says the same words through ios_lab_command_source and _selector.
        public let source: String?
    }

    /// LabSheet.refresh for one control and the owner's pick (nil: the default, the first value other than the current
    /// one), or nil when the sheet should close (the control isn't an Experimental try now).
    public static func sheet(_ inputs: Inputs, _ key: String, selected picked: Int?) -> Sheet? {
        guard sheetOpens(inputs, key) else { return nil }
        let f = ScooterCommands.find(key)
        let d = inputs.decision(key)
        let units = inputs.units
        func shown(_ v: Int) -> String { value(key, d, v, units: units) }
        let current = inputs.current(key), before = inputs.before(key)
        let live = live(inputs, key), ended = inputs.test
        let asking = live?.phase == .observe, held = unfinished(inputs, key) != nil
        var doing = ""
        if let live, !asking {
            if live.restoring { doing = live.verifying ? s("more_lab_checking_unchanged") : s("more_lab_setting_back_to", live.baseline.map(shown) ?? "—") }
            else if live.phase == .precheck || live.phase == .baseline { doing = s("more_lab_reading_current") }
            else { doing = s("more_lab_sending", shown(live.target)) }
        }
        // A try that ended without writing (the value changed, or a condition failed) says why once.
        if live == nil, let t = ended, t.terminal, t.keeps, t.feature == key, t.nothingWritten, !t.note.key.isEmpty { doing = t.note.text }
        // A range without listed values (the UT5 MAX speed caps) is a slider; anything else is radio rows.
        let v = d.variant
        let sliding = v != nil && v!.values.isEmpty
        let range: [Int] = sliding ? stride(from: v!.min, through: v!.max, by: Swift.max(1, v!.step)).filter { v!.allows($0) } : []
        let values = sliding ? [] : d.values
        var selected = picked
        if selected == nil, let current {
            selected = values.first { $0 != current }
            if selected == nil && range.count > 1 { selected = range[range.firstIndex(of: current) == 0 ? 1 : 0] }
        }
        let busy = inputs.pending || inputs.testing
        let change = selected != nil && current != nil && selected != current && d.allows(selected!)
        let last = inputs.simulated || live != nil ? nil : inputs.latestTry(key)
        let refused = last.map { $0.resolved && tryResult($0) == "refused" } ?? false
        let goTitle: String
        if let selected {
            goTitle = current == selected ? s("more_lab_already", shown(selected))
                : refused ? s("more_lab_try_again_value", shown(selected)) : s("more_lab_try_value", shown(selected))
        } else { goTitle = refused ? s("common_try_again") : s("more_lab_try") }
        var caution: String? = change ? ModelRegistry.experimentalCaution(key, selected!, inputs.descriptor) : nil
        // From a setting shown but not offered here (kick-start below 3 km/h), a try moves to an offered value for good.
        if caution == nil, change, let v, let current, !v.allows(current), v.shows(current) { caution = s("more_lab_cant_set_back", shown(current)) }
        let why = d.available || d.reason == .busy ? nil : d.reasonText
        let showBack = setBackShown(d, current, before)
        let goShown = !(showBack && (selected == nil || selected == current || selected == before))
        let source = v.map { v -> String in
            let command = String(format: "0x%02X", v.cmd)
            return v.selector.isEmpty ? s("ios_lab_command_source", command, v.offset)
                : s("ios_lab_command_source_selector", command, v.selector[0], v.offset)
        }
        // Help verify (a control the official app offers here, not verified by Volt): its own caution words, and the
        // compatibility test's question for what to look for (MoreScreen.java:2407-2416, 2542).
        let verify = !d.experimental
        let question: String? = !asking ? nil : verify
            ? TestReviewPage.question(key, d.oemLabel(live!.target) ?? DisplayUnits.featureValue(f, live!.target, units: units), shown(live!.target))
            : s("more_lab_did_you_see")
        return Sheet(title: f.label,
                     cautionTitle: verify ? s("more_lab_sheet_unverified", modelWords(inputs.descriptor)) : s("more_lab_sheet_untested", modelWords(inputs.descriptor)),
                     why: verify ? s("more_lab_verify_why") : whyWords(key, inputs.descriptor),
                     now: current.map(shown) ?? "—", status: status(inputs, key, sheet: true), refusedNote: refused && !held,
                     acceptedNote: !held && (last.map { $0.resolved && CompatibilityReport.acceptedOnly(key, tryResult($0)) } ?? false),
                     progress: doing.isEmpty ? nil : doing, question: question, unfinished: held,
                     controls: live == nil && !held, sliding: sliding,
                     options: values.map { Option(value: $0, label: shown($0), isNow: $0 == current, selected: $0 == selected) },
                     range: range, sliderText: selected.map(shown) ?? "—", selected: selected,
                     goTitle: goTitle, goShown: goShown, goEnabled: d.available && !busy && change, caution: caution, reason: why,
                     backShown: showBack, backTitle: showBack ? s("more_lab_set_back_to", shown(before!)) : "", backEnabled: d.available && !busy,
                     source: source)
    }

    /// labWhy: where the official app offers this control instead, in plain words.
    static func whyWords(_ key: String, _ d: DeviceDescriptor?) -> String {
        if key == "start_speed" && ModelRegistry.lowStartBesideOrdinary(d) { return s("more_lab_why_region_start") }
        // Android's labWhy (version 22): energy recovery Off beside a Low–High settings row takes the standard caveat.
        let energyOff = key == "energy_recovery" && ModelRegistry.energyOffBesideOrdinary(d)
        let n = energyOff ? [0, 0, 0, 0] : ModelRegistry.offeredElsewhere(key, d)
        return n[2] > 0 ? TextCatalog.plural("more_lab_why_offered", n[2], n[2]) : s("more_lab_why_none")
    }

    private static func s(_ key: String, _ args: TextArgument...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map(\.textArg))
    }
}
