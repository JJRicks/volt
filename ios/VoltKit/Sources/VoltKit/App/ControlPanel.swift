// What the iPhone's lock bar and Controls page show, and the only way they change the scooter: Session.lock and
// Session.change, so every write goes through CapabilityResolver, then MutationGate, then readback confirmation
// (#691's write path). The panel never builds a frame. Pure apart from the session it's given.
//
// Rows come from ControlsPages (Android's page order) and the model's own decisions; each row offers only the values
// its decision allows (Decision.allows, the same domain the gate admits), so the page can't even present a speed
// outside the official range. Never offered: the handlebar PIN, proximity unlock, releasing the scooter, firmware, and
// time rows (charge scheduling).

public final class ControlPanel {
    /// A control's latest result, as Android's result chips word it.
    public enum Result: Equatable, Sendable {
        case confirmed
        /// Sent, then no readback in time, or the link dropped: it may or may not have been applied.
        case notConfirmed
        case rejected(Int)
        case acceptedUnreadable
        /// Never sent.
        case cancelled
        /// The gate (or the value's builder) refused it: its words.
        case refused(String)
    }

    public struct LockBar: Equatable, Sendable {
        public enum State: Equatable, Sendable { case locked, unlocked, unknown }
        public let state: State
        /// The session is open and this state is from its fresh status.
        public let live: Bool
        /// A lock or unlock is waiting for its readback.
        public let pending: Bool
        /// Tapping asks for this (true locks, false unlocks); nil when a tap can't do anything now.
        public let target: Bool?
        /// The last tap's outcome or refusal, in Android's words; nil when there's nothing to say.
        public let note: String?
        /// The confirmed state changed this many times (haptics follow it).
        public let confirmations: Int

        /// The bar's state word: Locked, Unlocked, Updating…, a last-known word, or Lock state unknown.
        public var word: String {
            if pending { return ControlsText.lockUpdating }
            switch (state, live) {
            case (.locked, true): return ControlsText.lockLocked
            case (.unlocked, true): return ControlsText.lockUnlocked
            case (.locked, false): return ControlsText.lockLastKnownLocked
            case (.unlocked, false): return ControlsText.lockLastKnownUnlocked
            case (.unknown, _): return ControlsText.lockStateUnknown
            }
        }
        /// What a tap does (Lock or Unlock), or nil.
        public var actionWord: String? { target.map { $0 ? ControlsText.lockActionLock : ControlsText.lockActionUnlock } }
        public var accessibilityLabel: String {
            guard live, !pending else { return ControlsText.lockSwitchUnavailable }
            switch state {
            case .locked: return ControlsText.lockSwitchLocked
            case .unlocked: return ControlsText.lockSwitchUnlocked
            case .unknown: return ControlsText.lockSwitchUnavailable
            }
        }
    }

    public struct Option: Equatable, Sendable, Identifiable {
        public let value: Int
        public let label: String
        public var id: Int { value }
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case toggle
            case choice
            /// A number in steps (kick-start speed, speed limits): its options are every allowed step.
            case slider
            /// The UT5 MAX Maximum speed card (its four fixed speeds).
            case topSpeed
            /// A control this model tries only from Experimental controls: labelled, never changed here.
            case experimental
        }
        public let key: String
        public let label: String
        /// The catalogue's short description, or "".
        public let about: String
        public let kind: Kind
        public let unit: String
        /// Every value the row offers: exactly those its decision allows, in order.
        public let options: [Option]
        /// The scooter's value by readback, or nil.
        public let current: Int?
        public let currentText: String?
        /// A tap may ask for a change now (the gate decides again when it's sent).
        public let enabled: Bool
        /// The value being written, while it waits for its readback.
        public let pendingValue: Int?
        /// The latest result, refusal, or "Unconfirmed here"; nil when there's nothing to say.
        public let note: String?
        public var id: String { key }
        public var pending: Bool { pendingValue != nil }
        /// The toggle's On value (1, or the second option), for a switch.
        public var onValue: Int? { kind == .toggle ? options.last?.value : nil }
    }

    public struct Section: Equatable, Sendable, Identifiable {
        public let page: String
        public let title: String
        public let rows: [Row]
        public var id: String { page }
    }

    public struct Snapshot: Equatable, Sendable {
        public let lock: LockBar
        public let sections: [Section]
        /// The session is open: rows may change.
        public let live: Bool
        /// Whether the model is known to the resolver beyond the lock (else readings and lock only).
        public var hasControls: Bool { !sections.isEmpty }
        public static let empty = Snapshot(lock: LockBar(state: .unknown, live: false, pending: false, target: nil, note: nil, confirmations: 0),
                                           sections: [], live: false)
    }

    /// The pages the Controls page shows, in order (each a section).
    public static let pages = [ControlsPages.controls, ControlsPages.controlsAssists, ControlsPages.controlsLimits, ControlsPages.battery,
                               ControlsPages.batteryModes, ControlsPages.lights, ControlsPages.lightsLine, ControlsPages.lightsStar,
                               ControlsPages.security]

    public private(set) var session: Session?
    private var results: [String: Result] = [:]
    private var lastLock: LockBar.State = .unknown
    private var confirmations = 0

    public init() {}

    /// The connection's current session (a new one after each reconnect). Results and the last lock state stay.
    public func attach(_ session: Session?) { self.session = session }

    // MARK: changes

    /// Lock (true) or unlock (false) through Session.lock: the gate's refusal is kept as the bar's note.
    @discardableResult
    public func lock(_ locked: Bool) -> ChangeRequest { record("lock", session?.lock(locked)) }

    /// Changes one control through Session.change. A value the row doesn't offer never reaches the session.
    @discardableResult
    public func change(_ feature: String, to value: Int) -> ChangeRequest {
        // The lock has its own bar; the PIN and proximity unlock are never offered on the iPhone.
        guard !ControlsPages.never.contains(feature) else { return .invalid(ControlsText.refusalNotAvailable) }
        guard let session else { return record(feature, .refused(.notConnected, ControlsText.reasonNotConnected)) }
        guard offered(feature, session).contains(value) else {
            return record(feature, .invalid(ControlsText.refusalOutsideDomain))
        }
        return record(feature, session.change(feature, to: value))
    }

    /// The confirmation to ask before sending this value (ModelRegistry.caution: official-mapped models only), or nil.
    public func caution(_ feature: String, _ value: Int) -> String? {
        guard let session else { return nil }
        return ModelRegistry.caution(session.decision(feature), value)
    }

    /// The session's delegate passes every finished change here.
    public func finished(_ outcome: ChangeOutcome, session from: Session) {
        let result: Result
        let feature: String
        switch outcome {
        case .confirmed(let f, _): feature = f; result = .confirmed
        case .clockAccepted: return
        case .rejected(let f, let status): feature = f; result = .rejected(status)
        case .acceptedUnreadable(let f): feature = f; result = .acceptedUnreadable
        case .notConfirmed(let f, _): feature = f; result = .notConfirmed
        case .cancelled(let f, let reason):
            feature = f
            result = reason.map { .refused(CapabilityResolver.text($0)) } ?? .cancelled
        }
        results[feature] = result
        if feature == "lock", case .confirmed = result { confirmations += 1 }
    }

    private func record(_ feature: String, _ request: ChangeRequest?) -> ChangeRequest {
        let request = request ?? .refused(.notConnected, ControlsText.reasonNotConnected)
        switch request {
        case .sent, .alreadySet: results[feature] = nil
        case .refused(_, let words), .invalid(let words): results[feature] = .refused(words)
        }
        return request
    }

    // MARK: what the screens show

    public func snapshot() -> Snapshot {
        guard let session else { return Snapshot(lock: lockBar(nil), sections: [], live: false) }
        return Snapshot(lock: lockBar(session), sections: sections(session), live: session.state == .ready)
    }

    private func lockBar(_ s: Session?) -> LockBar {
        let live = s?.state == .ready && s?.status.fresh(s!.runtime.nowMs, CapabilityResolver.statusMaxAgeMs) == true
        var state = lastLock
        if let s, let value = s.decision("lock").current { state = value == 1 ? .locked : value == 0 ? .unlocked : .unknown }
        if live { lastLock = state }
        let pending = s?.pendingChange?.request.feature == "lock"
        let target: Bool? = live && !pending && state != .unknown ? state == .unlocked : nil
        return LockBar(state: state, live: live, pending: pending, target: target, note: lockNote(), confirmations: confirmations)
    }

    private func lockNote() -> String? {
        switch results["lock"] {
        case nil, .confirmed?: return nil
        case .notConfirmed?, .acceptedUnreadable?: return ControlsText.lockNotConfirmed
        case .cancelled?: return ControlsText.lockConnectionLost
        case .rejected(let code)?: return ControlsText.resultRejected(code)
        case .refused(let words)?: return words
        }
    }

    /// Which rows each page shows for a model, and how: decided from the model alone, so it's kept per descriptor
    /// (ModelRegistry.experimental compares the model with every listed one).
    private enum Placement { case topSpeed, ordinary, experimental }
    private struct Placed { let key: String; let placement: Placement }
    private struct PagePlan { let page: String; let rows: [Placed] }
    private var layout: (descriptor: DeviceDescriptor, pages: [PagePlan])?

    private static func placement(_ id: String, _ d: DeviceDescriptor, topSpeed: Bool, lab: [String]) -> Placed? {
        guard let f = ScooterCommands.feature(id), !ControlsPages.never.contains(id), f.type != .time, f.type != .pin,
              !f.sensitive, !f.requiresBond else { return nil }
        if id == "maximum_speed" && topSpeed { return Placed(key: id, placement: .topSpeed) }
        if ControlsPages.rowOffered(id, d) { return Placed(key: id, placement: .ordinary) }
        if ControlsPages.labOffered(id, d, lab: lab) { return Placed(key: id, placement: .experimental) }
        return nil
    }

    private func pageLayout(_ d: DeviceDescriptor) -> [PagePlan] {
        if let layout, layout.descriptor == d { return layout.pages }
        let lab = ModelRegistry.experimental(d)
        let topSpeed = ControlsPages.topSpeedCard(d)
        var pages: [PagePlan] = []
        for page in ControlPanel.pages {
            guard let spec = ControlsPages.spec(page) else { continue }
            let rows = spec.rows.compactMap { ControlPanel.placement($0, d, topSpeed: topSpeed, lab: lab) }
            if !rows.isEmpty { pages.append(PagePlan(page: page, rows: rows)) }
        }
        layout = (d, pages)
        return pages
    }

    private func sections(_ s: Session) -> [Section] {
        var out: [Section] = []
        for plan in pageLayout(s.descriptor) {
            var rows: [Row] = []
            for item in plan.rows {
                guard let f = ScooterCommands.feature(item.key) else { continue }
                switch item.placement {
                case .topSpeed: rows.append(row(f, s, kind: .topSpeed))
                case .ordinary: rows.append(row(f, s, kind: nil))
                case .experimental: rows.append(experimentalRow(f, s))
                }
            }
            out.append(Section(page: plan.page, title: ControlsText.pageTitles[plan.page] ?? plan.page, rows: rows))
        }
        return out
    }

    /// The values a row offers: its decision's choices (or, for a number, every step of its variant), each allowed by
    /// the decision, exactly the domain the gate admits.
    static func offered(_ decision: CapabilityResolver.Decision) -> [Int] {
        guard decision.support == .knownEncoding, let v = decision.variant else { return [] }
        let candidates: [Int]
        if !decision.values.isEmpty { candidates = decision.values }
        else if !v.values.isEmpty { candidates = v.values }
        else if let f = ScooterCommands.feature(decision.feature), f.type == .slider || v.max > v.min {
            let lo = v.decode == .ut5Feature ? f.min : v.min, hi = v.decode == .ut5Feature ? f.max : v.max
            let step = Swift.max(1, v.decode == .ut5Feature ? f.step : v.step)
            candidates = hi >= lo && (hi - lo) / step <= 512 ? Array(stride(from: lo, through: hi, by: step)) : []
        } else { candidates = [] }
        return candidates.filter { decision.allows($0) }
    }

    private func offered(_ feature: String, _ s: Session) -> [Int] {
        guard ScooterCommands.known(feature) else { return [] }
        if feature == "lock" { return [0, 1] }
        return ControlPanel.offered(s.decision(feature))
    }

    private func row(_ f: ScooterCommands.Feature, _ s: Session, kind forced: Row.Kind?) -> Row {
        let decision = s.decision(f.key)
        let values = ControlPanel.offered(decision)
        let options = values.map { Option(value: $0, label: decision.label($0)) }
        let kind: Row.Kind = forced ?? {
            switch f.type {
            case .toggle: return values.count == 2 ? .toggle : .choice
            case .slider: return .slider
            default: return .choice
            }
        }()
        let current = decision.current
        let live = s.state == .ready
        let pending = s.pendingChange.flatMap { $0.request.feature == f.key ? $0.request.value : nil }
        let enabled = live && pending == nil && s.pendingChange == nil && decision.rowTappable && !values.isEmpty
        return Row(key: f.key, label: f.label, about: f.description, kind: kind, unit: decision.variant?.unit ?? f.unit, options: options,
                   current: current, currentText: current.map { decision.label($0) }, enabled: enabled, pendingValue: pending,
                   note: note(f.key, decision, pending: pending != nil, live: live, descriptor: s.descriptor))
    }

    private func experimentalRow(_ f: ScooterCommands.Feature, _ s: Session) -> Row {
        Row(key: f.key, label: f.label, about: f.description, kind: .experimental, unit: f.unit, options: [], current: nil,
            currentText: nil, enabled: false, pendingValue: nil, note: ControlsText.experimentalNotOnPhone)
    }

    /// The row's note: Confirming… while pending, else its latest result, else the resolver's refusal (Android's
    /// controlNote), else "Unconfirmed here" where an owner saw this model keep its old value.
    private func note(_ key: String, _ d: CapabilityResolver.Decision, pending: Bool, live: Bool, descriptor: DeviceDescriptor) -> String? {
        if pending { return ControlsText.confirming }
        if let result = results[key] {
            switch result {
            case .confirmed: return ControlsText.resultConfirmed
            case .notConfirmed: return ControlsText.resultNotConfirmed
            case .rejected(let code): return ControlsText.resultRejected(code)
            case .acceptedUnreadable: return ControlsText.resultAcceptedUnreadable
            case .cancelled: return ControlsText.resultCancelled
            case .refused(let words): return words
            }
        }
        guard live else { return nil }
        if !d.parkedOnly, d.rowRefusal != nil { return d.reasonText }
        return ModelRegistry.unconfirmed(descriptor, key) ? ControlsText.rowUnconfirmed : nil
    }
}
