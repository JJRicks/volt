// What the owner told Volt about their scooter (its model and drive-mode names), added to a report they choose to email,
// ported from Volt's OwnerNotes.java and DriveModeSurvey.java. The iPhone asks for the model ("Which scooter is this?");
// the drive-mode step isn't on the iPhone yet, so its answers are nil there, and the survey's logic is here for the file.
import Foundation

/// The owner names each drive mode their scooter reports, one press of the scooter's own mode button at a time. Volt
/// sends nothing; it only watches the mode number in the scooter's settings read. Model numbering differs (the UT5 MAX
/// reports 2 Eco, 3 Sport, 11 Walk), so no mapping is assumed.
public final class DriveModeSurvey {
    public enum Label: String, CaseIterable, Sendable {
        case WALK, ECO, DRIVE, SPORT, UNSURE
        /// The English id OwnerNotes and summary() keep.
        public var text: String {
            switch self {
            case .WALK: return "Walk"; case .ECO: return "Eco"; case .DRIVE: return "Drive"; case .SPORT: return "Sport"
            case .UNSURE: return TextCatalog.render("controls_drive_mode_unsure", language: "en")
            }
        }
        /// What a screen shows: the mode's own name, or Not sure in the current language.
        public var label: String { self == .UNSURE ? TextCatalog.string("controls_drive_mode_unsure") : text }
    }
    private var namedModes: [(Int, Label)] = []
    public private(set) var asking: Int?
    public private(set) var closed = false
    public init() {}

    /// A fresh reading of the reported mode; true when the owner should now name it.
    public func observe(_ code: Int) -> Bool {
        if closed { return false }
        if namedModes.contains(where: { $0.0 == code }) {
            // A mode already named keeps its name, even when the owner pressed on before answering the last question.
            asking = nil
            // Back at the first mode after naming others: the scooter has shown every mode it cycles through.
            if code == namedModes.first?.0 && namedModes.count >= 2 { closed = true }
            return false
        }
        asking = code   // a new mode, or the live mode while still asking
        return true
    }
    /// Names the mode being asked about; a label already used (other than Not sure) is refused, and a name already given is kept.
    @discardableResult
    public func name(_ label: Label?) -> Bool {
        guard let asking, let label, !used(label), !namedModes.contains(where: { $0.0 == asking }) else { return false }
        namedModes.append((asking, label))
        self.asking = nil
        return true
    }
    public var count: Int { namedModes.count }
    public func used(_ label: Label) -> Bool { label != .UNSURE && namedModes.contains { $0.1 == label } }
    /// "Eco → Drive → Sport", in the order the scooter showed them.
    public var summary: String { namedModes.map { $0.1.text }.joined(separator: " → ") }
    /// summary as a screen shows it, in the current language (Not sure is translated; mode names stay).
    public var uiSummary: String {
        namedModes.dropFirst().reduce(namedModes.first?.1.label ?? "") { TextCatalog.string("controls_drive_mode_sequence", $0, $1.1.label) }
    }
    /// Each reported mode number with its name, in the order the scooter showed them.
    public var named: [(code: Int, label: Label)] { namedModes.map { (code: $0.0, label: $0.1) } }
}

public enum OwnerNotes {
    public static let HEADING = "The owner's answers:"

    public static func any(_ model: ScooterModels.Choice?, _ modes: DriveModeSurvey?) -> Bool {
        model?.known == true || (modes?.count ?? 0) > 0
    }
    /// The email's first line: the model the owner picked, or a prompt to type it when they didn't.
    public static func firstLine(_ model: ScooterModels.Choice?) -> String {
        if let model, model.known { return "Scooter model, from the owner: " + model.name }
        return ReportInvite.NAME_PROMPT
    }
    /// One block for both answers, keyed to the advertised Model ID when the scan saw one.
    public static func json(_ modelId: String?, _ model: ScooterModels.Choice?, _ modes: DriveModeSurvey?) -> String {
        var tree = DiagnosticsMap()
        tree.put("format", .string("volt-owner-notes-v1"))
        tree.put("pid", .string((modelId ?? "").isEmpty ? "unknown" : modelId!))
        if let model {
            var m = DiagnosticsMap()
            m.put("source", .string(model.source.rawValue.lowercased()))
            if model.known { m.put("name", .string(model.name)) }
            tree.put("model", .map(m))
        }
        if let modes, modes.count > 0 {
            tree.put("drive_modes", .list(modes.named.map { e in
                var mode = DiagnosticsMap()
                mode.put("code", .long(Int64(e.code)))
                mode.put("label", .string(e.label.rawValue.lowercased()))
                return .map(mode)
            }))
            tree.put("drive_mode_cycle_closed", .bool(modes.closed))
        }
        return DiagnosticsJSON.json(tree)
    }
    /// The email so far, then one blank line, "The owner's answers:", "Drive modes: …" and the block; unchanged when the
    /// owner added nothing.
    public static func appendTo(_ email: String, _ modelId: String?, _ model: ScooterModels.Choice?, _ modes: DriveModeSurvey?) -> String {
        guard any(model, modes) else { return email }
        var trimmed = email
        // Java's \s+$: space, tab, line feed, vertical tab, form feed, carriage return.
        while let last = trimmed.unicodeScalars.last, [" ", "\t", "\n", "\u{0B}", "\u{0C}", "\r"].contains(last) { trimmed.unicodeScalars.removeLast() }
        let drive = (modes?.count ?? 0) > 0 ? "Drive modes: " + modes!.summary + "\n" : ""
        return trimmed + "\n\n" + HEADING + "\n" + drive + json(modelId, model, modes)
    }
}

extension ReportInvite {
    /// The advertised Model ID to ask about, or "" when Volt already has a report or cannot check this scooter.
    public static func model(_ d: DeviceDescriptor?) -> String {
        guard let d, !d.simulated, d.pidSource == .advertised, !d.conflict, !ModelRegistry.reported(d) else { return "" }
        let layer = ModelRegistry.resolve(d).layer
        return layer == .oemGroup || layer == .shared ? d.rulePid : ""
    }
    /// The whole email: the model the owner picked (or a prompt to type it), a short note, the report exactly as the
    /// preview shows it, then anything else the owner added.
    /// `attached`: the iPhone's email also carries the diagnostics file (Include diagnostics on), and says so; Android's
    /// compatibility email attaches nothing.
    public static func body(_ report: CompatibilityReport, model: ScooterModels.Choice? = nil, modes: DriveModeSurvey? = nil, modelId: String = "",
                            attached: Bool = false) -> String {
        OwnerNotes.appendTo(OwnerNotes.firstLine(model)
            + "\n\nThis came from Volt's read-only compatibility check. "
            + (attached ? "With the diagnostics file attached, it is everything Volt sends.\n\n" : "It is everything Volt sends; nothing is attached.\n\n")
            + report.summary() + "\n" + report.json(), modelId, model, modes)
    }
}

extension ConnectionReport {
    /// The same, opening with the model the owner picked (or a prompt to type it), with their answer after the details.
    public static func body(_ json: String, model: ScooterModels.Choice?, modelId: String) -> String {
        OwnerNotes.appendTo(OwnerNotes.firstLine(model)
            + "\n\nVolt could not connect to this scooter. These are its connection details; it is everything Volt sends, and nothing is attached.\n\n"
            + json, modelId, model, nil)
    }
}
