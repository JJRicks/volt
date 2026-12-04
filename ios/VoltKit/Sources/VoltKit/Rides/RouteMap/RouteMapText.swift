// The ride map's words: the popup's lines (RouteMapView.drawTooltip and its power, grade, accel, elevation and speed
// helpers), the legend (RidesScreen.LegendView.show and mapLegend), the point readout's cells (RidesScreen.pointReadout)
// and the scale chip. Every word comes from the text catalog under Android's names.

import Foundation

public enum RouteMapText {
    // MARK: numbers as Java formats them

    /// String.format(Locale.US, "%+.Nf", value): the sign first (a negative zero keeps its minus, as Java's does).
    public static func signed(_ value: Double, _ decimals: Int) -> String {
        if value.isNaN { return "NaN" }
        let minus = value.sign == .minus
        if value.isInfinite { return minus ? "-Infinity" : "+Infinity" }
        return (minus ? "-" : "+") + JavaFormat.fixed(abs(value), decimals)
    }

    /// String.format(Locale.US, "%,.Nf", value): grouped thousands, half up.
    public static func grouped(_ value: Double, _ decimals: Int) -> String {
        if !value.isFinite { return JavaFormat.fixed(value, decimals) }
        let minus = value.sign == .minus
        let text = JavaFormat.fixed(abs(value), decimals)
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let whole = Array(parts[0])
        var out = ""
        for (i, c) in whole.enumerated() {
            if i > 0 && (whole.count - i) % 3 == 0 { out += "," }
            out.append(c)
        }
        if parts.count > 1 { out += "." + parts[1] }
        return (minus ? "-" : "") + out
    }

    // MARK: the popup (RouteMapView.drawTooltip)

    /// The popup's text for the point at index: the colouring's value first, then the other readings ("rest", joined
    /// with " · " when drawn, broken at those joins when the popup wraps).
    public static func popup(_ model: RouteMapModel, _ index: Int, units: String) -> (primary: String, rest: [String]) {
        let p = model.points[index]
        let power = power(p.powerW), grade = grade(p.gradePercent), accel = accel(p.gpsAccelerationMps2)
        var speed = speed(p.speedMps, units: units)
        var rest: [String] = []
        let primary: String
        switch model.metric {
        case "speed":
            // Name the source the route colour uses; the other sensor stays as labelled context.
            let scale = model.speedScale
            let scooter = scale.source == RouteSpeedScale.SCOOTER
            let name = TextCatalog.string(scooter ? "units_route_source_scooter" : "units_route_source_gps")
            if scale.source == nil {
                primary = TextCatalog.string("maps_route_speed_not_measured")
            } else if let chosen = scale.kmh(index) {
                primary = TextCatalog.string("maps_route_speed_source", RouteSpeedScale.label(chosen, units: units), name)
            } else {
                primary = TextCatalog.string(scooter ? "maps_route_no_scooter_speed" : "maps_route_no_gps_speed")
            }
            if let power { rest.append(power) }
            if scooter, let speed { rest.append(TextCatalog.string("maps_route_gps_speed", speed)) }
            else if !scooter, let kmh = p.scooterSpeedKmh {
                rest.append(TextCatalog.string("maps_route_scooter_speed", RouteSpeedScale.label(kmh, units: units)))
            }
            speed = nil
        case "grade":
            primary = grade ?? TextCatalog.string("maps_route_grade_not_measured")
            if let power { rest.append(power) }
        case "elevation":
            if let relative = p.relativeAltitudeM { primary = elevation(relative, imperial: units != "km") }
            else { primary = TextCatalog.string("maps_route_elevation_not_measured") }
            if let power { rest.append(power) }
        case "accel":
            primary = accel ?? TextCatalog.string("maps_route_accel_not_measured")
            if let power { rest.append(power) }
        default:
            primary = power ?? TextCatalog.string("maps_route_power_not_measured")
            if let grade { rest.append(grade) }
        }
        if let speed { rest.append(speed) }
        return (primary, rest)
    }

    /// The joiner between the popup's context readings.
    public static let joiner = " · "

    static func power(_ watts: Double?) -> String? {
        guard let watts else { return nil }
        return abs(watts) >= 1000 ? UnitWords.quantity(JavaFormat.fixed(watts / 1000, 2), TextCatalog.string("maps_unit_kilowatt"))
            : UnitWords.quantity(JavaFormat.fixed(watts, 0), TextCatalog.string("units_watt"))
    }

    /// "≈+2.5% grade".
    static func grade(_ percent: Double?) -> String? {
        percent.map { TextCatalog.string("maps_route_grade", signed($0, 1)) }
    }

    /// "+0.25 m/s² GPS accel".
    static func accel(_ mps2: Double?) -> String? {
        mps2.map { TextCatalog.string("maps_route_accel", signed($0, 2)) }
    }

    /// The elevation line relative to the ride's start, in feet when imperial.
    static func elevation(_ relativeAltitudeM: Double, imperial: Bool) -> String {
        let value: Double = relativeAltitudeM * (imperial ? 3.280839895 : 1)
        return TextCatalog.string(imperial ? "maps_route_elevation_ft" : "maps_route_elevation_m", signed(value, 0))
    }

    /// RouteMapView.speed: whole km/h, mph, or both.
    static func speed(_ mps: Double?, units: String) -> String? {
        guard let mps else { return nil }
        let kmh: Double = mps * 3.6, mph: Double = kmh / RideStore.kmPerMile
        if units == "km" { return UnitWords.quantity(JavaFormat.fixed(kmh, 0), UnitWords.kmh) }
        if units == "dual" {
            return TextCatalog.string("maps_route_speed_dual", JavaFormat.fixed(mph, 0), UnitWords.mph, JavaFormat.fixed(kmh, 0), UnitWords.kmh)
        }
        return UnitWords.quantity(JavaFormat.fixed(mph, 0), UnitWords.mph)
    }

    // MARK: the scale chip

    /// "120 ft" or "40 m" for the chip's 80 pt bar (feet unless the units are km).
    public static func scale(_ model: RouteMapModel, units: String) -> String {
        let meters = model.scaleMeters()
        return units == "km" ? JavaFormat.fixed(meters, 0) + " m" : JavaFormat.fixed(meters * 3.280839895, 0) + " ft"
    }

    // MARK: the legend (RidesScreen.LegendView.show, mapLegend)

    public struct Legend: Equatable, Sendable {
        /// The drawn title, and a shorter one used when the bar would not fit beside the title.
        public let title: String
        public let shortTitle: String?
        /// The gradient's colours (opaque RGB), two or three.
        public let colors: [UInt32]
        /// The labels under the bar's ends (and middle with three colours).
        public let labels: [String]
        /// The spoken description (mapLegend).
        public let description: String
    }

    public static func legend(_ model: RouteMapModel, units: String) -> Legend {
        let blue: UInt32 = 0x0072B2, gray: UInt32 = 0xE2E2E2, orange: UInt32 = 0xD55E00
        let low = RouteSpeedScale.LOW & 0xffffff, high = RouteSpeedScale.HIGH & 0xffffff
        let description = legendDescription(model, units: units)
        switch model.metric {
        case "speed":
            let scale = model.speedScale
            let none = scale.source == nil
            return Legend(title: scale.title, shortTitle: TextCatalog.string("rides_legend_title_speed"),
                          colors: none ? [RouteSpeedScale.NO_DATA & 0xffffff, RouteSpeedScale.NO_DATA & 0xffffff] : [low, high],
                          labels: none ? ["", ""] : ["0", RouteSpeedScale.label(scale.topKmh, units: units)], description: description)
        case "grade":
            return Legend(title: TextCatalog.string("rides_legend_title_grade"), shortTitle: nil, colors: [blue, gray, orange],
                          labels: ["\u{2212}12%", "0", "+12%"], description: description)
        case "accel":
            return Legend(title: TextCatalog.string("rides_legend_title_accel"), shortTitle: nil, colors: [blue, gray, orange],
                          labels: ["\u{2212}2", "0", UnitWords.quantity("+2", TextCatalog.string("rides_unit_acceleration"))], description: description)
        case "elevation":
            let range = elevationRange(model)
            return Legend(title: TextCatalog.string("rides_legend_title_elev"), shortTitle: nil, colors: [low, high],
                          labels: [PhoneRouteText.height(range.low, units: units), PhoneRouteText.height(range.high, units: units)],
                          description: description)
        default:
            return Legend(title: TextCatalog.string("rides_legend_title_power"), shortTitle: nil, colors: [low, high],
                          labels: ["0", RouteSpeedScale.wattsLabel(model.powerTopW)], description: description)
        }
    }

    /// RidesScreen.mapLegend: the legend in words, for VoiceOver.
    static func legendDescription(_ model: RouteMapModel, units: String) -> String {
        switch model.metric {
        case "grade": return TextCatalog.string("rides_legend_grade")
        case "accel": return TextCatalog.string("rides_legend_accel")
        case "elevation":
            let range = elevationRange(model)
            return TextCatalog.string("rides_legend_elevation", PhoneRouteText.height(range.low, units: units), PhoneRouteText.height(range.high, units: units))
        case "speed":
            let scale = model.speedScale
            guard let source = scale.source else { return TextCatalog.string("rides_legend_speed_none") }
            let top = RouteSpeedScale.label(scale.topKmh, units: units)
            return TextCatalog.string(source == RouteSpeedScale.SCOOTER ? "rides_legend_speed_scooter" : "rides_legend_speed_gps", top)
        default:
            return TextCatalog.string("rides_legend_power", RouteSpeedScale.wattsLabel(model.powerTopW))
        }
    }

    private static func elevationRange(_ model: RouteMapModel) -> (low: Double?, high: Double?) {
        var low: Double?, high: Double?
        for p in model.points {
            if let a = p.relativeAltitudeM {
                low = low.map { Swift.min($0, a) } ?? a
                high = high.map { Swift.max($0, a) } ?? a
            }
        }
        return (low, high)
    }

    // MARK: the point readout (RidesScreen.pointReadout)

    public struct Cell: Equatable, Sendable {
        public let label: String
        public let value: String
        public let spoken: String
        /// The value is "—": drawn muted and regular.
        public var missing: Bool { value == "—" }
    }

    /// Label-over-value cells for a route point; "—" where a reading was not measured.
    public static func readout(_ p: PhoneTrack.Point, units: String) -> [Cell] {
        func t(_ key: String) -> String { TextCatalog.string(key) }
        func dash(_ s: String?) -> String { s ?? "—" }
        func accelCell(_ v: Double?) -> String {
            v.map { UnitWords.quantity(JavaFormat.fixed($0, 2), t("rides_unit_acceleration")) } ?? "—"
        }
        let gps = p.speedMps.map { RideHistoryText.speed($0 * 3.6, units: units) } ?? "—"
        let pairs: [(String, String)] = [
            (t("rides_point_time"), RideHistoryText.duration(p.elapsedMs)),
            (t("rides_point_gps"), gps),
            (t("rides_point_scooter"), p.scooterSpeedKmh.map { RideHistoryText.speed($0, units: units) } ?? "—"),
            (t("rides_point_power"), dash(RideHistoryText.quantity(p.powerW, "W", 0))),
            (t("rides_point_battery"), dash(RideHistoryText.quantity(p.batteryPercent, "%", 0))),
            (t("rides_point_grade"), p.gradePercent.map { "≈" + signed($0, 1) + "%" } ?? "—"),
            (t("rides_point_gps_accel"), accelCell(p.gpsAccelerationMps2)),
            (t("rides_point_scooter_accel"), accelCell(p.scooterAccelerationMps2))]
        return pairs.enumerated().map { i, pair in
            var spoken = pair.0 + ", " + (pair.1 == "—" ? t("rides_point_not_measured") : pair.1)
            if i == 1 && p.speedMps != nil {
                spoken = TextCatalog.string("rides_point_gps_accuracy", pair.0, pair.1, PhoneRouteText.height(p.accuracyM, units: units))
            }
            return Cell(label: pair.0, value: pair.1, spoken: spoken)
        }
    }
}
