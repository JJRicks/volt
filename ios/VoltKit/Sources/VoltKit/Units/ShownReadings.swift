// The dashboard's readings in the rider's units (DashboardScreen.format and RangeFigure, Android's Home). Display only:
// `raw` keeps each reading's metric number, and nothing here reaches the scooter.

extension DashboardReadings {
    /// These readings as the dashboard shows them: speed, range, odometer and battery temperature in the unit settings
    /// (`units`: "mi", "km" or "dual"; `temperature`: "c" or "f"). Every other reading is unchanged.
    public func shown(units: String, temperature unit: String) -> DashboardReadings {
        var out = self
        func with(_ v: ReadingValue, _ text: String?) -> ReadingValue {
            guard let text, v.raw != nil else { return v }
            let split = ShownValue.split(text)
            return ReadingValue(number: split.number, unit: split.unit, raw: v.raw, live: v.live)
        }
        out.speed = with(speed, speed.raw.map { DisplayUnits.speed($0, units: units) })
        out.odometer = with(odometer, odometer.raw.flatMap {
            ReadingText.dashboard(key: "odometer_km", number: $0, units: units, temperature: unit) })
        out.temperature = with(temperature, temperature.raw.map { DisplayTemperature.format($0, unit, decimals: 0) })
        out.range = with(range, range.raw.map { RangeFigure.of($0, units: units).text })
        return out
    }

    /// The battery card's range line, "about 22 mi left" (dashboard_about inside dashboard_range_left), or nil.
    public var rangeLeftText: String? {
        guard range.number != nil else { return nil }
        let figure = range.unit.isEmpty ? range.number! : UnitWords.quantity(range.number!, range.unit)
        return UnitWords.rangeLeft(UnitWords.about(figure))
    }
}
