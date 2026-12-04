// The Compatibility test page's words, from the text catalog (Android's T.compat* and CompatibilityLabels): field and
// read names, read results, evidence and layer names. The report itself stays English (CompatibilityReport.summary).

public enum CompatibilityText {
    /// CompatibilityLabels.field: a field row's title, CompatibilityReport.fieldLabel in the current language.
    public static func field(_ offset: Int, _ layer: ModelLayer) -> String {
        guard let name = CompatibilityReport.fieldName(offset, layer) else { return "" }
        // Lighting bytes carry UT5 MAX meanings only on that layer; elsewhere they are raw bytes.
        if layer != .ut5Max && (offset == 10 || offset >= 16 && offset <= 18) { return TextCatalog.string("compat_field_lighting_byte", offset) }
        if offset == 40 { return TextCatalog.string("compat_field_osa_flag") }
        if offset == 41 { return TextCatalog.string("compat_field_byte_41") }
        let key = "compat_field_" + name
        return TextCatalog.has(key) ? TextCatalog.string(key) : CompatibilityReport.fieldLabel(offset, layer)
    }

    /// CompatibilityPanel.readName.
    public static func readName(_ cmd: Int) -> String {
        switch cmd {
        case 0x74: return TextCatalog.string("compat_read_serial")
        case 0x70: return TextCatalog.string("compat_read_status")
        case 0x73: return TextCatalog.string("compat_read_firmware")
        case 0x72: return TextCatalog.string("compat_read_battery")
        case 0x76: return TextCatalog.string("compat_read_ride_history")
        case 0x7b: return TextCatalog.string("compat_read_fault_history")
        case 0x71: return TextCatalog.string("compat_read_driving")
        case 0x75: return TextCatalog.string("compat_read_battery_id")
        case 0x79: return TextCatalog.string("compat_read_battery_signs")
        default: return TextCatalog.string("compat_read_other")
        }
    }
    /// A read row's title: "0x74 · Serial".
    public static func readTitle(_ cmd: Int) -> String { TextCatalog.string("compat_read_title", CompatibilityReport.hex(cmd), readName(cmd)) }

    /// CompatibilityPanel.readValue.
    public static func readValue(_ r: DiscoveryCoordinator.Read) -> String {
        let late = r.late ? TextCatalog.string("compat_read_late") : ""
        switch r.outcome {
        case .READ_SUPPORTED: return TextCatalog.plural("compat_read_supported", r.length, r.length, late)
        case .REJECTED: return TextCatalog.string("compat_read_rejected", r.status)
        case .MALFORMED: return TextCatalog.plural("compat_read_too_short", r.length, r.length)
        case .EMPTY_REPLY: return TextCatalog.string("compat_read_empty")
        case .NO_RESPONSE: return TextCatalog.string("compat_read_no_response")
        case .INTERRUPTED: return TextCatalog.string("compat_read_interrupted")
        case .PENDING: return TextCatalog.string("compat_read_waiting")
        }
    }
    /// The Reports row: which of 0x90/0x91/0x92 arrived during the check.
    public static func reportsSeen(_ passive: [DiscoveryCoordinator.Read]) -> String {
        let seen = passive.filter { $0.outcome == .READ_SUPPORTED }.map { CompatibilityReport.hex($0.cmd) }
        return seen.isEmpty ? TextCatalog.string("compat_reports_none") : seen.joined(separator: ", ")
    }

    /// CompatibilityPanel.evidence.
    public static func evidence(_ e: CapabilityResolver.Evidence) -> String {
        switch e {
        case .voltVerified: return TextCatalog.string("compat_evidence_volt_verified")
        case .voltLab: return TextCatalog.string("compat_evidence_lab")
        case .oemMapped: return TextCatalog.string("compat_evidence_oem")
        case .sharedContract: return TextCatalog.string("compat_evidence_shared")
        case .localTest: return TextCatalog.string("compat_evidence_local")
        case .none: return TextCatalog.string("compat_evidence_none")
        }
    }
    /// CompatibilityPanel.layer: the Rules line.
    public static func layer(_ layer: ModelLayer) -> String {
        switch layer {
        case .ut5Max: return TextCatalog.string("compat_layer_ut5_max")
        // The same "OEM-mapped" as a control's evidence: no "(untested)" (owner, Nov 17 2026).
        case .oemGroup: return evidence(.oemMapped)
        case .shared: return TextCatalog.string("compat_layer_shared")
        default: return TextCatalog.string("compat_layer_none")
        }
    }
    /// A control row's value: available with its evidence, or the reason it isn't.
    public static func control(_ d: CapabilityResolver.Decision) -> String {
        d.available ? TextCatalog.string("compat_control_available", evidence(d.evidence))
            : TextCatalog.string("compat_control_unavailable", CapabilityResolver.text(d.reason), evidence(d.evidence))
    }
    /// A series heading in "Which scooter is this?": NAVEE's series name and its description in the shown language.
    public static func seriesHeading(_ s: ScooterModels.Series) -> String {
        TextCatalog.string("ui_model_series", s.name, ControlsText.seriesAbout[s.name] ?? s.about)
    }
    /// The running check's progress line: "Reading 3 of 9…", then "Listening for reports…".
    public static func progress(_ check: DiscoveryCoordinator) -> String {
        let total = DiscoveryCoordinator.ORDER.count, done = check.resolved
        return done >= total ? TextCatalog.string("compat_listening")
            : TextCatalog.string("compat_reading_progress", String(min(total, done + 1)), String(total))
    }
    /// How long ago the check's settings read arrived.
    public static func age(_ ms: Int64) -> String {
        if ms < 0 { return TextCatalog.string("compat_age_just_now") }
        let minutes = ms / 60_000
        return minutes < 1 ? TextCatalog.string("compat_age_under_minute") : minutes == 1 ? TextCatalog.string("compat_age_one_minute")
            : TextCatalog.plural("compat_age_minutes", Int(minutes), minutes)
    }
}
