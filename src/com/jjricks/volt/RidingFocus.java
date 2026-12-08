package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/**
 * The Focus frame's choices in riding mode (riding-mode plan, owner Q10: Focus is the first frame),
 * kept Android-free so plain JVM tests run them: the arrangement, which cells show, the connection
 * state, what the range spot shows, battery segments and stopwatch digits. Riding mode only reads;
 * nothing here can send a scooter command, and there is no lock state (owner, Q16).
 */
final class RidingFocus {
    private RidingFocus() {}

    /** Text scale (Volt's text size times the system font scale) treated as large text. */
    static final float LARGE_TEXT = 1.3f;
    /** A wide window this tall keeps the stacked phone arrangement at large text (the plan's rule). */
    static final int STACKED_MIN_HEIGHT_DP = 560;
    /** The battery row: one wide cell with its segment bar. */
    static final String BATTERY_ROW = "tile_1";
    /** The bottom row, in order: trip, ride time and battery temperature (owner's Focus tweak). */
    static final List<String> BOTTOM_ROW = Collections.unmodifiableList(Arrays.asList("tile_2", "tile_3", "tile_4"));
    /** The bottom row's cell dropped at large text, so the others keep their full size. */
    static final String DROPPED_AT_LARGE_TEXT = "tile_3";
    static final int SEGMENTS = 10;
    /** The RIDE button keeps its word while it takes at most this share of Home's header row. */
    static final float RIDE_LABEL_SHARE = .34f;
    static final double KM_PER_MI = 1.609344;

    static boolean largeText(float textScale) { return textScale >= LARGE_TEXT - 1e-4f; }

    /**
     * Speed beside the readings (landscape, a wide or unfolded window) when the window is wider than
     * tall. Wide plus large text keeps the stacked phone arrangement when the window is tall enough.
     */
    static boolean sideBySide(int widthDp, int heightDp, boolean largeText) {
        if (widthDp <= heightDp) return false;
        return !(largeText && heightDp >= STACKED_MIN_HEIGHT_DP);
    }

    /** Labels grow with the text size up to this; a short side-by-side window (a phone sideways) caps them lower. */
    static final float LABEL_CAP = 1.4f, SHORT_LABEL_CAP = 1.15f;
    /** Below this height a side-by-side window is short. */
    static final int SHORT_HEIGHT_DP = 420;

    /** How far labels grow with the text size, so a short window's numbers keep their height. */
    static float labelCap(boolean sideBySide, int heightDp) {
        return sideBySide && heightDp < SHORT_HEIGHT_DP ? SHORT_LABEL_CAP : LABEL_CAP;
    }

    /** The bottom row's spots at this text size. */
    static List<String> bottomRow(boolean largeText) {
        List<String> out = new ArrayList<>(BOTTOM_ROW);
        if (largeText) out.remove(DROPPED_AT_LARGE_TEXT);
        return out;
    }

    /**
     * How a battery reading's gauge sits in a spot: segments beside the number in the wide reading rows,
     * a strip of segments under the big number, a thin bar under a small tile's number.
     */
    enum Gauge { BESIDE, STRIP_BELOW, BAR_BELOW }

    static final int BESIDE_GAP_DP = 14, SEGMENTS_HEIGHT_DP = 34, STRIP_HEIGHT_DP = 18, BAR_HEIGHT_DP = 8, BELOW_GAP_DP = 6;
    /** The segments' share of a row beside the number, whose own weight is 1. */
    static final float SEGMENTS_WEIGHT = 1.15f;
    /** Beside the segments the number keeps at least this size; narrower than that the segments go. */
    static final float BESIDE_MIN_NUMBER_DP = 60;
    /** The number beside the segments needs at least this height; shorter than the segments' own 34 dp they clip a little, as they always have. */
    static final float BESIDE_MIN_HEIGHT_DP = 26;
    /** A bar or strip under the number may cost it at most this share of its size. */
    static final float BELOW_KEEP_SHARE = .9f;
    /** A bar or strip under the number needs at least this much width to read as one. */
    static final float BELOW_MIN_WIDTH_DP = 48;

    /** The gauge for a spot: the two wide rows get segments beside, the big number a strip, the others a bar. */
    static Gauge gaugeFor(String spot) {
        if ("highlight".equals(spot) || BATTERY_ROW.equals(spot)) return Gauge.BESIDE;
        return "big".equals(spot) ? Gauge.STRIP_BELOW : Gauge.BAR_BELOW;
    }

    /** A number's largest size in dp for a box, by the widths and heights it needs per dp of size. */
    private static float numberSize(float boxWidth, float boxHeight, float maxDp, float widthEm, float heightEm) {
        return Math.max(0, Math.min(maxDp, Math.min(boxWidth / widthEm, (boxHeight - 4) / heightEm)));
    }

    /**
     * Whether a battery gauge fits beside or under the number in the space the number would have alone.
     * The number wins: the gauge goes rather than cost the number more than a tenth of its size (under), or leave it small (beside). Widths and heights are in dp.
     * The answer is stable: a box that gets a gauge under its number still gets it when measured again with the gauge shown
     * (the number keeps a positive height, so its box adds back to the same size), and beside the box is the row, which the
     * gauge doesn't change.
     *
     * @param widthEm the reference reading's width per dp of number size
     * @param heightEm its height per dp of number size
     */
    static boolean gaugeFits(Gauge gauge, float boxWidth, float boxHeight, float maxDp, float widthEm, float heightEm) {
        if (boxWidth <= 0 || boxHeight <= 0 || widthEm <= 0 || heightEm <= 0) return false;
        if (gauge == Gauge.BESIDE) {
            float number = (boxWidth - BESIDE_GAP_DP) / (1 + SEGMENTS_WEIGHT);
            return boxHeight >= BESIDE_MIN_HEIGHT_DP && number / widthEm >= BESIDE_MIN_NUMBER_DP;
        }
        if (boxWidth < BELOW_MIN_WIDTH_DP) return false;
        float below = belowDp(gauge);
        // A box no taller than the gauge and its gap, or one with no room for a number at all, keeps no gauge: the number
        // would measure at zero, and a zero-height number can't tell onMeasure how tall its box really was.
        if (boxHeight <= below) return false;
        float alone = numberSize(boxWidth, boxHeight, maxDp, widthEm, heightEm);
        return alone > 0 && numberSize(boxWidth, boxHeight - below, maxDp, widthEm, heightEm) >= BELOW_KEEP_SHARE * alone;
    }

    /** The height in dp a gauge under the number takes from it, gap included; 0 beside. */
    static float belowDp(Gauge gauge) {
        if (gauge == Gauge.BESIDE) return 0;
        return (gauge == Gauge.STRIP_BELOW ? STRIP_HEIGHT_DP : BAR_HEIGHT_DP) + BELOW_GAP_DP;
    }

    /** The status pill's connection state. */
    enum Link { CONNECTED, RECONNECTING, NOT_CONNECTED }

    /**
     * Connected while the scooter's readings are current; Reconnecting while the link is up or being
     * re-made (the service's own reconnect does the work); otherwise Not connected.
     */
    static Link link(boolean ready, boolean reconnecting) {
        return ready ? Link.CONNECTED : reconnecting ? Link.RECONNECTING : Link.NOT_CONNECTED;
    }

    /**
     * Whether the status pill says Scooter off: a ready link to a scooter switched off but answering (BleController.scooterOff),
     * which Home and the connection details say too. Never a green Connected then.
     */
    static boolean showsOff(Link link, boolean switchedOff) { return link == Link.CONNECTED && switchedOff; }

    /** Filled battery segments: 72 % fills 7 of 10; any charge above zero lights at least one. */
    static int segments(double percent) {
        if (!Double.isFinite(percent) || percent <= 0) return 0;
        return (int) Math.max(1, Math.min(SEGMENTS, Math.round(percent / (100.0 / SEGMENTS))));
    }

    /** One tick when the battery drops into a lower band (amber below 30 %, red below 15 %), never on the way up. */
    static boolean droppedBand(RidingValues.Band before, RidingValues.Band now) {
        return before != null && now != null && now.ordinal() > before.ordinal();
    }

    /** A stopwatch's digits, {hours, minutes, seconds}: hours is 0 under an hour. */
    static long[] clock(long ms) {
        long s = Math.max(0, ms) / 1000;
        return new long[]{s / 3600, s >= 3600 ? s % 3600 / 60 : s / 60, s % 60};
    }

    /** A stopwatch time, "12:48" or "1:02:48", in the app language's digits. */
    static String clockText(long ms) {
        long[] c = clock(ms);
        return c[0] > 0 ? T.ridingClockHours(Fmt.integer(c[0]), two(c[1]), two(c[2])) : T.ridingClockMinutes(Fmt.integer(c[1]), two(c[2]));
    }
    private static String two(long n) { return n < 10 ? Fmt.integer(0) + Fmt.integer(n) : Fmt.integer(n); }

    /** A value rounded to tenths, as {whole, tenth}: 18.96 is {19, 0}, never {18, 10}. */
    static long[] tenths(double value) {
        long t = Math.round(Math.abs(value) * 10);
        return new long[]{t / 10, t % 10};
    }

    /** Whether the RIDE button shows its word, or only the speedometer in its red disc. */
    static boolean rideLabelFits(float labelledWidthPx, float headerWidthPx) {
        return headerWidthPx > 0 && labelledWidthPx <= RIDE_LABEL_SHARE * headerWidthPx;
    }

    /** km in the rider's distance unit: miles for "mi" and "dual", km for "km". */
    static double distance(double km, String units) { return "km".equals(units) ? km : km / KM_PER_MI; }

    /** What the range spot shows. */
    enum RangeKind {
        /** Volt's Range at this pace (live range). */
        AT_PACE,
        /** Volt's estimate from past rides, while there's no live energy model: approximate, whole numbers. */
        VOLT,
        /** The scooter's own estimate, labelled as the scooter's. */
        SCOOTER,
        /** The battery is nearly flat: words, no number. */
        ALMOST_EMPTY,
        /** Nothing to show yet. */
        NONE
    }

    static final class Range {
        final RangeKind kind;
        /** In the rider's distance unit; null for ALMOST_EMPTY and NONE. */
        final Double value;
        final int decimals;
        final boolean approx, amber, dim;
        Range(RangeKind kind, Double value, int decimals, boolean approx, boolean amber, boolean dim) {
            this.kind = kind; this.value = value; this.decimals = decimals; this.approx = approx; this.amber = amber; this.dim = dim;
        }
    }

    /**
     * The range spot for its chosen content (Range at this pace is the default, owner Q25 A). When Volt
     * has no live energy model for this scooter, Range at this pace falls back to Volt's distance
     * estimate when there is one, then to the scooter's own estimate, labelled as the scooter's.
     *
     * @param live the live-range readout, or null before it has run
     * @param scooterKm the scooter's remaining range, or null
     * @param scooterStale true when that reading is older than its interval allows
     */
    static Range range(String content, RangeReadout.Value live, Double scooterKm, boolean scooterStale, String units) {
        return range(content, live, scooterKm, scooterStale, null, null, false, false, units);
    }

    /**
     * As above, with Volt's learned range for the Volt's range content.
     *
     * @param learnedKm the learned model's remaining km at this battery reading (past rides, not this ride's pace), or null
     * @param batteryPercent the battery reading it was taken at, or null
     * @param batteryStale true when that reading is older than its interval allows
     */
    static Range range(String content, RangeReadout.Value live, Double scooterKm, boolean scooterStale,
            Double learnedKm, Double batteryPercent, boolean batteryStale, String units) {
        return range(content, live, scooterKm, scooterStale, learnedKm, batteryPercent, batteryStale, false, units);
    }

    /**
     * As above. Range at this pace shows a dash until this ride's pace is known (owner, 2.0.5): not the
     * learned prior's figure, which opened riding mode up to ~2.5 times too high near a standstill, and not
     * the scooter's own range. The pace is known once the estimator has stopped settling (30 s ridden at
     * pace, with this ride over half the energy-per-km memory); from then on the number stays until the
     * ride resets (charging, ten minutes without readings), so it never flickers back to a dash.
     *
     * @param paceModel Range at this pace runs, or is about to run, on Volt's live energy model
     *                  (RidingSession.paceModel): the scooter's range is no stand-in for it, even before
     *                  the first battery reading or while the learned prior is on its way
     */
    static Range range(String content, RangeReadout.Value live, Double scooterKm, boolean scooterStale,
            Double learnedKm, Double batteryPercent, boolean batteryStale, boolean paceModel, String units) {
        if (RidingLayout.RANGE_SCOOTER.equals(content)) return scooter(scooterKm, scooterStale, units);
        if (RidingLayout.RANGE_VOLT.equals(content)) return volt(learnedKm, batteryPercent, batteryStale, units);
        if (live != null) {
            switch (live.state) {
                case ALMOST_EMPTY: return new Range(RangeKind.ALMOST_EMPTY, null, 0, false, true, live.stale);
                case LIVE: case SETTLING: case LOW:
                    // Settling, the number is the learned prior's, not this ride's pace: a dash, never a stand-in.
                    if (live.state == RangeReadout.State.SETTLING || live.settling) return none();
                    if (live.primary != null)
                        return new Range(RangeKind.AT_PACE, live.primary, live.decimals, live.approx, live.amber, live.held || live.stale);
                    break;
                case NO_HISTORY:
                    if (live.primary != null) return new Range(RangeKind.VOLT, live.primary, 0, true, false, live.stale);
                    break;
                default: break;
            }
        }
        return paceModel ? none() : scooter(scooterKm, scooterStale, units);
    }

    /**
     * The range spot as riding mode shows it (owner, Dec 7 2026): Range at this pace is never a silent stand-in for the
     * scooter's own range, which stays a choice of its own in the picker (RANGE_SCOOTER). Without Volt's live energy
     * model it keeps its name over a greyed dash, with a "?" that says why (RangeLearning), or shows Volt's approximate
     * distance estimate where there is one, as before. range() with paceModel false still answers with the scooter's
     * range for callers that want that fallback; riding mode no longer does.
     */
    static Range shown(String content, RangeReadout.Value live, Double scooterKm, boolean scooterStale,
            Double learnedKm, Double batteryPercent, boolean batteryStale, String units) {
        return range(content, live, scooterKm, scooterStale, learnedKm, batteryPercent, batteryStale, true, units);
    }

    private static Range none() { return new Range(RangeKind.NONE, null, 0, false, false, false); }

    /**
     * Volt's range: the learned model's remaining range from past rides at this battery reading, as an
     * approximate whole number. Never this ride's pace and never the scooter's own estimate; without a
     * learned result or a battery reading it shows nothing.
     */
    private static Range volt(Double learnedKm, Double batteryPercent, boolean stale, String units) {
        if (batteryPercent == null || learnedKm == null || !Double.isFinite(learnedKm) || learnedKm < 0)
            return new Range(RangeKind.NONE, null, 0, false, false, false);
        if (batteryPercent < RangeReadout.EMPTY_PERCENT) return new Range(RangeKind.ALMOST_EMPTY, null, 0, false, true, stale);
        return new Range(RangeKind.VOLT, (double) Math.round(distance(learnedKm, units)), 0, true, false, stale);
    }

    private static Range scooter(Double km, boolean stale, String units) {
        if (km == null || !Double.isFinite(km) || km < 0) return new Range(RangeKind.NONE, null, 0, false, false, false);
        return new Range(RangeKind.SCOOTER, (double) Math.round(distance(km, units)), 0, false, false, stale);
    }

    /**
     * Every kind range() can give a range content, as riding mode's steady chips size it (they reserve room and names for
     * these alone). Scooter's range is the scooter's figure or nothing, never "Almost empty"; Volt's range is Volt's
     * figure, "Almost empty" or nothing, never the scooter's; Range at this pace can be any of them. Reserving a state a
     * content never shows dropped another chip for the whole ride (the council on #493: Scooter's range and "Almost empty").
     */
    static List<RangeKind> kinds(String content) {
        if (RidingLayout.RANGE_SCOOTER.equals(content)) return Arrays.asList(RangeKind.SCOOTER, RangeKind.NONE);
        if (RidingLayout.RANGE_VOLT.equals(content)) return Arrays.asList(RangeKind.VOLT, RangeKind.ALMOST_EMPTY, RangeKind.NONE);
        return Arrays.asList(RangeKind.values());
    }

    /**
     * The range content whose names a reading carries: a chosen source keeps its own name with no reading, and Range at
     * this pace names the estimate it fell back to (the scooter's or Volt's).
     */
    static String namedAs(String content, RangeKind kind) {
        if (kind == RangeKind.SCOOTER || RidingLayout.RANGE_SCOOTER.equals(content)) return RidingLayout.RANGE_SCOOTER;
        if (kind == RangeKind.VOLT || RidingLayout.RANGE_VOLT.equals(content)) return RidingLayout.RANGE_VOLT;
        return RidingLayout.RANGE_AT_PACE;
    }
}
