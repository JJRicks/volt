// My scooters › Edit scooter, ported from Volt's MoreScreen.editScooter (the dialog's rules) and MainActivity's
// rememberModel / chooseScooterModel (the owner's answer to "Which model is it?"), and DriveModeStep.reading (the live
// drive mode the "Name your drive modes" step asks about).
import Foundation

public enum EditScooter {
    /// The name field's limit (the dialog's LengthFilter(60)).
    public static let nameLimit = 60

    /// The typed name as Save keeps it (trimmed), or nil for a blank one ("Enter a scooter name").
    public static func savedName(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Save name changes something: the name as Save would keep it differs from the field's opening words (trimmed both).
    /// An untouched field writes nothing, so a name longer than the field's limit, or a name Volt chose, stays as it is.
    public static func nameChanged(_ typed: String, opened: String) -> Bool {
        savedName(typed) != savedName(opened)
    }

    /// Volt names this scooter itself, without the owner's answer: the dialog then offers no model question.
    public static func voltNames(_ saved: DeviceDescriptor) -> Bool {
        !ModelRegistry.modelName(saved.withOwnerModel("")).isEmpty
    }

    /// The model button's words key: "Which model is it?" with no answer, "Change model" with one.
    public static func modelButtonKey(ownerModel: String) -> String {
        ownerModel.isEmpty ? "more_scooters_which_model" : "more_scooters_change_model"
    }

    /// MainActivity.rememberModel: the answer to keep, or nil to leave the saved one as it is. A listed model replaces
    /// any earlier answer; Not sure clears it only when the owner chose it in Edit scooter (`cleared`); a typed name is
    /// never kept (it has no model to name or picture). nil too when the answer wouldn't change.
    public static func remembered(_ choice: ScooterModels.Choice?, saved: String, cleared: Bool) -> String? {
        guard let choice else { return nil }
        let model: String?
        if choice.source == .list { model = choice.name } else if cleared && !choice.known { model = "" } else { model = nil }
        guard let model, model != saved else { return nil }
        return model
    }

    /// The listed-only sheet's Save: a choice that is listed or Not sure, and shown in the list as searched now (Save
    /// keeps exactly the row shown as chosen, never an answer the search has hidden).
    public static func maySave(_ choice: ScooterModels.Choice?, shown: Bool) -> Bool {
        guard let choice, choice.source != .typed else { return false }
        return shown
    }

    /// The listed-only sheet's rows for a search: whether the chosen row is among them. Not sure shows only with no
    /// search text; a listed model shows when the search matches it.
    public static func choiceShown(_ choice: ScooterModels.Choice?, query: String) -> Bool {
        guard let choice else { return false }
        let typed = ScooterModels.typed(query)
        switch choice.source {
        case .unsure: return typed.isEmpty
        case .list: return ScooterModels.search(query).contains(choice.name)
        case .typed: return false
        }
    }

    /// The earlier answer the sheet opens with: a listed model only (select(listed(saved)) when it is exact).
    public static func initialChoice(_ saved: String) -> ScooterModels.Choice? {
        guard !saved.isEmpty, ScooterModels.exact(saved) == saved else { return nil }
        return ScooterModels.Choice.listed(saved)
    }
}

/// DriveModeStep.reading: the live drive mode, connected now, read in the last few seconds and since any disconnection;
/// nil otherwise. The clock is the session's (Metric.updatedMs), passed in.
public struct DriveModeWatch: Sendable {
    /// A reading older than this, or from before the scooter was last seen disconnected, no longer shows the live mode.
    public static let freshMs: Int64 = 5000
    /// The settings read the step pulls now and then (BleController.refresh(false) every 1.5 s).
    public static let refreshMs: Int64 = 1500
    /// The step's tick (DriveModeStep.tick's 400 ms).
    public static let tickMs: Int64 = 400
    public private(set) var lostMs: Int64 = .min

    public init() {}

    public mutating func reading(ready: Bool, metric: Metric?, nowMs: Int64) -> Int? {
        if !ready { lostMs = nowMs; return nil }
        guard let m = metric, let v = m.numericValue, m.updatedMs >= 0 else { return nil }
        if nowMs - m.updatedMs > DriveModeWatch.freshMs || m.updatedMs <= lostMs { return nil }
        return v == v.rounded() && v >= 0 && v <= 255 ? Int(v) : nil
    }

    /// The step is offered after the model answer only on a connected scooter that reports a drive mode
    /// (finishReport: `ble.ready() && telemetry.number("driving_mode") != null`).
    public static func offered(ready: Bool, driveMode: Double?) -> Bool { ready && driveMode != nil }
}
