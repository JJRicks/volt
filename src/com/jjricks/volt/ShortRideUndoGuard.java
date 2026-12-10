package com.jjricks.volt;

/**
 * The short-ride bar's tap guard (owner, Dec 10 2026): the bar slides in where the rider's finger may already be tapping
 * (rapid Lock taps kept a 25 s, 0.0 mi ride on his iPhone), so its Undo ignores taps for {@link #GUARD_MS} after the bar
 * appears. The bar still shows for its full time, so a deliberate Undo after the guard works as before. A tap counts
 * when it activates (the finger lifts, a key). TalkBack's and Switch Access's activations skip the guard (they need focus
 * first, so they're never the stray tap), and a bar shown again late in its time keeps a moment after its guard (#1080).
 * Each bar Undo, taken or ignored, leaves a {@link #note} in the hold trace for diagnostics: times and outcome only.
 * The iPhone's RideController.undoTapped follows this exactly.
 */
final class ShortRideUndoGuard {
    /** How long after the bar appears its Undo ignores taps. */
    static final long GUARD_MS = 500;
    /** The hold trace keeps this many notes. */
    static final int TRACE_SIZE = 8;

    private ShortRideUndoGuard() {}

    /** A bar shown again late in its time still shows this long after its fresh guard ends (#1080 F02). */
    static final long AFTER_GUARD_MS = 1_500;

    /** Whether a tap sinceShownMs after the bar appeared counts: from GUARD_MS on (a negative age, a clock oddity, doesn't). */
    static boolean accepts(long sinceShownMs) { return sinceShownMs >= GUARD_MS; }

    /**
     * Whether an Undo counts: an assistive one (TalkBack's or VoiceOver's activation, Switch Access) always does, since it
     * needs the button focused first and so is never the stray tap the guard is for (#1080 F01); touch and keys need the guard.
     */
    static boolean accepts(long sinceShownMs, boolean assistive) { return assistive || accepts(sinceShownMs); }

    /**
     * When a bar that appears at shownMs goes, the bar's time ending at endMs (one clock): endMs, or, for a bar shown again
     * late in its time (a recreation, riding mode opened over it), AFTER_GUARD_MS after its fresh guard, so it always has a
     * moment that takes a tap (#1080 F02). A bar appearing at or after endMs gets nothing more.
     */
    static long expiry(long endMs, long shownMs) {
        return shownMs >= endMs ? endMs : Math.max(endMs, shownMs + GUARD_MS + AFTER_GUARD_MS);
    }

    /** What an Undo did: ignored inside the guard, restored the ride, or found nothing held to restore. */
    enum Outcome { IGNORED, RESTORED, MISSING }

    /**
     * The hold trace's note for a bar Undo: inside or outside the guard, the wall clock in ms, the ms since the bar
     * appeared, and the outcome. For example "undo.bar.inside 1765400000000 120 ignored". Keys and numbers only, so it
     * adds no English to src (feature-text G1/G8). The notice's Undo isn't traced: its line in ScooterService is pinned
     * word for word by RecordingRulesTest.
     */
    static String note(long wallMs, long sinceShownMs, Outcome outcome) { return note(wallMs, sinceShownMs, false, outcome); }

    /** The same for an assistive Undo, which the guard doesn't apply to: "undo.bar.assist 1765400000000 120 restored". */
    static String note(long wallMs, long sinceShownMs, boolean assistive, Outcome outcome) {
        return (assistive ? "undo.bar.assist" : accepts(sinceShownMs) ? "undo.bar.outside" : "undo.bar.inside")
                + String.format(java.util.Locale.ROOT, " %d %d ", wallMs, sinceShownMs) + outcome.name().toLowerCase(java.util.Locale.ROOT);
    }
}
