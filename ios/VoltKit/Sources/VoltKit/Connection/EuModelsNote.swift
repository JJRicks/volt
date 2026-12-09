// The scooter pages' "Limited features on EU models" note's dismissal: Android's EuModelsNote.java (#1010; owner, Dec 8
// 2026: riders of EU models kept asking why a feature was missing). ModelRegistry.regionLimitedBanner says when it applies;
// its × hides it for good on that saved scooter (app_settings' eu_models_note_hidden + profile id, a per-scooter Scooter
// preference that travels with its scooter in a backup: PrefsRegistry.App.euModelsNoteHidden). While simulating, the ×
// lasts this session only and is never stored on the active saved scooter.

public enum EuModelsNote {
    public static let PREFIX = "eu_models_note_hidden"
    /// The note's × (an accessibility identifier; never shown).
    public static let TAG_DISMISS = "scooter_eu_models_dismiss"

    public static func key(_ profileId: String) -> String { PREFIX + profileId }
    /// Whether the note shows: it applies to the connected model, a saved scooter is in use to remember the × against
    /// (none: no note, as nothing could keep it dismissed), and that scooter's note hasn't been dismissed.
    public static func shows(_ applies: Bool, _ profileId: String?, _ dismissedHere: Bool) -> Bool {
        applies && !(profileId ?? "").isEmpty && !dismissedHere
    }
    /// Whether a × is stored: only on a real connection (the simulator's model and region live in memory only).
    public static func stored(_ simulating: Bool) -> Bool { !simulating }
    /// Whether the note counts as dismissed: the stored answer on a real connection, this session's while simulating.
    public static func dismissed(_ simulating: Bool, _ storedDismissed: Bool, _ inSession: Bool) -> Bool {
        simulating ? inSession : storedDismissed
    }
}
