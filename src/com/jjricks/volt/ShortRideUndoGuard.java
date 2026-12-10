package com.jjricks.volt;

/**
 * The short-ride bar's tap guard (owner, Dec 10 2026): the bar slides in where the rider's finger may already be tapping
 * (rapid Lock taps kept a 25 s, 0.0 mi ride on his iPhone), so its Undo ignores taps for {@link #GUARD_MS} after the bar
 * appears. The bar still shows for its full time, so a deliberate Undo after the guard works as before. A tap counts
 * when it activates (the finger lifts, TalkBack's double-tap, a key), since every way in arrives as the same click.
 * Each bar Undo, taken or ignored, leaves a {@link #note} in the hold trace for diagnostics: times and outcome only.
 * The iPhone's RideController.undoTapped follows this exactly.
 */
final class ShortRideUndoGuard {
    /** How long after the bar appears its Undo ignores taps. */
    static final long GUARD_MS = 500;
    /** The hold trace keeps this many notes. */
    static final int TRACE_SIZE = 8;

    private ShortRideUndoGuard() {}

    /** Whether a tap sinceShownMs after the bar appeared counts: from GUARD_MS on (a negative age, a clock oddity, doesn't). */
    static boolean accepts(long sinceShownMs) { return sinceShownMs >= GUARD_MS; }

    /** What an Undo did: ignored inside the guard, restored the ride, or found nothing held to restore. */
    enum Outcome { IGNORED, RESTORED, MISSING }

    /**
     * The hold trace's note for a bar Undo: inside or outside the guard, the wall clock in ms, the ms since the bar
     * appeared, and the outcome. For example "undo.bar.inside 1765400000000 120 ignored". Keys and numbers only, so it
     * adds no English to src (feature-text G1/G8). The notice's Undo isn't traced: its line in ScooterService is pinned
     * word for word by RecordingRulesTest.
     */
    static String note(long wallMs, long sinceShownMs, Outcome outcome) {
        return (accepts(sinceShownMs) ? "undo.bar.outside" : "undo.bar.inside") + String.format(java.util.Locale.ROOT, " %d %d ", wallMs, sinceShownMs)
                + outcome.name().toLowerCase(java.util.Locale.ROOT);
    }
}
