package com.jjricks.volt;

/**
 * The scooter pages' "Limited features on EU models" note (owner, Dec 8 2026): riders of EU models kept asking why a
 * control was missing. ModelRegistry.regionLimitedBanner says whether the connected model's note applies; this keeps
 * the rider's × for each saved scooter (PREFIX followed by the profile id in app_settings, as OdometerCarry's keys;
 * true once dismissed), so a dismissed note never comes back for that scooter while another scooter's still shows. It travels in a backup with its scooter
 * (BackupRegistry, Scooter preferences), as the per-scooter couldn't-connect answer does.
 */
final class EuModelsNote {
    static final String PREFIX = "eu_models_note_hidden";
    /** The note's × (a view tag; never shown). */
    static final String TAG_DISMISS = "scooter_eu_models_dismiss";

    private EuModelsNote() { }

    static String key(String profileId) { return PREFIX + profileId; }

    /**
     * Whether the note shows: it applies to the connected model, a saved scooter is in use to remember the × against
     * (none: no note, as nothing could keep it dismissed), and that scooter's note hasn't been dismissed.
     */
    static boolean shows(boolean applies, String profileId, boolean dismissedHere) {
        return applies && profileId != null && !profileId.isEmpty() && !dismissedHere;
    }

    /**
     * Whether a × is stored: only on a real connection. The simulator's model and region live in memory only, while
     * BleController.profile() still names the active saved scooter, so a × while simulating is kept for this session
     * ({@link #dismissed}'s inSession) and never reaches that scooter's preferences or a backup.
     */
    static boolean stored(boolean simulating) { return !simulating; }

    /** Whether the note counts as dismissed: the stored answer on a real connection, this session's while simulating. */
    static boolean dismissed(boolean simulating, boolean storedDismissed, boolean inSession) {
        return simulating ? inSession : storedDismissed;
    }
}
