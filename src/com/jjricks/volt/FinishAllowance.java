package com.jjricks.volt;

/**
 * finish-v13: the slow finish of a charge, for models with no finish model of their own (every model but the UT5 MAX,
 * whose stock and high-speed references already place it). Pure and Android-free; ChargingEstimate.withFinishAllowance
 * applies it where the time to 100% would otherwise be the current rate's.
 *
 * <p>The current rate (rated or usable capacity over the live current) assumes the charger's full current to 100%. A
 * constant-current, constant-voltage charger holds its current only to its voltage limit, then lets it fade, and the
 * battery gauge does not track that: on the one complete standard-charger charge seen from a GT3 Max (a tester's, Nov
 * 2026), the percent ran ahead above 90% (about twice as fast as below), held at 96% while the charger stayed at full
 * current for about half an hour more and then faded to under half of it, and jumped to 100% in a minute at the end.
 * 90% to 100% took 80 minutes where the current rate showed 60, and at 96% it showed 24 minutes for a one-hour wait,
 * growing as the current faded.
 *
 * <p>The finish here has two parts, from {@link Shape#from} up:
 * <ul>
 *   <li>The rest of the constant-current part: the charge it still takes at the full current ({@link Shape#ccAhFrom}
 *   at {@code from}, {@link Shape#ccAhPerPercent} less for each percent above), at the charge's own full current.
 *   The percent holds while it runs, so the minutes the percent has held its level count it down
 *   (ChargeProgressTracker's levelMinutes; a level not seen being entered counts as just entered, the longer time).</li>
 *   <li>The fade: {@link Shape#fadeMinutes} from when the current falls to {@link #FADE_START} of its full current.
 *   Once it has, the current itself says how far the fade has got: the current falls about exponentially to
 *   {@link Shape#endFraction} of the full current, where the gauge reaches 100%, so the time left is fadeMinutes x
 *   ln(r / endFraction) / ln(FADE_START / endFraction), r the current over the full current. It only counts down as the
 *   current fades: a fading current never reads as more to charge.</li>
 * </ul>
 * Below {@code from}, the bulk keeps the current rate to {@code from}, then the whole finish.
 *
 * <p>The full current is the charge's held peak (ChargeProgressTracker's peakAmps), or the live current when none is
 * known yet (a fade not seen from its start then reads as full current: the longer time); see {@link #fullAmps}.
 *
 * <p>The seed ({@link #GT3_MAX_STOCK}) fits that charge and applies only where its charger plausibly is the one it was
 * learned on: not on the high-speed charger, nor at a full current above {@link #SEED_BAND} times its own. The generic
 * shape ({@link #generic}) covers every other case: no run-ahead (the rest of the rated capacity at full current, as the
 * current rate assumes) and a fade of {@link #GENERIC_FADE_MINUTES} to {@link #GENERIC_END} of the full current, about
 * 1.4 times the seed's and ending lower, so it errs long (90% to 100% on that GT3 Max charge: 100 minutes for 79).
 * Both scale with the live current; neither knows a fast charger's fade, which is likely longer.
 */
public final class FinishAllowance {
    /** The model the seed was learned on. */
    public static final int GT3_MAX = 24182;
    /** The current, as a share of the full current, where the fade starts: below the steps a steady current reads. */
    public static final double FADE_START = .9;
    /** The seed applies to a full current from SEED_LOW to SEED_BAND times its own; above it, the generic shape. */
    public static final double SEED_BAND = 1.25, SEED_LOW = .75;
    /**
     * The generic fade: its minutes, and the share of the full current it ends at, lower than the seed's .45 so the
     * end of an unknown charger's fade reads long rather than over.
     */
    public static final double GENERIC_FADE_MINUTES = 40, GENERIC_END = .3;
    /** How long the current must stay under FADE_START of the full current before it is read as the fade. */
    public static final double FADE_HOLD_MINUTES = 2;
    /** The least a finish shows short of 100%: the gauge's last step still takes a reading or two. */
    public static final double LAST_MINUTE = 1;

    /** A finish: where it starts, the constant-current charge left there, and the fade. */
    public static final class Shape {
        /** The battery percent the finish starts at; the current rate to here, the finish above it. */
        public final double from;
        /** Ampere-hours still taken at full current at {@code from}, and how much less at each percent above it. */
        public final double ccAhFrom, ccAhPerPercent;
        /** Minutes from the fade's start (FADE_START) to 100%, and the share of the full current the fade ends at. */
        public final double fadeMinutes, endFraction;
        /** The full current it was learned at (0 for the generic shape), and whether it is a model's own seed. */
        public final double amps;
        public final boolean seed;
        Shape(double from, double ccAhFrom, double ccAhPerPercent, double fadeMinutes, double endFraction, double amps, boolean seed) {
            this.from = from; this.ccAhFrom = ccAhFrom; this.ccAhPerPercent = ccAhPerPercent;
            this.fadeMinutes = fadeMinutes; this.endFraction = endFraction; this.amps = amps; this.seed = seed;
        }
        /** Ampere-hours still taken at full current at this percent (never below 0). */
        double ccAh(double soc) { return Math.max(0, ccAhFrom - ccAhPerPercent * Math.max(0, soc - from)); }
    }

    /**
     * The GT3 Max on its standard charger, from a tester's full stock-charger charge, Nov 2026 (42% to 100%, complete, no
     * gaps): a full current of 1.27 A; from 90%, 1.09 Ah at that current before the fade (51.7 minutes), 0.063 Ah less
     * for each percent above (96% still had 0.71 Ah, 33.7 minutes, while the percent held there); then 28 minutes of
     * fade, from 90% of the full current to 100% at 45% of it. 90% to 100% took 79 minutes in all.
     */
    public static final Shape GT3_MAX_STOCK = new Shape(90, 1.09, .063, 28, .45, 1.27, true);

    private FinishAllowance() {}

    /** The generic shape for a battery of this rated capacity: 10% of it at full current from 90%, then a 40-minute fade to 30%. */
    public static Shape generic(double ratedAh) {
        return new Shape(90, ratedAh * .10, ratedAh * .01, GENERIC_FADE_MINUTES, GENERIC_END, 0, false);
    }

    /**
     * The shape for this model and charger at this full current: the model's seed where it was learned for this charger
     * (the standard one, or an unknown one, at a full current from SEED_LOW to SEED_BAND times the seed's), else generic.
     * A full current below SEED_LOW may be a fade first seen after a restart; the seed then keeps its own full current
     * ({@link #fullAmps}). Null for the UT5 MAX (its references own the finish) or without a usable rated capacity.
     */
    public static Shape shape(int productId, ChargeSessionStore.Charger charger, double ratedAh, double fullAmps) {
        if (productId == Ut5MaxStockChargeReference.PRODUCT_ID || !(ratedAh > 0) || !Double.isFinite(ratedAh)) return null;
        if (productId == GT3_MAX && charger != ChargeSessionStore.Charger.HIGH_SPEED
                && !(fullAmps > GT3_MAX_STOCK.amps * SEED_BAND)) return GT3_MAX_STOCK;
        return generic(ratedAh);
    }

    /**
     * The full current a finish reads the fade against: the held peak where it is at least the live current, else the
     * live current. ownStart: this charge was watched from its plug-in, or from below the finish's start, so its peak
     * is its own full current, however low (a cold battery's or a weaker charger's). Otherwise (first seen in the
     * finish without its plug-in: a restart or a late look mid-fade, which sees only the faded current) a seed keeps at
     * least its own full current where the peak is under SEED_LOW of it.
     */
    public static double fullAmps(Shape shape, double liveAmps, double peakAmps, boolean ownStart) {
        double full = Double.isFinite(peakAmps) && peakAmps > liveAmps ? peakAmps : liveAmps;
        return shape != null && shape.seed && !ownStart && full < shape.amps * SEED_LOW ? shape.amps : full;
    }

    /** As below, without a fade hold: a current under FADE_START of the full current is the fade at once. */
    public static Double minutes(Shape shape, double soc, double liveAmps, double fullAmps, double levelMinutes) {
        return minutes(shape, soc, liveAmps, fullAmps, levelMinutes, Double.NaN);
    }

    /**
     * Minutes from soc to 100% within the finish (soc at or above shape.from; below it, the whole finish): liveAmps the
     * charge's current, fullAmps its full current (fullAmps), levelMinutes how long the percent has held this level (NaN:
     * counted as 0, just entered). lowMinutes: how long the current has stayed under FADE_START of the full current,
     * counting only time its frames cover (ChargeProgressTracker's lowMinutes, where fullAmps is its peak; NaN: not
     * known). A current under FADE_START is the fade only once it has stayed there FADE_HOLD_MINUTES, so a short dip keeps the
     * constant-current time. Null without a usable current.
     */
    public static Double minutes(Shape shape, double soc, double liveAmps, double fullAmps, double levelMinutes, double lowMinutes) {
        if (shape == null || !(liveAmps > 0) || !(fullAmps > 0) || !Double.isFinite(soc) || !Double.isFinite(liveAmps)
                || !Double.isFinite(fullAmps)) return null;
        if (soc >= 100) return 0d;
        double level = Math.max(shape.from, soc);
        double r = Math.min(1, liveAmps / fullAmps);
        if (soc >= shape.from && r < FADE_START && !(lowMinutes < FADE_HOLD_MINUTES)) return fade(shape, r);
        double held = soc >= shape.from && Double.isFinite(levelMinutes) && levelMinutes > 0 ? levelMinutes : 0;
        double cc = shape.ccAh(level) / fullAmps * 60;
        return shape.fadeMinutes + Math.max(0, cc - held);
    }

    /** The fade's minutes left at r of the full current (below FADE_START), at least LAST_MINUTE. */
    static double fade(Shape shape, double r) {
        if (r <= shape.endFraction) return LAST_MINUTE;
        return Math.max(LAST_MINUTE, shape.fadeMinutes * Math.log(r / shape.endFraction) / Math.log(FADE_START / shape.endFraction));
    }
}
