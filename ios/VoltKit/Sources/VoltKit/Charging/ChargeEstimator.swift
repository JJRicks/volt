// One scooter's charging estimate, fed one battery frame at a time: the order Android's ScooterService runs the charge
// observers (updateChargerDetection) and composes the estimate (computedChargingEstimate, shownChargingEstimate),
// without its storage, settings, recordings or notifications. The app supplies the charger setting, the model's
// products and any learned curves and usable capacity; tests/ParityExportCharging.java drives the same sequence in Java
// for the golden traces.
import Foundation

public final class ChargeEstimator {
    /// One battery frame as the scooter reported it. Each reading is nil when missing or stale (the caller owns
    /// freshness, as Android's TelemetryHistory does). volts, amps and soc are paired when they share frameMs.
    public struct Frame: Sendable {
        public var nowMs: Int64
        /// The charging state (1 charging, 0 not), its own reading.
        public var chargingState: Double?
        public var soc, volts, amps: Double?
        /// The paired battery frame's time (voltage and current share it); 0 when they are not paired. The percent need
        /// not be live for it (Android's computedChargingEstimate); the observers pair it too (updateChargerDetection).
        public var frameMs: Int64
        public var temperatureC: Double?
        public var ratedAh: Double?
        /// The scooter's own charge limit (percent), nil when unknown or the model has none.
        public var limit: Double?
        /// The link is up (Android's ble.linked()); a lost link is noted by detection and progress.
        public var linked: Bool

        public init(nowMs: Int64, chargingState: Double?, soc: Double?, volts: Double?, amps: Double?, frameMs: Int64,
                    temperatureC: Double? = nil, ratedAh: Double?, limit: Double?, linked: Bool = true) {
            self.nowMs = nowMs; self.chargingState = chargingState; self.soc = soc; self.volts = volts; self.amps = amps
            self.frameMs = frameMs; self.temperatureC = temperatureC; self.ratedAh = ratedAh; self.limit = limit; self.linked = linked
        }
    }

    /// What the app knows about this scooter and its owner's choices.
    public struct Setup {
        public var profile: String
        /// The transport's serial, part of the reference gate's scope.
        public var serial: String
        /// ModelRegistry.chargeReferenceProduct (2538 for the UT5 MAX, else -1).
        public var referenceProduct: Int
        /// ModelRegistry.chargeFinishProduct (2538, FinishAllowance.GT3_MAX, else 0).
        public var finishProduct: Int
        /// The charger setting: nil is Automatic (detection, then the learned match).
        public var chosenCharger: ChargeSessionStore.Charger?
        public var stockCurve, fastCurve: ChargeSessionStore.Curve?
        /// This scooter's learned usable capacity; one tagged with another profile is ignored (usableCapacity).
        public var usable: UsableCapacity.Learned?
        /// The running recording's label while it is this scooter's and counts as a charger (ScooterService.chargerBasis
        /// RECORDING: a manual recording's confirmed charger, an automatic one's chosen, setting or detected label; never a
        /// guess). It comes before the setting.
        public var recording: Recording?

        /// A running recording's charger and how it was labelled (nil source: chosen by hand when it started).
        public struct Recording: Equatable, Sendable {
            public let charger: ChargeSessionStore.Charger
            public let source: ChargeSessionStore.LabelSource?
            public init(charger: ChargeSessionStore.Charger, source: ChargeSessionStore.LabelSource?) {
                self.charger = charger; self.source = source
            }
        }

        public init(profile: String, serial: String, referenceProduct: Int, finishProduct: Int, chosenCharger: ChargeSessionStore.Charger? = nil,
                    stockCurve: ChargeSessionStore.Curve? = nil, fastCurve: ChargeSessionStore.Curve? = nil, usable: UsableCapacity.Learned? = nil) {
            self.profile = profile; self.serial = serial; self.referenceProduct = referenceProduct; self.finishProduct = finishProduct
            self.chosenCharger = chosenCharger; self.stockCurve = stockCurve; self.fastCurve = fastCurve; self.usable = usable
        }
    }

    /// Changing scooters starts every observer afresh (Android's resetChargeEstimateContext); changing the charger setting
    /// resets the reference gate (Android's settings listener on charge_charger_), as both do there.
    public var setup: Setup {
        didSet {
            if setup.profile != oldValue.profile || setup.serial != oldValue.serial { resetAll() }
            else if setup.chosenCharger != oldValue.chosenCharger { gate.reset() }
        }
    }
    let detection = ChargerDetection(), learned = LearnedChargerMatch(), progress = ChargeProgressTracker()
    let current = ChargeCurrentAverage(), taper = FastChargeTaper(), slowdown = ChargeSlowdown(), hold = ChargeEstimateHold()
    let gate = ChargeReferenceGate()

    public init(setup: Setup) { self.setup = setup }

    /// The charger in effect (Android's effectiveChargeCharger, chargerBasis' order): a running recording's label that
    /// counts as a charger, else the setting, else detection, else the learned match.
    public func charger(_ nowMs: Int64) -> ChargeSessionStore.Charger? {
        if let recording = recordingBasis { return recording.charger }
        if let chosen = setup.chosenCharger { return chosen }
        return detection.selected(setup.profile, nowMs) ?? learned.selected(setup.profile, nowMs)
    }

    /// Why a family drives the estimates (ScooterService.ChargerBasis), in precedence order.
    public enum Basis: Sendable { case recording, manual, detected, unknown }
    public func basis(_ nowMs: Int64) -> Basis {
        if recordingBasis != nil { return .recording }
        if setup.chosenCharger != nil { return .manual }
        let detected = detection.selected(setup.profile, nowMs) ?? learned.selected(setup.profile, nowMs)
        return detected != nil ? .detected : .unknown
    }

    /// chargerBasis RECORDING: the recording's label when it counts as a charger (ChargeAutoRecordPolicy.countsAsCharger).
    var recordingBasis: Setup.Recording? {
        guard let recording = setup.recording, ChargeAutoRecordPolicy.countsAsCharger(recording.source) else { return nil }
        return recording
    }

    /// The charger the plug-in hold takes (ScooterService.holdCharger) and whether it is an explicit choice (holdChosen).
    func holdCharger(_ nowMs: Int64) -> (charger: ChargeSessionStore.Charger?, chosen: Bool) {
        let basis = recordingBasis
        let source: ChargeSessionStore.LabelSource? = basis?.source
        let charger = ChargeEstimateHold.inEffect(charger(nowMs), source, labelDetectedCharger(nowMs, setting: setup.chosenCharger))
        // chargerChosen: the basis is the setting or the recording (a recording that counts is MANUAL-like).
        let chosen = ChargeEstimateHold.chosen(basis != nil || setup.chosenCharger != nil, source)
        return (charger, chosen)
    }

    /// ChargerDetection's family alone (ScooterService.physicalDetectedCharger: a recording's audit), or nil.
    public func detectedCharger(_ nowMs: Int64) -> ChargeSessionStore.Charger? { detection.selected(setup.profile, nowMs) }
    /// The label detection gives an automatic recording (ScooterService.labelDetectedCharger): detection, else the learned
    /// match, with the setting's rule (ChargeAutoRecordPolicy.detectedLabel).
    /// `setting` is the owner's saved Charger for estimates (nil: Automatic).
    public func labelDetectedCharger(_ nowMs: Int64, setting: ChargeSessionStore.Charger?) -> ChargeSessionStore.Charger? {
        ChargeAutoRecordPolicy.detectedLabel(setting, detection.selected(setup.profile, nowMs), learned.selected(setup.profile, nowMs))
    }
    /// A recording started, relabelled or filed (ScooterService's chargeReferenceGate.reset()).
    public func resetReference() { gate.reset() }

    /// This scooter's learned usable capacity, or nil: one learned from another scooter's recordings is never used
    /// (Android looks it up by the active profile).
    public var usableCapacity: UsableCapacity.Learned? {
        guard let usable = setup.usable, usable.profile == setup.profile else { return nil }
        return usable
    }

    /// Whether this charge is slowed now, and why (ChargeSlowdown, Android's chargeSlowdown()): the charging pill's state.
    /// This charge's progress (the measuring window's: whether Volt saw it begin, or inferred its age).
    public func chargeProgress(_ nowMs: Int64) -> ChargeProgressTracker.Progress? { progress.progress(setup.profile, nowMs) }
    public func slowdownState(_ nowMs: Int64) -> ChargeSlowdown.State { slowdown.state(setup.profile, nowMs) }

    /// Every observer afresh: another scooter (Android's resetChargeEstimateContext).
    public func resetAll() {
        gate.reset(); detection.reset(); learned.reset(); progress.reset(); current.reset(); taper.reset(); slowdown.reset(); hold.reset()
    }

    /// This scooter's learned curve for a family, or nil: a curve that belongs to another scooter is never used
    /// (Android looks curves up by the active profile and charger).
    public func curve(_ charger: ChargeSessionStore.Charger?) -> ChargeSessionStore.Curve? {
        guard let charger else { return nil }
        let curve = charger == .stock ? setup.stockCurve : setup.fastCurve
        guard let curve, curve.profile == setup.profile, curve.charger == charger else { return nil }
        return curve
    }

    /// One frame through every charge observer (updateChargerDetection's order), then, as Android's changed() does after
    /// them, the reference gate is reset whenever the reference can't be kept (a lost link, stale or unpaired readings,
    /// not charging), whether or not an estimate is asked for. A stale charging state observes nothing else.
    public func observe(_ f: Frame) {
        defer { if !canRetainReference(f) { gate.reset() } }
        let profile = setup.profile, now = f.nowMs
        if !f.linked { detection.disconnected(); learned.disconnected(); progress.linkLost(); return }
        guard let state = f.chargingState, state.isFinite else { return }
        let charging = state == 1
        let paired = f.soc != nil && f.volts != nil && f.amps != nil && f.frameMs > 0
        let soc = paired ? f.soc : nil, volts = paired ? f.volts : nil, amps = paired ? f.amps : nil, mono: Int64 = paired ? f.frameMs : 0
        detection.observe(profile, setup.referenceProduct, charging, soc, volts, amps, mono, now)
        learned.observe(profile, charging, soc, volts, amps, mono, now, curve(.stock), curve(.highSpeed))
        progress.observe(profile, charging, soc, amps, mono, now)
        current.observe(profile, charging, amps, mono)
        taper.observe(profile, charging, volts, amps, now)
        slowdown.observe(profile, setup.referenceProduct, f.ratedAh, charger(now), charging, soc, volts, amps, f.temperatureC, f.limit, mono)
        let held = holdCharger(now)
        hold.observe(profile, setup.referenceProduct, charging, held.charger, held.chosen, volts, amps, mono, now)
    }

    /// The estimator's own result for this frame (what a recording saves) and the one every screen shows (held at plug-in).
    public func estimate(_ f: Frame, target: Double? = nil, useTarget: Bool = false) -> (computed: ChargingEstimate.Result?, shown: ChargingEstimate.Result?) {
        let computed = computedEstimate(f, useTarget ? target : f.limit)
        return (computed, hold.holding(setup.profile, f.nowMs) ? ChargingEstimate.estimating(computed) : computed)
    }

    func computedEstimate(_ f: Frame, _ limit: Double?) -> ChargingEstimate.Result? {
        typealias V = ChargingEstimate.Value
        let now = f.nowMs
        let stamp = f.frameMs
        let soc = V(f.soc, f.soc != nil, stamp), rated = V(f.ratedAh, f.ratedAh != nil, stamp)
        let state = V(f.chargingState, f.chargingState != nil, stamp)
        let volts = V(f.volts, f.volts != nil, stamp), rawAmps = V(f.amps, f.amps != nil, stamp)
        let amps = current.steady(setup.profile, rawAmps, now)
        let baseline = ChargingEstimate.calculate(state, volts, amps, soc, rated, V(limit, limit != nil, stamp))
        let charger = self.charger(now)
        let curve = self.curve(charger)
        let shown: ChargingEstimate.Result?
        if !canRetainReference(f) {
            gate.reset()
            shown = ChargingEstimate.forScooter(baseline, soc, rated, setup.referenceProduct, charger, curve)
        } else {
            shown = ChargingEstimate.forScooter(baseline, soc, rated, setup.referenceProduct, charger, curve, gate,
                                                setup.profile + ":" + setup.serial, rawAmps.observedMs, now, progress.progress(setup.profile, now),
                                                taper.tracking(setup.profile) ? taper : nil, slowdown.state(setup.profile, now))
        }
        let usable = ChargingEstimate.withUsableCapacity(shown, baseline, soc, rated, usableCapacity)
        return ChargingEstimate.withFinishAllowance(usable, baseline, soc, rated, setup.finishProduct, charger, progress.progress(setup.profile, now))
    }

    /// Android's canRetainStockReference: linked, the five readings fresh, charging, voltage and current one frame.
    func canRetainReference(_ f: Frame) -> Bool {
        f.linked && f.chargingState == 1 && f.soc != nil && f.volts != nil && f.amps != nil && f.ratedAh != nil && f.frameMs > 0
    }
}
