// A control row's phone-width words (MainActivity.shortLabel and valueText): the row's name ("Pattern", "Color",
// "Boost color" on the Line and Star pages; "Charge limit", "Charge start", "Scooter display units"), and the short value
// at its right edge ("Miles", "Kilometers", Lock duration's "12 h", Range's "Auto (drive mode)" while it follows the
// riding mode). Sheets and search keep the full names.

public enum ControlRowWords {
    /// MainActivity.shortLabel: the row's name; every other control keeps its catalogue name.
    public static func name(_ key: String, label: String) -> String {
        if key == "charge_start" { return TextCatalog.string("main_short_charge_start") }
        if key == "charge_limit" { return TextCatalog.string("main_short_charge_limit") }
        // "Dashboard" also names the Home tab; this setting is the scooter's own display.
        if key == "display_units" { return TextCatalog.string("main_short_display_units") }
        if key.hasSuffix("_boost_color") { return TextCatalog.string("main_short_boost_color") }
        if key.hasSuffix("_pattern") { return TextCatalog.string("main_short_pattern") }
        if key.hasSuffix("_color") { return TextCatalog.string("main_short_color") }
        return label
    }

    /// MainActivity.valueText: the value's short form for the row's right edge, from its full shown name `label`.
    public static func value(_ key: String, _ value: Int, label: String, followsRidingMode: Bool = false) -> String {
        if key == "range_algorithm" && followsRidingMode { return TextCatalog.string("main_auto_range") }
        if key == "display_units" && (value == 0 || value == 1) {
            return TextCatalog.string(value == 0 ? "main_value_miles" : "main_value_kilometers")
        }
        let hours = lockHours(key, value)
        if hours > 0 { return TextCatalog.string("main_value_hours_short", String(hours)) }
        if key == "lock_expiry" { return label.replacingOccurrences(of: " hours", with: " h") }
        return label
    }

    /// MainActivity.inlineChoice: a Line or Star lights choice is chosen on its row (the pattern's selector under it, the
    /// colours' swatches beside it), not in a sheet.
    public static func inline(_ key: String, choice: Bool) -> Bool { choice && (key.hasPrefix("line_") || key.hasPrefix("star_")) }

    /// MainActivity.swatchColor: a lamp colour's swatch by its English name; nil is the muted grey.
    public enum Swatch: Equatable, Sendable { case accent, blue, deepBlue, ok, purple, rainbow, muted }
    public static func swatch(_ english: String) -> Swatch {
        switch english {
        case "Red": return .accent
        case "Ice blue": return .blue
        case "Blue": return .deepBlue
        case "Green": return .ok
        case "Purple": return .purple
        case "Rainbow": return .rainbow
        default: return .muted
        }
    }

    /// DisplayUnits.lockHours: Lock duration's hours for a value (1: 6, 2: 12, 3: 24), else 0.
    public static func lockHours(_ key: String, _ value: Int) -> Int {
        guard key == "lock_expiry" else { return 0 }
        return value == 1 ? 6 : value == 2 ? 12 : value == 3 ? 24 : 0
    }
}

/// What an inline row draws (MainActivity.ControlRow.refresh for an inline choice), worked out once so the views and the
/// tests read the same thing: the name muted unless usable; the line at 45% when parked-only while riding or switched
/// off; the choices enabled while usable or switched off (a tap then says why) and at half opacity unless usable; the
/// sub-line "Not reported" with no value, else the row's note (a refusal, a dropped change's words, "Unconfirmed
/// here"), with a remembered value said as last known (#807 review).
public struct InlineLook: Equatable, Sendable {
    public let usable: Bool
    public let tappable: Bool
    public let lineDimmed: Bool
    public let choicesOpacity: Double
    public let sub: String?

    init(usable: Bool, tappable: Bool, lineDimmed: Bool, choicesOpacity: Double, sub: String?) {
        self.usable = usable; self.tappable = tappable; self.lineDimmed = lineDimmed
        self.choicesOpacity = choicesOpacity; self.sub = sub
    }

    public init(_ row: ControlPanel.Row) {
        usable = row.enabled
        tappable = row.enabled || row.offWords != nil
        lineDimmed = row.parkedBlocked || row.offWords != nil
        choicesOpacity = row.enabled ? 1 : 0.5
        if row.current == nil { sub = ControlsText.notReported }
        else if row.lastKnown {
            let name = row.options.first { $0.value == row.current }?.label ?? row.currentText ?? ""
            sub = ControlsText.joinNote(ControlsText.lastKnownValue(name), note: row.note)
        } else { sub = row.note }
    }

    /// VoiceOver's value for one choice: the chosen one is said as last known while it is a remembered value.
    public static func spokenValue(_ row: ControlPanel.Row, _ option: ControlPanel.Option) -> String {
        guard option.value == row.current else { return "" }
        return row.lastKnown ? ControlsText.lastKnownValue(option.label) : ""
    }
}
