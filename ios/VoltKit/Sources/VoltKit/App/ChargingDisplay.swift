// What the dashboard's charging view shows while a scooter charges, as Android's Home does (DashboardScreen's charging
// hero: ChargingHero.refresh, ChargeTimeTile.update, showChargeTime, chargeTimeLabels, duration; ChargingPillStatus).
// Pure logic, kept out of the UI so it can be tested: the view draws what this says. Shown only while the estimate
// says charging, which needs a fresh charging_state of 1 (ChargingEstimate.calculate); never otherwise.
//
// The frames come from a session's readings (ChargeFrames), the estimate from ChargeEstimator.

import Foundation

/// The charging pill's five states (ChargingPillStatus.Kind).
public enum ChargingPillKind: String, Sendable {
    case charging, limit, hot, cold, slowed

    /// Charging is slowed (one of the three slowed states).
    public var slowed: Bool { self == .hot || self == .cold || self == .slowed }

    /// ChargingPillStatus.kind: slowed (with its cause) wins over the limit.
    public static func of(hasLimit: Bool, slowed: Bool, cause: ChargeSlowdown.Cause?) -> ChargingPillKind {
        if slowed { return cause == .hot ? .hot : cause == .cold ? .cold : .slowed }
        return hasLimit ? .limit : .charging
    }

    /// ChargingPillStatus.degrees: the battery temperature in whole degrees, never a negative zero.
    public static func degrees(_ celsius: Double, fahrenheit: Bool) -> Int64 {
        let rounded = chRound(fahrenheit ? celsius * 1.8 + 32 : celsius)
        return rounded == 0 ? 0 : rounded
    }

    /// ChargingPillStatus.rungs: the words, longest first. normal is the normal states' one text.
    public func rungs(batteryTempC: Double?, fahrenheit: Bool = false, normal: String) -> [String] {
        if !slowed { return [normal] }
        if self == .slowed { return [ChargingText.slowed, ChargingText.slowedShort] }
        let hot = self == .hot
        guard let t = batteryTempC, t.isFinite else {
            return hot ? [ChargingText.hot, ChargingText.hotShort, ChargingText.hotCompact]
                : [ChargingText.cold, ChargingText.coldShort, ChargingText.coldCompact]
        }
        let d = String(Self.degrees(t, fahrenheit: fahrenheit))
        return hot ? [ChargingText.slowedHot(d), ChargingText.slowedHotShort(d), ChargingText.slowedHotCompact(d)]
            : [ChargingText.slowedCold(d), ChargingText.slowedColdShort(d), ChargingText.slowedColdCompact(d)]
    }
}

/// One time reading of the charging time tile (Android's ChargeTimeTile face).
public struct ChargeTimeReading: Equatable, Sendable {
    /// The name, full, short and compact (DashboardCaption's ladder): "Time to 80%", "To 80%".
    public let labels: [String]
    /// The value: "≈ 1h 20m", "At target", or a short state ("Estimating time left").
    public let value: String
    /// The value's narrow ladder, full first ("≈1h 20m"; "Estimating").
    public let valueRungs: [String]
    /// A state, not a time: drawn muted.
    public let muted: Bool
    /// Low current keeps the dash, with this chip beside it.
    public let tag: String?
    /// The minutes behind the value (nil for a state).
    public let minutes: Double?
    /// The estimate's status sentence for this time (spoken after it, and its tooltip on Android), if any.
    public let status: String?
}

public struct ChargingDisplay: Equatable, Sendable {
    /// The battery percent the hero shows (0-100), nil when not reported.
    public let level: Double?
    /// The scooter's own limit below 100 (the bar's marker), else nil.
    public let limit: Double?
    public let pill: ChargingPillKind
    /// The pill's words, longest first.
    public let pillRungs: [String]
    /// "104 W", or nil for the dash (muted).
    public let watts: String?
    /// The time tile's readings: [LIMIT, FULL] when two, else [FULL] alone.
    public let readings: [ChargeTimeReading]
    /// The charging power in watts (the estimate's inputWatts), nil while unknown: the charging picture's pulses follow it.
    public var inputWatts: Double? = nil

    public var two: Bool { readings.count == 2 }

    /// The charging view for this estimate, or nil when it isn't charging (nothing is shown then).
    /// - Parameters:
    ///   - estimate: the shown estimate (ChargeEstimator.estimate(_:).shown).
    ///   - alert: the estimate to a charge alert's level, when one counts down (none on iPhone yet).
    ///   - level: the battery percent shown above the tile, nil when unknown.
    ///   - noChargeLimit: ModelRegistry.noChargeLimit for this model (its cutoff is 100%).
    ///   - alertsOffered: the model is offered charge alerts (it has no native limit).
    ///   - slowdown: ChargeSlowdown's state for this charge.
    public static func make(_ estimate: ChargingEstimate.Result?, alert: ChargingEstimate.Result? = nil, level: Double?,
                            noChargeLimit: Bool, alertsOffered: Bool, slowdown: ChargeSlowdown.State = .NONE,
                            fahrenheit: Bool = false) -> ChargingDisplay? {
        guard let estimate, estimate.charging else { return nil }
        let level = level.flatMap { $0.isFinite ? chMax(0, chMin(100, $0)) : nil }
        let hasLimit = estimate.targetPercent.map { $0 < 100 } ?? false
        let normal = hasLimit ? ChargingText.chargingLimit(Fmt.decimal(.us, estimate.targetPercent!, 0)) : ChargingText.charging
        let kind = ChargingPillKind.of(hasLimit: hasLimit, slowed: slowdown.slowed, cause: slowdown.cause)
        let watts = estimate.inputWatts.map { ChargingText.watts(Fmt.decimal(.us, $0, 0)) }

        // ChargeTimeTile.update.
        let source = ChargeTimeReadings.limitSource(estimate.targetPercent, alertsOffered, alert != nil)
        let scooterLimit = source == ChargeTimeReadings.SCOOTER_LIMIT
        let fullLabels = ChargeTimeReadings.two(source) ? labels(100, noChargeLimit: noChargeLimit, plainHundred: true)
            : labels(ChargeTimeReadings.oneReadingTarget(estimate.targetPercent, source), noChargeLimit: noChargeLimit)
        // The 100% face speaks its own status; beside the scooter's limit, the uncapped time's (statusBesideLimit). The
        // alert face speaks none, as Android's alert tile did.
        let full = reading(fullLabels, estimate,
                           scooterLimit ? ChargingEstimate.minutesToFullBesideLimit(estimate, level) : estimate.remainingMinutesToFull,
                           scooterLimit ? ChargingEstimate.statusBesideLimit(estimate, level)
                               : noChargeLimit ? ChargingEstimate.knownFullCutoff(estimate.status) : estimate.status)
        var readings = [full]
        if scooterLimit {
            readings.insert(reading(labels(estimate.targetPercent, noChargeLimit: noChargeLimit), estimate, estimate.remainingMinutesToLimit,
                                    estimate.status), at: 0)
        } else if let alert {
            readings.insert(reading(labels(alert.targetPercent, noChargeLimit: noChargeLimit), estimate,
                                    ChargingEstimate.minutesToAlert(alert, estimate), nil), at: 0)
        }
        return ChargingDisplay(level: level, limit: hasLimit ? estimate.targetPercent : nil, pill: kind,
                               pillRungs: kind.rungs(batteryTempC: slowdown.batteryTempC, fahrenheit: fahrenheit, normal: normal), watts: watts,
                               readings: readings, inputWatts: estimate.inputWatts)
    }

    /// The reading shown at rest: index into readings (ChargeTimeReadings.shown with the owner's saved choice).
    public func shownIndex(preferred: Int) -> Int {
        two ? (ChargeTimeReadings.shown(true, preferred) == ChargeTimeReadings.LIMIT ? 0 : 1) : 0
    }

    /// DashboardScreen.chargeTimeLabels (not the widget's): full, short, compact.
    static func labels(_ target: Double?, noChargeLimit: Bool, plainHundred: Bool = false) -> [String] {
        let target = ChargeTimeReadings.namedTarget(target, noChargeLimit)
        if let target, target < 100 || plainHundred {
            let name = ChargingText.timeTo(ChargingText.percent(Fmt.decimal(.us, target, 0)))
            return [name, name, ChargingText.timeToCompact(ChargingText.percent(Fmt.decimal(.us, target, 0)))]
        }
        if target == nil { return [ChargingText.timeUncapped, ChargingText.timeUncappedShort, ChargingText.timeUncappedCompact] }
        return [ChargingText.timeFull, ChargingText.timeFullShort, ChargingText.timeFullCompact]
    }

    /// DashboardScreen.showChargeTime for a tile with a tag slot.
    static func reading(_ labels: [String], _ estimate: ChargingEstimate.Result, _ minutes: Double?, _ status: String?) -> ChargeTimeReading {
        let low = estimate.labelMsg?.key == .lowCurrent
        let label = estimate.label ?? ""
        let state = label.isEmpty ? "—" : low ? ChargingText.lowCurrent : label
        let text = minutes != nil ? duration(minutes) : low ? "—" : state
        let rungs = minutes != nil ? durationRungs(minutes) : ChargingEstimate.stateRungs(estimate) ?? [text]
        return ChargeTimeReading(labels: labels, value: text, valueRungs: rungs, muted: minutes == nil,
                                 tag: minutes == nil && low ? state : nil, minutes: minutes, status: status)
    }

    /// DashboardScreen.duration: "≈ 1h 20m", "≈ 54m", "At target", or the dash.
    public static func duration(_ minutes: Double?) -> String {
        guard let minutes, minutes.isFinite else { return "—" }
        let value = max(0, chRound(minutes))
        if value == 0 { return ChargingText.atTarget }
        return value >= 60 ? ChargingText.durationHours(String(value / 60), String(value % 60)) : ChargingText.durationMinutes(String(value % 60))
    }

    /// DashboardScreen.durationRungs: the full text, then with hours its narrow form ("≈1h 20m").
    public static func durationRungs(_ minutes: Double?) -> [String] {
        let full = duration(minutes)
        guard let minutes, minutes.isFinite, chRound(minutes) >= 60 else { return [full] }
        let value = chRound(minutes)
        return [full, ChargingText.durationHoursNarrow(String(value / 60), String(value % 60))]
    }
}

/// A session's readings as the charge estimate's frames (ScooterService.chargeFrame and chargingValue): each reading
/// only while live by its own freshness rule, voltage and current paired when they share one frame's time. The battery
/// percent stands apart, as in Android's computedChargingEstimate: a stale or invalid percent never drops Charging power
/// (the estimator's observers still require it, as updateChargerDetection does).
public enum ChargeFrames {
    public static func frame(_ t: Telemetry, nowMs: Int64, linkUp: Bool) -> ChargeEstimator.Frame {
        func live(_ key: String) -> Metric? {
            guard let m = t.metric(key), m.numericValue != nil, ReadingFreshness.live(m, linkUp: linkUp, nowMs: nowMs) else { return nil }
            return m
        }
        let volts = live("voltage_v"), amps = live("current_a"), soc = live("battery_percent")
        let paired = volts != nil && amps != nil && volts!.updatedMs == amps!.updatedMs && volts!.updatedMs > 0
        return ChargeEstimator.Frame(nowMs: nowMs, chargingState: live("charging_state")?.numericValue,
                                     soc: soc?.numericValue, volts: volts?.numericValue, amps: amps?.numericValue,
                                     frameMs: paired ? volts!.updatedMs : 0, temperatureC: live("temperature_c")?.numericValue,
                                     ratedAh: live("rated_capacity_ah")?.numericValue, limit: live("charge_limit_percent")?.numericValue,
                                     linked: linkUp)
    }
}

extension ChargingDisplay {
    /// Clean Home's top area is one height for every moment (CleanHomeScreen's top: the Lock bar never moves when
    /// charging starts or ends). Laid out unseen beside the battery card, this charging view (two time readings, a limit
    /// marker, the pill's limit words) gives the area its height. Never shown.
    public static func layoutStandIn() -> ChargingDisplay {
        let reading = { (target: Double) in
            ChargeTimeReading(labels: labels(target, noChargeLimit: false), value: "≈ 10h 59m", valueRungs: ["≈ 10h 59m"], muted: false,
                              tag: nil, minutes: 659, status: nil)
        }
        return ChargingDisplay(level: 100, limit: 80, pill: .limit, pillRungs: [ChargingText.chargingLimit("100")],
                               watts: ChargingText.watts("888"), readings: [reading(80), reading(100)])
    }
}
