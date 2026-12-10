package com.jjricks.volt;

/** ShortRideUndoGuard: the 500 ms tap guard and the hold trace's note (the iPhone's ShortRideUndoGuardTests pin the same strings). */
public final class ShortRideUndoGuardTest {
    private static int checks;
    public static void main(String[] args) {
        // The guard: taps before 500 ms are ignored, from 500 ms on they count.
        require(ShortRideUndoGuard.GUARD_MS == 500, "The guard is 500 ms");
        require(!ShortRideUndoGuard.accepts(0), "A tap as the bar appears is ignored");
        require(!ShortRideUndoGuard.accepts(120), "A rapid tap landing on the arriving bar is ignored");
        require(!ShortRideUndoGuard.accepts(499), "Just inside the guard is ignored");
        require(ShortRideUndoGuard.accepts(500), "The boundary counts");
        require(ShortRideUndoGuard.accepts(7_999), "Late in the bar's 8 s still counts");
        require(!ShortRideUndoGuard.accepts(-1), "A negative age (a clock oddity) is not a deliberate tap");
        require(!ShortRideUndoGuard.accepts(Long.MIN_VALUE) && ShortRideUndoGuard.accepts(Long.MAX_VALUE), "The extremes don't overflow");

        // The notes: times and outcome only.
        require(ShortRideUndoGuard.note(1765400000000L, 120, ShortRideUndoGuard.Outcome.IGNORED)
                .equals("undo.bar.inside 1765400000000 120 ignored"), "An ignored tap's note");
        require(ShortRideUndoGuard.note(1765400000000L, 2300, ShortRideUndoGuard.Outcome.RESTORED)
                .equals("undo.bar.outside 1765400000000 2300 restored"), "A restore's note");
        require(ShortRideUndoGuard.note(1765400000000L, 500, ShortRideUndoGuard.Outcome.MISSING)
                .equals("undo.bar.outside 1765400000000 500 missing"), "Nothing held to restore");
        // Assistive activations (TalkBack, Switch Access; VoiceOver on the iPhone) skip the guard (#1080 F01); touch and keys keep it.
        require(ShortRideUndoGuard.accepts(100, true) && ShortRideUndoGuard.accepts(0, true), "An assistive Undo as the bar appears counts");
        require(!ShortRideUndoGuard.accepts(100, false) && ShortRideUndoGuard.accepts(500, false), "Touch and keys keep the guard");
        require(ShortRideUndoGuard.note(1765400000000L, 100, true, ShortRideUndoGuard.Outcome.RESTORED)
                .equals("undo.bar.assist 1765400000000 100 restored"), "An assistive restore's note");
        require(ShortRideUndoGuard.note(1765400000000L, 120, false, ShortRideUndoGuard.Outcome.IGNORED)
                .equals(ShortRideUndoGuard.note(1765400000000L, 120, ShortRideUndoGuard.Outcome.IGNORED)), "A touch's note is the same either way");

        // A bar shown again late in its time (#1080 F02): re-shown at 7.7 s of its 8 s, it stays until 500 + 1500 ms after it
        // appeared, so a tap 600 ms after it appears counts while the bar is still up.
        require(ShortRideUndoGuard.AFTER_GUARD_MS == 1_500, "1.5 s after the guard");
        long end = 8_000, reshown = 7_700, expiry = ShortRideUndoGuard.expiry(end, reshown);
        require(expiry == 9_700, "Re-shown at 7.7 s it goes at 9.7 s: " + expiry);
        require(reshown + 600 < expiry && ShortRideUndoGuard.accepts(600), "A tap 600 ms after the late bar appears counts, the bar still up");
        require(ShortRideUndoGuard.expiry(end, 0) == 8_000 && ShortRideUndoGuard.expiry(end, 6_000) == 8_000, "Shown with 2 s or more left: its time as it was");
        require(ShortRideUndoGuard.expiry(end, 6_001) == 8_001, "Just under 2 s left: a moment more");
        require(ShortRideUndoGuard.expiry(end, 8_000) == 8_000 && ShortRideUndoGuard.expiry(end, 9_000) == 8_000, "Appearing when its time is up: nothing more");
        require(ShortRideUndoGuard.expiry(9_700, 9_000) == 11_000, "Shown again inside a moment it was given: another one");
        require(ShortRideUndoGuard.TRACE_SIZE == 8, "The trace keeps the last 8, as the iPhone's holdTrace");
        System.out.println("ShortRideUndoGuardTest: " + checks + " checks passed");
    }
    private static void require(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }
}
