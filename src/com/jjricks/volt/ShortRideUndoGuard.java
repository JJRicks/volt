package com.jjricks.volt;

/**
 * The short-ride bar's tap guard (owner, Dec 10 2026): the bar slides in where the rider's finger may already be tapping
 * (rapid Lock taps kept a 25 s, 0.0 mi ride on his iPhone), so its Undo ignores taps for {@link #GUARD_MS} after the bar
 * appears. The bar still shows for its full time, so a deliberate Undo after the guard works as before. A tap counts
 * when it activates (the finger lifts, TalkBack's double-tap, a key), since every way in arrives as the same click.
 * Each Undo, taken or ignored, leaves a {@link #note} in the hold trace for diagnostics: times and outcome only.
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
     * The hold trace's note for an Undo at wallMs: from the bar sinceShownMs after it appeared (inside or outside the
     * guard), or from the notice (sinceShownMs < 0), and its outcome. For example
     * "undo wall=1765400000000 bar+120ms inside guard: ignored".
     */
    static String note(long wallMs, long sinceShownMs, Outcome outcome) {
        StringBuilder s = new StringBuilder("undo").append(" wall=").append(wallMs);
        if (sinceShownMs < 0) s.append(" notice:");
        else s.append(" bar+").append(sinceShownMs).append("ms ").append(accepts(sinceShownMs) ? "outside" : "inside").append(" guard:");
        return s.append(' ').append(outcome.name().toLowerCase(java.util.Locale.ROOT)).toString();
    }
}
