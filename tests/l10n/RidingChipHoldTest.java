package com.jjricks.volt;

/**
 * Trace's column: a chip that widened (a value kept past its widest, a ±1000 ft fix) keeps the width it widened at when
 * a chip that follows its value (Odometer from 999.9 to 1000.0 mi at ~400 dp) moves the column to a tighter rung
 * (RidingChipFit.Hold, the council on #500). Widths are synthesized.
 */
public final class RidingChipHoldTest {
    private static int checks;
    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }

    public static void main(String[] args) {
        held();
        column();
        System.out.println("RidingChipHoldTest: " + checks + " checks passed (held at the rung it widened at, reset by a new room, the column's room kept)");
    }

    private static void held() {
        int full = RidingChipFit.FULL, shortNames = RidingChipFit.SHORT_NAMES, tight = RidingChipFit.TIGHT;
        RidingChipFit.Hold hold = new RidingChipFit.Hold();
        check(hold.rung(300, 800, full, false) == full, "nothing widened: the column's rung");
        check(hold.rung(300, 800, tight, false) == tight, "nothing widened: a tighter column is the chip's rung too");
        // Widens at the short-name rung; a follower then moves the column to the tightest one, where the chip's width with
        // the kept value fits the column's base: it keeps the short-name rung's width.
        hold = new RidingChipFit.Hold();
        check(hold.rung(300, 800, shortNames, true) == shortNames, "widened at the short-name rung");
        check(hold.rung(300, 800, tight, false) == shortNames, "a follower's tighter rung: the width it widened at");
        check(hold.rung(300, 800, tight, true) == shortNames, "still wider at the tighter rung: the wider rung's width");
        // The column loosens again (the follower's value shrinks), and widens there: the widest rung it widened at holds.
        check(hold.rung(300, 800, full, true) == full, "widened at a wider rung");
        check(hold.rung(300, 800, tight, false) == full, "held there from then on");
        // A wider column than the held rung's: the column's.
        check(hold.rung(300, 800, full, false) == full, "never tighter than the column");
        // A new room (a fold, a rotation, split screen) fits the column afresh.
        check(hold.rung(260, 700, tight, false) == tight, "a new base and size: no hold");
        check(hold.rung(260, 700, shortNames, true) == shortNames && hold.rung(260, 700, tight, false) == shortNames, "and a new one from there");
        check(hold.rung(260, 720, tight, false) == tight, "a new size alone resets it too");
    }

    /** fitColumn's room for the case: the widened GPS chip's width at each rung, the column's base 300 dp. */
    private static void column() {
        int base = 300, size = 800;
        // GPS with a kept ±1000 ft fix: 340 at the full-name rung, 290 at the tightest (icon name, tight padding).
        int[] gps = new int[RidingChipFit.RUNGS];
        for (int r = 0; r < gps.length; r++) gps[r] = r < RidingChipFit.TIGHT ? 340 : 290;
        RidingChipFit.Hold hold = new RidingChipFit.Hold();
        int before = room(hold, gps, base, size, RidingChipFit.FULL);
        check(before == 340, "widened: the column takes the chip's 340");
        // Odometer 999.9 -> 1000.0 mi moves the column to the tightest rung.
        int after = room(hold, gps, base, size, RidingChipFit.TIGHT);
        check(after == before, "the follower's tighter rung keeps the widened pill's room: " + after + ", was " + before);
        // Without the hold the room fell back to the base (the pill shrank by 40 dp under the rider).
        check(RidingChipFit.columnRoom(base, size, new int[]{gps[RidingChipFit.TIGHT]}) == base, "the width at the tighter rung alone is the base");
    }

    /** fitColumn's steady-chip width: at the column's rung, or the held one's where that's wider. */
    private static int room(RidingChipFit.Hold hold, int[] widths, int base, int size, int rung) {
        int width = widths[rung];
        int held = hold.rung(base, size, rung, width > base);
        if (held < rung) width = Math.max(width, widths[held]);
        return RidingChipFit.columnRoom(base, size, new int[]{width});
    }
}
