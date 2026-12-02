package com.jjricks.volt;

/**
 * The riding totals tiles' narrow-label ladder (RideTotalsView): the rungs from the widest layout down, and which one a
 * width takes. Plain Java with no Android, so tests/RideTotalsTest runs it.
 */
final class RideTotalsLadder {
    private RideTotalsLadder() {}

    /** A rung: {columns, short labels, ride count and time on two lines, miles above kilometres}. */
    static final int COLUMNS = 0, SHORT_LABELS = 1, TWO_LINES = 2, STACKED = 3;
    static final int[][] RUNGS = {{4, 0, 0, 0}, {4, 1, 1, 0}, {2, 0, 0, 0}, {2, 0, 1, 0}, {2, 0, 0, 1}, {2, 0, 1, 1}, {2, 1, 1, 1},
            {1, 0, 0, 0}, {1, 0, 1, 0}, {1, 0, 0, 1}, {1, 0, 1, 1}};

    /** Whether every tile fits its column at a rung. */
    interface Fits { boolean at(int[] rung); }

    /** The rung chosen, and whether no rung fitted (the tiles' text then wraps between words instead of being cut). */
    static final class Choice {
        final int rung;
        final boolean wrap;
        Choice(int rung, boolean wrap) { this.rung = rung; this.wrap = wrap; }
        int[] rung() { return RUNGS[rung]; }
    }

    /**
     * The first rung that fits. A rider with one unit never gets the stacked (both units) rungs. When none fits (a split
     * window a couple of hundred dp wide at the largest text), the last rung this rider can have, one tile per row, and
     * the text wraps between words there rather than being cut (#662 review F05, F06).
     */
    static Choice choose(boolean dual, Fits fits) {
        int last = 0;
        for (int i = 0; i < RUNGS.length; i++) {
            if (RUNGS[i][STACKED] == 1 && !dual) continue;
            if (fits.at(RUNGS[i])) return new Choice(i, false);
            last = i;
        }
        return new Choice(last, true);
    }
}
