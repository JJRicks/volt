// Port of RidingFocus.java (Focus's rules), RidingNameGroup.java, RidingUnitLine.java and RidingHighlightSize.java: the
// decisions the Focus frame's screen asks for, with measured sizes going in as numbers. Floats where the Java has floats.
// The clock's text (clockText) is left to the screen: it goes through the text catalog; clock() gives its digits.

public enum RidingFocus {
    public static let LARGE_TEXT: Float = 1.3
    public static let STACKED_MIN_HEIGHT_DP = 560
    public static let BATTERY_ROW = "tile_1"
    public static let BOTTOM_ROW = ["tile_2", "tile_3", "tile_4"]
    public static let DROPPED_AT_LARGE_TEXT = "tile_3"
    public static let SEGMENTS = 10
    public static let RIDE_LABEL_SHARE: Float = 0.34
    public static let KM_PER_MI = 1.609344

    public static func largeText(_ textScale: Float) -> Bool { textScale >= LARGE_TEXT - Float(1e-4) }

    public static func sideBySide(widthDp: Int, heightDp: Int, largeText: Bool) -> Bool {
        if widthDp <= heightDp { return false }
        return !(largeText && heightDp >= STACKED_MIN_HEIGHT_DP)
    }

    public static let LABEL_CAP: Float = 1.4, SHORT_LABEL_CAP: Float = 1.15
    public static let SHORT_HEIGHT_DP = 420
    public static func labelCap(sideBySide: Bool, heightDp: Int) -> Float { sideBySide && heightDp < SHORT_HEIGHT_DP ? SHORT_LABEL_CAP : LABEL_CAP }

    public static func bottomRow(largeText: Bool) -> [String] { largeText ? BOTTOM_ROW.filter { $0 != DROPPED_AT_LARGE_TEXT } : BOTTOM_ROW }

    public enum Gauge: String, Sendable { case BESIDE, STRIP_BELOW, BAR_BELOW }
    public static let BESIDE_GAP_DP = 14, SEGMENTS_HEIGHT_DP = 34, STRIP_HEIGHT_DP = 18, BAR_HEIGHT_DP = 8, BELOW_GAP_DP = 6
    public static let SEGMENTS_WEIGHT: Float = 1.15
    public static let BESIDE_MIN_NUMBER_DP: Float = 60, BESIDE_MIN_HEIGHT_DP: Float = 26
    public static let BELOW_KEEP_SHARE: Float = 0.9, BELOW_MIN_WIDTH_DP: Float = 48

    public static func gaugeFor(_ spot: String?) -> Gauge {
        if spot == "highlight" || spot == BATTERY_ROW { return .BESIDE }
        return spot == "big" ? .STRIP_BELOW : .BAR_BELOW
    }

    static func numberSize(_ boxWidth: Float, _ boxHeight: Float, _ maxDp: Float, _ widthEm: Float, _ heightEm: Float) -> Float {
        let byWidth = boxWidth / widthEm, byHeight = (boxHeight - 4) / heightEm
        return javaMax(0, javaMin(maxDp, javaMin(byWidth, byHeight)))
    }

    public static func gaugeFits(_ gauge: Gauge, boxWidth: Float, boxHeight: Float, maxDp: Float, widthEm: Float, heightEm: Float) -> Bool {
        if boxWidth <= 0 || boxHeight <= 0 || widthEm <= 0 || heightEm <= 0 { return false }
        if gauge == .BESIDE {
            let number = (boxWidth - Float(BESIDE_GAP_DP)) / (1 + SEGMENTS_WEIGHT)
            return boxHeight >= BESIDE_MIN_HEIGHT_DP && number / widthEm >= BESIDE_MIN_NUMBER_DP
        }
        if boxWidth < BELOW_MIN_WIDTH_DP { return false }
        let below = belowDp(gauge)
        if boxHeight <= below { return false }
        let alone = numberSize(boxWidth, boxHeight, maxDp, widthEm, heightEm)
        return alone > 0 && numberSize(boxWidth, boxHeight - below, maxDp, widthEm, heightEm) >= BELOW_KEEP_SHARE * alone
    }

    public static func belowDp(_ gauge: Gauge) -> Float {
        if gauge == .BESIDE { return 0 }
        return Float((gauge == .STRIP_BELOW ? STRIP_HEIGHT_DP : BAR_HEIGHT_DP) + BELOW_GAP_DP)
    }

    public enum Link: String, Sendable { case CONNECTED, RECONNECTING, NOT_CONNECTED }
    public static func link(ready: Bool, reconnecting: Bool) -> Link { ready ? .CONNECTED : reconnecting ? .RECONNECTING : .NOT_CONNECTED }
    public static func showsOff(_ link: Link, switchedOff: Bool) -> Bool { link == .CONNECTED && switchedOff }

    /// The battery's segments lit, 0 to 10.
    public static func segments(_ percent: Double) -> Int {
        if !percent.isFinite || percent <= 0 { return 0 }
        let lit = RidingValues.round(percent / (100.0 / Double(SEGMENTS)))
        return Int(Swift.max(1, Swift.min(Int64(SEGMENTS), lit)))
    }

    public static func droppedBand(_ before: RidingValues.Band?, _ now: RidingValues.Band?) -> Bool { RidingSession.droppedBand(before, now) }

    /// A stopwatch's digits, {hours, minutes, seconds}: hours is 0 under an hour.
    public static func clock(_ ms: Int64) -> [Int64] {
        let s = Swift.max(0, ms) / 1000
        return [s / 3600, s >= 3600 ? s % 3600 / 60 : s / 60, s % 60]
    }

    /// A value's whole part and tenth, rounded once.
    public static func tenths(_ value: Double) -> [Int64] {
        let t = RidingValues.round(Swift.abs(value) * 10)
        return [t / 10, t % 10]
    }

    public static func rideLabelFits(labelledWidthPx: Float, headerWidthPx: Float) -> Bool {
        headerWidthPx > 0 && labelledWidthPx <= RIDE_LABEL_SHARE * headerWidthPx
    }

    public static func distance(_ km: Double, _ units: String?) -> Double { units == "km" ? km : km / KM_PER_MI }

    public enum RangeKind: String, Sendable, CaseIterable { case AT_PACE, VOLT, SCOOTER, ALMOST_EMPTY, NONE }

    /// What a range spot shows (RidingFocus.Range).
    public struct RangeShown: Sendable, Equatable {
        public let kind: RangeKind
        public let value: Double?
        public let decimals: Int
        public let approx, amber, dim: Bool
    }

    public static func range(_ content: String?, _ live: RangeReadout.Value?, scooterKm: Double?, scooterStale: Bool, learnedKm: Double? = nil,
                             batteryPercent: Double? = nil, batteryStale: Bool = false, paceModel: Bool = false, units: String?) -> RangeShown {
        if content == RidingLayout.RANGE_SCOOTER { return scooter(scooterKm, scooterStale, units) }
        if content == RidingLayout.RANGE_VOLT { return volt(learnedKm, batteryPercent, batteryStale, units) }
        if let live {
            switch live.state {
            case .ALMOST_EMPTY: return RangeShown(kind: .ALMOST_EMPTY, value: nil, decimals: 0, approx: false, amber: true, dim: live.stale)
            case .LIVE, .SETTLING, .LOW:
                if live.state == .SETTLING || live.settling { return none() }
                if let primary = live.primary {
                    return RangeShown(kind: .AT_PACE, value: primary, decimals: live.decimals, approx: live.approx, amber: live.amber, dim: live.held || live.stale)
                }
            case .NO_HISTORY:
                if let primary = live.primary { return RangeShown(kind: .VOLT, value: primary, decimals: 0, approx: true, amber: false, dim: live.stale) }
            default: break
            }
        }
        return paceModel ? none() : scooter(scooterKm, scooterStale, units)
    }

    /// The range spot as riding mode shows it (owner, Dec 7 2026): Range at this pace is never a silent stand-in for the
    /// scooter's own range, which stays a choice of its own (RANGE_SCOOTER). Without Volt's live energy model it keeps
    /// its name over a greyed dash, with a "?" that says why (RangeLearning), or shows Volt's approximate distance
    /// estimate where there is one. range() with paceModel false still answers with the scooter's range.
    public static func shown(_ content: String?, _ live: RangeReadout.Value?, scooterKm: Double?, scooterStale: Bool, learnedKm: Double?,
                             batteryPercent: Double?, batteryStale: Bool, units: String?) -> RangeShown {
        range(content, live, scooterKm: scooterKm, scooterStale: scooterStale, learnedKm: learnedKm, batteryPercent: batteryPercent,
              batteryStale: batteryStale, paceModel: true, units: units)
    }

    static func none() -> RangeShown { RangeShown(kind: .NONE, value: nil, decimals: 0, approx: false, amber: false, dim: false) }

    static func volt(_ learnedKm: Double?, _ batteryPercent: Double?, _ stale: Bool, _ units: String?) -> RangeShown {
        guard let batteryPercent, let learnedKm, learnedKm.isFinite, learnedKm >= 0 else { return none() }
        if batteryPercent < RangeReadout.emptyPercent { return RangeShown(kind: .ALMOST_EMPTY, value: nil, decimals: 0, approx: false, amber: true, dim: stale) }
        return RangeShown(kind: .VOLT, value: Double(RidingValues.round(distance(learnedKm, units))), decimals: 0, approx: true, amber: false, dim: stale)
    }

    static func scooter(_ km: Double?, _ stale: Bool, _ units: String?) -> RangeShown {
        guard let km, km.isFinite, km >= 0 else { return none() }
        return RangeShown(kind: .SCOOTER, value: Double(RidingValues.round(distance(km, units))), decimals: 0, approx: false, amber: false, dim: stale)
    }

    /// The kinds a range spot of this content can show (for sizing it from every one).
    public static func kinds(_ content: String?) -> [RangeKind] {
        if content == RidingLayout.RANGE_SCOOTER { return [.SCOOTER, .NONE] }
        if content == RidingLayout.RANGE_VOLT { return [.VOLT, .ALMOST_EMPTY, .NONE] }
        return RangeKind.allCases
    }

    /// The content whose name a range spot shows for a kind.
    public static func namedAs(_ content: String?, _ kind: RangeKind) -> String {
        if kind == .SCOOTER || content == RidingLayout.RANGE_SCOOTER { return RidingLayout.RANGE_SCOOTER }
        if kind == .VOLT || content == RidingLayout.RANGE_VOLT { return RidingLayout.RANGE_VOLT }
        return RidingLayout.RANGE_AT_PACE
    }

    /// Java's Math.max/min(float, float).
    static func javaMax(_ a: Float, _ b: Float) -> Float { RidingChipFit.javaMax(a, b) }
    static func javaMin(_ a: Float, _ b: Float) -> Float {
        if a.isNaN { return a }
        if b.isNaN { return b }
        if a == 0 && b == 0 { return a.sign == .minus ? a : b }
        return a <= b ? a : b
    }
    /// Java's Math.round(float).
    /// Java's Math.round(float): NaN as 0, clamped to int's range.
    public static func round(_ x: Float) -> Int {
        if x.isNaN { return 0 }
        let r: Double = (Double(x) + 0.5).rounded(.down)
        if r >= 2_147_483_647.0 { return Int(Int32.max) }
        if r <= -2_147_483_648.0 { return Int(Int32.min) }
        return Int(r)
    }
}

/// RidingNameGroup.java: whether a group of labels shows icons, and what each shows.
public enum RidingNameGroup {
    public static let ICON = -1, UNMEASURED = -2

    public static func icons(_ fits: [Int], _ icons: [String?], _ contents: [String?]) -> Bool {
        var wanted = false
        for i in 0..<fits.count where fits[i] == -1 && icons[i] != nil { wanted = true }
        if !wanted { return false }
        for i in 0..<fits.count {
            guard fits[i] != UNMEASURED, let icon = icons[i] else { continue }
            for j in (i + 1)..<Swift.max(i + 1, fits.count) {
                if fits[j] == UNMEASURED || icon != icons[j] { continue }
                if contents[i] != nil && contents[i] == contents[j] { continue }
                return false
            }
        }
        return true
    }
    public static func alone(_ fit: Int, _ icon: String?) -> Bool { icons([fit], [icon], [nil]) }
    /// Never a rung past the last (nor below the first): a fit measured for a longer ladder that a view still holds
    /// while its names shrink shows the last rung, not an index out of range. Java's Label re-fits inside set(), so it
    /// never asks with a stale fit; the iPhone's view can for one pass (#782 r1).
    public static func shown(_ fit: Int, rungs: Int, icon: Bool, icons: Bool) -> Int {
        if fit == UNMEASURED { return 0 }
        if icon && (icons || fit < 0) { return ICON }
        let last = Swift.max(0, rungs - 1)
        return fit >= 0 ? Swift.min(fit, last) : last
    }
    public static func offered(_ icon: String?, cueRungs: Int, fit: Int) -> String? { fit >= 0 && fit < cueRungs ? nil : icon }
}

/// RidingUnitLine.java: the line the big number's unit draws on, where Focus's chips may sit on a wide screen.
public enum RidingUnitLine {
    public struct Place: Sendable, Equatable { public let room, top: Int }

    public static func largestPx(capPerPx: Float, unitCapPerPx: Float, maxPx: Float, height: Float, bottomPx: Float) -> Float {
        let perPx = capPerPx + unitCapPerPx * Float(1.9)
        if !(perPx > 0) { return maxPx }
        return RidingFocus.javaMax(0, RidingFocus.javaMin(maxPx, (height - bottomPx) / perPx))
    }

    public static func place(capPerPx: Float, unitCapPerPx: Float, unitWidthPerPx: Float, everydayWidthPerPx: Float, maxPx: Float,
                             width: Int, height: Int, topPx: Int, bottomPx: Int, chipHeight: Int, gap: Int, clear: Int) -> Place {
        if width <= 0 || height <= 0 || chipHeight <= 0 { return Place(room: 0, top: 0) }
        let largest = largestPx(capPerPx: capPerPx, unitCapPerPx: unitCapPerPx, maxPx: maxPx, height: Float(height), bottomPx: Float(bottomPx))
        let everydayPx = everydayWidthPerPx > 0 ? RidingFocus.javaMin(largest, Float(width - topPx) / everydayWidthPerPx) : largest
        let reach = capPerPx + unitCapPerPx * Float(1.9) - unitCapPerPx / 2
        let unitMiddle = Float(topPx) + everydayPx * reach
        var top = RidingFocus.round(unitMiddle - Float(chipHeight) / 2)
        let lowest = height - chipHeight
        let highest = Int(Double(Float(topPx) + largest * capPerPx).rounded(.up)) + clear
        top = Swift.max(highest, Swift.min(top, lowest))
        if top > lowest { return Place(room: 0, top: 0) }
        let room = width - Int(Double(unitWidthPerPx * largest).rounded(.up)) - gap
        return Place(room: Swift.max(0, room), top: top)
    }

    /// The big number's everyday text: a three-figure-or-longer all-digit number less its first figure.
    public static func everyday(_ main: String?) -> String? {
        guard let main else { return nil }
        let units = Array(main.utf16)
        if units.count < 3 { return main }
        for u in units { guard let s = Unicode.Scalar(u), s.properties.numericType == .decimal else { return main } }
        return String(decoding: units.dropFirst(), as: UTF16.self)
    }
}

/// RidingHighlightSize.java: how much the highlight's number may grow (never below its designed size).
public enum RidingHighlightSize {
    public static let GROW_MAX: Float = 1.3
    public static let CLOCK_SAMPLES = [[10, 58, 58], [22, 58, 58]]
    public static let STOPWATCH_SAMPLE_MS: Int64 = ((10 * 60 + 58) * 60 + 58) * 1000
    public static let SPEED_SAMPLE = 888.8
    public static let BATTERY_SAMPLE: Int64 = 888

    public static func grows(_ content: String?) -> Bool {
        switch content {
        case RidingLayout.CLOCK?, RidingLayout.RIDE_TIME?, RidingLayout.RECORDING_TIME?, RidingLayout.BATTERY?, RidingLayout.SPEED?,
             RidingLayout.AVERAGE_SPEED?, RidingLayout.MAX_SPEED?: return true
        default: return false
        }
    }

    public static func px(widestPerPx: Float, heightPerPx: Float, width: Float, height: Float, basePx: Float, bigPx: Float) -> Float {
        if !(widestPerPx > 0) || !(heightPerPx > 0) || !(width > 0) || !(height > 0) || !(basePx > 0) { return basePx }
        let cap = RidingFocus.javaMin(basePx * GROW_MAX, RidingFocus.javaMax(basePx, bigPx))
        let fits = RidingFocus.javaMin(width / widestPerPx, height / heightPerPx)
        if fits <= basePx { return basePx }
        return RidingFocus.javaMin(cap, fits)
    }
}
