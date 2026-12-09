// The dashboard's readings in the rider's units (DashboardScreen.format and RangeFigure, Android's Home). Display only:
// `raw` keeps each reading's metric number, and nothing here reaches the scooter.

extension DashboardReadings {
    /// These readings as the dashboard shows them: speed, range, odometer and battery temperature in the unit settings
    /// (`units`: "mi", "km" or "dual"; `temperature`: "c" or "f"). Every other reading is unchanged.
    public func shown(units: String, temperature unit: String) -> DashboardReadings {
        var out = self
        let with = DashboardReadings.with
        out.speed = with(speed, speed.raw.map { DisplayUnits.speed($0, units: units) })
        out.odometer = with(odometer, odometer.raw.flatMap {
            ReadingText.dashboard(key: "odometer_km", number: $0, units: units, temperature: unit) })
        out.temperature = with(temperature, temperature.raw.map { DisplayTemperature.format($0, unit, decimals: 0) })
        out.range = DashboardReadings.shownRange(range, units: units)
        return out
    }

    /// The range as the dashboard shows it in `units`, from its metric number (`raw`); unchanged without one. Also what
    /// a kept widget snapshot words its range again from (#1036 r2 F03).
    public static func shownRange(_ range: ReadingValue, units: String) -> ReadingValue {
        with(range, range.raw.map { RangeFigure.of($0, units: units).text })
    }

    private static func with(_ v: ReadingValue, _ text: String?) -> ReadingValue {
        guard let text, v.raw != nil else { return v }
        let parts = ShownValue.gauge(text)
        return ReadingValue(number: parts.number, unit: parts.unit, raw: v.raw, live: v.live,
                            secondary: parts.secondary.isEmpty ? nil : parts.secondary)
    }

    /// The battery card's range line, "about 22 mi left" (dashboard_about inside dashboard_range_left), or nil.
    public var rangeLeftText: String? {
        range.text.map { UnitWords.rangeLeft(UnitWords.about($0)) }
    }
}
