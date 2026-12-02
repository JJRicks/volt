// The Controls page's speed labels in the rider's units (MainActivity.featureLabel: DisplayUnits.featureValueText).
// Labels only: each option keeps its catalogue value, in km/h, and that value is what a tap sends.

extension ControlPanel.Row {
    /// This row with its speed labels in the units setting ("mi", "km" or "dual"): a speed setting's options and current
    /// value read "15.5 mph" (a speed cap's 0 stays Off, a kick-start speed of 0 is Standing start). Every other row,
    /// and every value, is unchanged.
    public func shown(units: String) -> ControlPanel.Row {
        guard let feature = ScooterCommands.feature(key), feature.unit == UnitWords.kmh else { return self }
        func label(_ v: Int) -> String {
            key == "start_speed" && v == 0 ? UnitWords.standingStart : DisplayUnits.featureValueText(feature, v, units: units)
        }
        return ControlPanel.Row(key: key, label: self.label, about: about, kind: kind, unit: unit,
                                options: options.map { ControlPanel.Option(value: $0.value, label: label($0.value)) },
                                current: current, currentText: current.map(label), enabled: enabled, pendingValue: pendingValue,
                                note: note)
    }
}

extension ControlPanel.Snapshot {
    /// Every row's speed labels in the units setting (Row.shown); the lock bar and every value unchanged.
    public func shown(units: String) -> ControlPanel.Snapshot {
        ControlPanel.Snapshot(lock: lock, sections: sections.map {
            ControlPanel.Section(page: $0.page, title: $0.title, rows: $0.rows.map { $0.shown(units: units) })
        }, live: live)
    }
}
