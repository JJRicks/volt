// One explicit decision per control: support (from ModelRegistry), availability now (model, runtime and state
// conditions, the MOVING check among them) and evidence. Ported from Volt's CapabilityResolver.java. Pure; it never
// builds a frame. Cached data never authorises: every decision needs this session's fresh status.
// Parity: ios/Parity/controls-v1.json ("decisions", "admit", "runtime").
//
// Not ported: the Android notice helpers (the iPhone's words are Session.securityNotice's).

public enum CapabilityResolver {
    public enum Support: String, CaseIterable, Sendable { case knownEncoding = "KNOWN_ENCODING", unknownMapping = "UNKNOWN_MAPPING", incompatible = "INCOMPATIBLE" }
    public enum Evidence: String, CaseIterable, Sendable {
        case voltVerified = "VOLT_VERIFIED", voltLab = "VOLT_LAB", oemMapped = "OEM_MAPPED", sharedContract = "SHARED_CONTRACT"
        case localTest = "LOCAL_TEST", none = "NONE"
    }
    /// Declaration order is Java's EnumSet order (parity lists them in it).
    public enum Precondition: String, CaseIterable, Sendable {
        case freshStatus = "FRESH_STATUS", stationary = "STATIONARY", motionReport = "MOTION_REPORT", noWarning = "NO_WARNING", owner = "OWNER"
        case unlocked = "UNLOCKED", bonded = "BONDED", pinEnabled = "PIN_ENABLED", firmwareRead = "FIRMWARE_READ", fullPid = "FULL_PID"
    }
    /// REGION_RULE: since registry 17, only Top speed outside the official app's USA bucket.
    public enum Reason: String, CaseIterable, Sendable {
        case none = "NONE", notConnected = "NOT_CONNECTED", statusStale = "STATUS_STALE", fieldAbsent = "FIELD_ABSENT"
        case valueUnknown = "VALUE_UNKNOWN", noChoices = "NO_CHOICES", busy = "BUSY", moving = "MOVING", noMotionReport = "NO_MOTION_REPORT"
        case warningActive = "WARNING_ACTIVE", locked = "LOCKED", ownerOnly = "OWNER_ONLY", needsBond = "NEEDS_BOND", needsPin = "NEEDS_PIN"
        case firmwareUnknown = "FIRMWARE_UNKNOWN", firmwareOld = "FIRMWARE_OLD", fullPidNeeded = "FULL_PID_NEEDED"
        case identityConflict = "IDENTITY_CONFLICT", modelNotIdentified = "MODEL_NOT_IDENTIFIED", modelNotMapped = "MODEL_NOT_MAPPED"
        case modelExcluded = "MODEL_EXCLUDED", regionRule = "REGION_RULE", productUnsupported = "PRODUCT_UNSUPPORTED"
        case transportUnsupported = "TRANSPORT_UNSUPPORTED", discoveryActive = "DISCOVERY_ACTIVE", testActive = "TEST_ACTIVE"
        case notTestable = "NOT_TESTABLE", recording = "RECORDING", needsRealScooter = "NEEDS_REAL_SCOOTER"
        case parkedUnconfirmed = "PARKED_UNCONFIRMED", noTest = "NO_TEST"
    }

    /// The reason a change is refused while the scooter is switched off but answering: no motion report, which it never sends.
    static let offReason = Reason.noMotionReport
    /// Status older than this is stale (the session uses the same bound).
    public static let statusMaxAgeMs: Int64 = 7000

    /// Plain data copied from the session for one evaluation.
    public struct Runtime: Sendable {
        public var simulation = false, ready = false, busy = false, stationary = false, motionSeen = false, warningActive = false
        public var owner = false, bonded = false, pinEnabledFresh = false, discovery = false, test = false
        /// The control a guided test is exercising; while test is true only that test's own writes pass.
        public var testFeature = ""
        public var recording = false
        /// The owner ticked "Scooter is parked" because no motion report has arrived this session.
        public var parkedConfirmed = false
        /// The running test is an Experimental controls try.
        public var testTry = false
        /// Switched off but answering (ScooterPowerState): every change but the charging settings is refused.
        public var scooterOff = false
        /// Charging while scooterOff: the off words are suspended (the reason stays the raw verdict).
        public var offWordsSuspended = false
        public var nowMs: Int64 = 0
        public init() {}
    }

    public struct Decision: Sendable, CustomStringConvertible {
        public let feature: String
        public let support: Support
        public let reason: Reason
        /// nil unless KNOWN_ENCODING.
        public let variant: FeatureVariant?
        public let preconditions: Set<Precondition>
        public let evidence: Evidence
        public let oemNote: String
        public let registryVersion: Int
        public let layer: ModelLayer
        /// Refused because the scooter is switched off but answering, not because of a ride.
        public let switchedOff: Bool
        let status: StatusFields
        let choices: [Int]

        init(_ feature: String, _ layer: ModelLayer, _ rule: ModelRegistry.Rule, _ reason: Reason, _ status: StatusFields?, _ choices: [Int]?,
             _ switchedOff: Bool = false) {
            self.feature = feature; self.layer = layer; self.support = rule.support; self.reason = reason; self.variant = rule.variant
            self.preconditions = rule.preconditions; self.evidence = rule.evidence; self.oemNote = rule.oemNote
            self.registryVersion = ModelRegistry.version; self.status = status ?? .empty; self.choices = choices ?? []
            self.switchedOff = switchedOff
        }

        public var available: Bool { support == .knownEncoding && reason == .none }
        /// An Experimental controls row: a known encoding with a Lab variant.
        public var experimental: Bool { support == .knownEncoding && variant?.lab == true }
        /// Refused only because the scooter is moving, has sent no motion report yet, or (lock) has a warning.
        public var blockedByRide: Bool { support == .knownEncoding && (reason == .moving || reason == .noMotionReport || reason == .warningActive) }
        public var rowTappable: Bool { available || parkedOnly || switchedOff }
        public var parkedOnly: Bool { blockedByRide && !switchedOff }
        /// The words a settings row shows for its refusal, or nil when it has nothing to say.
        public var rowRefusal: String? {
            if available || parkedOnly || reason == .busy || reason == .fieldAbsent || reason == .notConnected || reason == .statusStale { return nil }
            return reasonText
        }
        /// Offered values (empty for a slider: use variant.min/max/step).
        public var values: [Int] { choices }
        public var labels: [String] { choices.map { label($0) } }
        public func label(_ v: Int) -> String { variant?.label(v) ?? String(v) }
        /// Java's offValue: an offered choice labelled Off, else one the variant shows without offering (group S's energy
        /// recovery Off after a kept try, version 22), so Clean's circle reads it as off; nil where neither has one.
        public var offValue: Int? {
            let isOff = { (v: Int) in self.label(v) == "Off" }
            return choices.first(where: isOff) ?? variant?.shown.first(where: isOff)
        }
        /// Another model's variant label (never the UT5 MAX catalogue's), else nil; speeds keep the rider's units.
        public func oemLabel(_ v: Int) -> String? {
            guard let variant, variant.decode != .ut5Feature else { return nil }
            let unit = ScooterCommands.feature(feature)?.unit ?? variant.unit
            return unit == "km/h" ? nil : variant.label(v)
        }
        public func allows(_ v: Int) -> Bool {
            guard let variant, variant.allows(v) else { return false }
            if !variant.dynamicChoices { return true }
            return choices.contains(v)
        }
        public var reasonText: String { switchedOff ? ControlsText.reasonScooterOff : CapabilityResolver.text(reason) }
        /// variant.read(status) or nil.
        public var current: Int? { variant?.read(status) }
        public var description: String { "\(feature):\(support.rawValue)/\(reason.rawValue)\(variant.map { "/" + $0.id } ?? "")" }
    }

    /// The first failing condition sets the reason; the support level always comes from the registry.
    public static func decide(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let status = s ?? .empty
        let r = ModelRegistry.resolve(d)
        let rule = ModelRegistry.rule(feature, d, r, status)
        // 1-2. Registry and model conditions. Regional official UI policy refuses only Top speed (registry 17).
        if rule.support != .knownEncoding || rule.reason != .none { return Decision(feature, r.layer, rule, rule.reason, status, nil) }
        let v = rule.variant!
        guard let rt, rt.ready else { return Decision(feature, r.layer, rule, .notConnected, status, v.choices(status)) }
        // Simulation: ready, not busy, and the variant domain. It never builds frames.
        if rt.simulation {
            let values = v.dynamicChoices && status.accepted ? v.choices(status) : v.values
            let simulated: Reason = rt.busy ? .busy : off(feature, rt) ? offReason : .none
            return Decision(feature, r.layer, rule, simulated, status, values, offRefused(feature, simulated, rt))
        }
        // 3. Runtime.
        var reason = Reason.none
        var choices: [Int]?
        if rt.discovery { reason = .discoveryActive }
        else if rt.test { reason = .testActive }
        else if rt.busy { reason = .busy }
        else if !status.fresh(rt.nowMs, statusMaxAgeMs) { reason = .statusStale }
        else {
            let current = v.readable ? v.read(status) : nil
            if v.readable && current == nil { reason = .fieldAbsent }
            // The UT5 MAX keeps its rule: only Lab rows refuse an out-of-domain readback, so the owner can set a valid value.
            else if let current, !v.allows(current), !v.shows(current), r.layer != .ut5Max || v.lab { reason = .valueUnknown }
            else {
                choices = v.choices(status)
                if v.dynamicChoices && choices!.isEmpty { reason = .noChoices }
            }
        }
        // 4. A switched-off scooter, then the preconditions.
        if reason == .none && off(feature, rt) { reason = offReason }
        if reason == .none { reason = preconditions(waived(feature, rt) ? withoutMotion(rule.preconditions) : rule.preconditions, status, rt) }
        return Decision(feature, r.layer, rule, reason, status, choices ?? v.choices(status), offRefused(feature, reason, rt))
    }

    /// The value-specific final check. Unlock (lock 0) follows the recovery contract instead of decide().
    public static func admit(_ feature: String, _ value: Int, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let status = s ?? .empty
        if feature == "lock" && value == 0, let rt, !rt.simulation {
            // Recovery: an owner can always unlock offline. Supported layer, ready, the lock field in a fresh status, no
            // pending change. No motion, warning or switched-off checks: nothing else may close this path.
            let r = ModelRegistry.resolve(d), rule = ModelRegistry.rule(feature, d, r, status)
            let reason: Reason = rule.support != .knownEncoding || rule.reason != .none ? rule.reason
                : !rt.ready ? .notConnected : rt.busy ? .busy : !status.fresh(rt.nowMs, statusMaxAgeMs) ? .statusStale
                : rule.variant!.read(status) == nil ? .fieldAbsent : .none
            let recovery = rule.variant == nil ? rule
                : ModelRegistry.Rule(rule.support, rule.reason, rule.evidence, rule.oemNote, [.freshStatus], rule.variant)
            return Decision(feature, r.layer, recovery, reason, status, rule.variant?.values)
        }
        let decision = decide(feature, d, status, rt)
        if !decision.available { return decision }
        var reason = Reason.none
        if !decision.allows(value) { reason = .modelExcluded } // outside this model's offered domain
        else if let rt, !rt.simulation, feature == "proximity_key", value == 1 {
            if !rt.bonded { reason = .needsBond } else if !rt.pinEnabledFresh { reason = .needsPin }
        }
        if reason == .none { return decision }
        let rule = ModelRegistry.Rule(decision.support, .none, decision.evidence, decision.oemNote, decision.preconditions, decision.variant)
        return Decision(feature, decision.layer, rule, reason, status, decision.choices)
    }

    /// Whether a guided test of this control may run (and write) now, by the guided-test rule.
    public static func decideTest(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let status = s ?? .empty
        let r = ModelRegistry.resolve(d)
        let rule = ModelRegistry.testRule(feature, d, r, status)
        if rule.support != .knownEncoding || rule.reason != .none { return Decision(feature, r.layer, rule, rule.reason, status, nil) }
        let v = rule.variant!
        var reason = Reason.none
        var choices: [Int]?
        if rt == nil || !rt!.ready { reason = .notConnected }
        else if rt!.simulation { reason = .needsRealScooter }
        else if rt!.discovery { reason = .discoveryActive }
        else if rt!.test && feature != rt!.testFeature { reason = .testActive }
        else if rt!.busy { reason = .busy }
        else if rt!.recording { reason = .recording }
        else if !status.fresh(rt!.nowMs, statusMaxAgeMs) { reason = .statusStale }
        else {
            if let current = v.read(status) {
                if !v.allows(current) { reason = .valueUnknown }
                else { choices = v.choices(status); if choices!.isEmpty { reason = .noChoices } }
            } else { reason = .fieldAbsent }
        }
        if reason == .none && off(feature, rt) { reason = offReason }
        if reason == .none {
            reason = preconditions(rule.preconditions.subtracting([.stationary, .motionReport]), status, rt!)
        }
        if reason == .none && !rt!.stationary { reason = rt!.motionSeen ? .moving : rt!.parkedConfirmed ? .none : .parkedUnconfirmed }
        return Decision(feature, r.layer, rule, reason, status, choices ?? v.choices(status), offRefused(feature, reason, rt))
    }
    public static func admitTest(_ feature: String, _ value: Int, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let decision = decideTest(feature, d, s, rt)
        if !decision.available || decision.allows(value) { return decision }
        return withReason(decision, .modelExcluded)
    }

    /// Whether a control may be tried from Experimental controls now: only a Lab variant qualifies.
    public static func decideExperimental(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let status = s ?? .empty
        let r = ModelRegistry.resolve(d)
        let rule = ModelRegistry.experimentalRule(feature, d, r, status)
        if rule.support != .knownEncoding || rule.reason != .none { return Decision(feature, r.layer, rule, rule.reason, status, nil) }
        guard let v = rule.variant, v.lab else {
            return Decision(feature, r.layer, ModelRegistry.Rule(.incompatible, .modelExcluded, .none, "", [], nil), .modelExcluded, status, nil)
        }
        return tryNow(feature, r, rule, status, rt)
    }
    /// Whether a Help verify control may be tried now, under the experimental conditions.
    public static func decideVerify(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let status = s ?? .empty
        let r = ModelRegistry.resolve(d)
        let rule = ModelRegistry.verifyRule(feature, d, r, status)
        if rule.support != .knownEncoding || rule.reason != .none { return Decision(feature, r.layer, rule, rule.reason, status, nil) }
        return tryNow(feature, r, rule, status, rt)
    }
    /// A try of either group: the experimental decision where it has a Lab rule, else Help verify's.
    public static func decideTry(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let experimental = decideExperimental(feature, d, s, rt)
        if experimental.experimental { return experimental }
        let verify = decideVerify(feature, d, s, rt)
        return verify.support == .knownEncoding ? verify : experimental
    }
    public static func admitTry(_ feature: String, _ value: Int, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let decision = decideTry(feature, d, s, rt)
        if !decision.available || decision.allows(value) { return decision }
        return withReason(decision, .modelExcluded)
    }
    /// Never tried from the iPhone, on any model or layer: top speed (Android never offers it as a try either; the
    /// iPhone pins that).
    public static let neverTriedOnPhone: Set<String> = ["maximum_speed"]
    /// Tried only where Android's UT5 MAX branch offers them (ModelRegistry.experimentalRule: the catalogue's Lab copies,
    /// owner's decision December 4, 2026): the drive-mode limit and overspeed control. Every other layer refuses them,
    /// as Android's NEVER_EXPERIMENTAL does; the iPhone refuses them there too, whatever a rule says.
    public static let ut5MaxOnlyTries: Set<String> = ["drive_speed_limit", "overspeed_control"]
    /// Whether the iPhone refuses this control as a try on this model (decidePhoneTry, admitPhoneTry, ControlWriter).
    public static func refusedOnPhone(_ feature: String, _ d: DeviceDescriptor?) -> Bool {
        neverTriedOnPhone.contains(feature) || ut5MaxOnlyTries.contains(feature) && ModelRegistry.resolve(d).layer != .ut5Max
    }
    /// A try decision on the iPhone: Android's decideTry, refused where the iPhone refuses the control (refusedOnPhone).
    /// The decisions above stay Android's (the parity cases pin them).
    public static func decidePhoneTry(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        refusedOnPhone(feature, d) ? neverTried(feature, d, s) : decideTry(feature, d, s, rt)
    }
    /// A try of one value on the iPhone: Android's admitTry, refused where the iPhone refuses the control.
    public static func admitPhoneTry(_ feature: String, _ value: Int, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        refusedOnPhone(feature, d) ? neverTried(feature, d, s) : admitTry(feature, value, d, s, rt)
    }
    private static func neverTried(_ feature: String, _ d: DeviceDescriptor?, _ s: StatusFields?) -> Decision {
        Decision(feature, ModelRegistry.resolve(d).layer, ModelRegistry.Rule(.incompatible, .modelExcluded, .none, "", [], nil), .modelExcluded,
                 s ?? .empty, nil)
    }
    public static func admitExperimental(_ feature: String, _ value: Int, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let decision = decideExperimental(feature, d, s, rt)
        if !decision.available || decision.allows(value) { return decision }
        return withReason(decision, .modelExcluded)
    }
    private static func tryNow(_ feature: String, _ r: ModelRegistry.Resolution, _ rule: ModelRegistry.Rule, _ status: StatusFields,
                               _ rt: Runtime?) -> Decision {
        let v = rule.variant!
        guard let rt, rt.ready else { return Decision(feature, r.layer, rule, .notConnected, status, v.choices(status)) }
        if rt.simulation {
            let values = v.dynamicChoices && status.accepted ? v.choices(status) : v.values
            let simulated: Reason = rt.busy ? .busy : rt.recording ? .recording : off(feature, rt) ? offReason : .none
            return Decision(feature, r.layer, rule, simulated, status, values, offRefused(feature, simulated, rt))
        }
        var reason = Reason.none
        var choices: [Int]?
        if rt.discovery { reason = .discoveryActive }
        else if rt.test && !(rt.testTry && feature == rt.testFeature) { reason = .testActive }
        else if rt.busy { reason = .busy }
        else if rt.recording { reason = .recording }
        else if !status.fresh(rt.nowMs, statusMaxAgeMs) { reason = .statusStale }
        else {
            let current = v.readable ? v.read(status) : nil
            if let current {
                if !v.allows(current) && !v.shows(current) { reason = .valueUnknown }
                else { choices = v.choices(status); if v.dynamicChoices && choices!.isEmpty { reason = .noChoices } }
            } else { reason = .fieldAbsent }
        }
        if reason == .none && off(feature, rt) { reason = offReason }
        if reason == .none { reason = preconditions(rule.preconditions, status, rt) }
        return Decision(feature, r.layer, rule, reason, status, choices ?? v.choices(status), offRefused(feature, reason, rt))
    }

    /// Release this scooter's own rule (no registry row): a supported layer, connected to a real scooter, nothing else
    /// running or recording, a fresh status, not switched off, then parked (a motion report showing no motion) and the
    /// owner. Java's CapabilityResolver.decideRelease, in its order.
    public static func decideRelease(_ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> Decision {
        let status = s ?? .empty
        let r = ModelRegistry.resolve(d)
        let p: Set<Precondition> = [.freshStatus, .stationary, .motionReport, .owner]
        let refused: Reason = r.layer == .unsupportedProduct ? .productUnsupported : r.layer == .unsupportedTransport ? .transportUnsupported : .none
        let support: Support = refused == .none ? .knownEncoding : .incompatible
        let evidence: Evidence = refused == .none ? .oemMapped : .none
        let rule = ModelRegistry.Rule(support, refused, evidence, "", p, nil)
        let key = OwnerRelease.KEY
        let reason: Reason
        if refused != .none { reason = refused }
        else if rt == nil || !rt!.ready { reason = .notConnected }
        else if rt!.simulation { reason = .needsRealScooter }
        else if rt!.discovery { reason = .discoveryActive }
        else if rt!.test { reason = .testActive }
        else if rt!.busy { reason = .busy }
        else if rt!.recording { reason = .recording }
        else if !status.fresh(rt!.nowMs, statusMaxAgeMs) { reason = .statusStale }
        else if off(key, rt) { reason = offReason }
        else { reason = preconditions(p, status, rt!) }
        return Decision(key, r.layer, rule, reason, status, nil, offRefused(key, reason, rt))
    }

    /// The same decision with another reason (MutationGate's request-level rules).
    static func withReason(_ d: Decision, _ reason: Reason) -> Decision {
        let rule = ModelRegistry.Rule(d.support, .none, d.evidence, d.oemNote, d.preconditions, d.variant)
        return Decision(d.feature, d.layer, rule, reason, d.status, d.choices, d.switchedOff && reason == d.reason)
    }

    /// Catalogue order, then the other models' controls this model maps (KNOWN_ENCODING), then "clock_sync".
    public static func all(_ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: Runtime?) -> [Decision] {
        var out = ScooterCommands.catalog().map { decide($0.key, d, s, rt) }
        for f in ScooterCommands.oemOnly() {
            let decision = decide(f.key, d, s, rt)
            if decision.support == .knownEncoding { out.append(decision) }
        }
        out.append(decide("clock_sync", d, s, rt))
        return out
    }

    private static func off(_ feature: String, _ rt: Runtime?) -> Bool { rt?.scooterOff == true && !ScooterPowerState.usableWhileOff(feature) }
    private static func offRefused(_ feature: String, _ reason: Reason, _ rt: Runtime?) -> Bool {
        reason == offReason && off(feature, rt) && !(rt?.offWordsSuspended ?? false)
    }
    private static func waived(_ feature: String, _ rt: Runtime?) -> Bool { rt?.scooterOff == true && ScooterPowerState.parkedWaivedWhileOff(feature) }
    private static func withoutMotion(_ p: Set<Precondition>) -> Set<Precondition> { p.subtracting([.stationary, .motionReport]) }

    private static func preconditions(_ p: Set<Precondition>, _ s: StatusFields, _ rt: Runtime) -> Reason {
        if p.contains(.owner) && !rt.owner { return .ownerOnly }
        if p.contains(.stationary) && !rt.stationary { return rt.motionSeen ? .moving : .noMotionReport }
        if p.contains(.noWarning) && rt.warningActive { return .warningActive }
        if p.contains(.unlocked) { if s.u8(2) != 0 { return .locked } }
        return .none
    }

    /// Short words for a reason ("" for NONE).
    public static func text(_ reason: Reason) -> String {
        switch reason {
        case .none: return ""
        case .notConnected: return ControlsText.reasonNotConnected
        case .statusStale: return ControlsText.reasonStatusStale
        case .fieldAbsent: return ControlsText.reasonFieldAbsent
        case .valueUnknown: return ControlsText.reasonValueUnknown
        case .noChoices: return ControlsText.reasonNoChoices
        case .busy: return ControlsText.reasonBusy
        case .moving: return ControlsText.reasonMoving
        case .noMotionReport: return ControlsText.reasonNoMotionReport
        case .warningActive: return ControlsText.reasonWarningActive
        case .locked: return ControlsText.reasonLocked
        case .ownerOnly: return ControlsText.reasonOwnerOnly
        case .needsBond: return ControlsText.reasonNeedsBond
        case .needsPin: return ControlsText.reasonNeedsPin
        case .firmwareUnknown: return ControlsText.reasonFirmwareUnknown
        case .firmwareOld: return ControlsText.reasonFirmwareOld
        case .fullPidNeeded, .modelNotIdentified: return ControlsText.reasonIdentifyModel
        case .identityConflict: return ControlsText.reasonIdentityConflict
        case .modelNotMapped: return ControlsText.reasonModelNotMapped
        case .modelExcluded: return ControlsText.reasonModelExcluded
        case .regionRule: return ControlsText.reasonRegionRule
        case .productUnsupported, .transportUnsupported: return ControlsText.reasonUnsupported
        case .discoveryActive: return ControlsText.reasonDiscoveryActive
        case .testActive: return ControlsText.reasonTestActive
        case .notTestable: return ControlsText.reasonNotTestable
        case .recording: return ControlsText.reasonRecording
        case .needsRealScooter: return ControlsText.reasonNeedsRealScooter
        case .parkedUnconfirmed: return ControlsText.reasonParkedUnconfirmed
        case .noTest: return ControlsText.reasonNoTest
        }
    }
}
