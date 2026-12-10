package com.jjricks.volt;

import java.util.ArrayDeque;
import java.util.Locale;

/**
 * Faster live readings' automatic check (2.0.8; the owner, Dec 8 2026: "on by default on verified models, and an automatic
 * check that turns it on automatically on all models"). On a scooter whose family isn't verified by hand
 * (ModelRegistry.rideReadSpeed), Volt asks for the ride read (0x71) and the battery read (0x72) while riding mode is
 * on screen (VERIFY_PERIOD_MS each, through FastSpeedReads' loop and its pauses and stops), shows nothing from them, and
 * compares what they say with the scooter's own once-a-second reports: the ride report's speed (0x91/0x92) for 0x71 and the
 * status report's voltage and current (0x90) for 0x72. Each answer is held until the next report lands and judged against
 * the two reports either side of it. Speed and power are judged separately, per scooter (profile), and the result is kept on
 * this phone only (PREFIX + profile id; never backed up): VERIFIED turns that reading's faster display on for the scooter,
 * FAILED keeps it off until the app's version changes. Only reads Volt already sends; never another opcode.
 *
 * Speed (round 1 of review, Dec 9 2026): an answer is judged only where two steady reports bracket it: it was asked after
 * one 0x92 report landed and landed before the next, and those two and the report before them are at HIGH_KMH or more,
 * each within STEADY_KMH of the last. It agrees when within CLOSE_KMH of the band the two span. Everything else (hard
 * launches and braking, stops, answers that straddle a report) isn't judged at all, so hard riding can't fail a good byte,
 * and no single answer is a verdict.
 * VERIFIED needs SPEED_SHARE agreeing over SAMPLES judged answers AND agreeing answers at LEVELS distinct speed levels
 * (LEVEL_KMH wide: the answers must follow real changes of speed). A constant byte can only ever agree at one value per
 * 25.6 km/h band (e.g. 87: 8.7, 34.3, 59.9 km/h), so it never reaches LEVELS; at other cruises its answers don't fit
 * (the reads' disagreements, judged the same way) and it FAILS SPREAD.
 * Slow scooters (Dec 9 2026): judged answers sit at 7 km/h or more, so one that never reads 20 km/h (a 20 km/h-limited
 * model, an Eco cap, a slow rider) has only 3 levels and could never VERIFY. The levels may instead be SLOW_LEVELS fine
 * levels on one link (FINE_KMH wide, under FINE_BINS x FINE_KMH = 25 km/h), the lowest and highest SLOW_SPAN_KMH or more
 * apart, from answers within FINE_CLOSE_KMH of the reports' band. Levels are the answers' own unwrapped values (wire +
 * 25.6 x k) and the fine range is narrower than one wrap, so a constant byte has one value there: one fine level, never
 * more. Any byte at one steady speed (reports within +-0.5 km/h) keeps its tight answers inside 3 km/h, under
 * SLOW_SPAN_KMH: the answers must follow a real change of speed here too. Fine levels aren't stored (the record and its
 * diagnostics shape stay as they were): one ride has to show them.
 * Either way, the levels count only once the byte has also followed the speed DOWN on that link (review of #1017 at
 * 20304192, P2): one tight agreeing answer whose fine level is DESCENT_KMH or more under an earlier tight agreeing
 * answer's, in the same WRAP_KMH band. A byte that only ever rises (a trip maximum) climbs through the levels as the rider
 * speeds up, then agrees with any speed up to CLOSE_KMH under it (the watch would never strike it) and, past a wrap,
 * wherever its wrapped value aliases. Its decoded value in one band only falls when the maximum passes that band's top,
 * and a report or an answer there starts that band's peak over: between those, a trip maximum's values in a band never
 * fall. Not stored either.
 * The descent also has to come inside one moving segment and in time order (review of #1017 at fa0bcddb, P3s): a report
 * under MOVING_KMH, or a 0x71 answer reading under it at the band nearest the latest report (sure of its band or not: a
 * short stop can hide between reports a second apart, not from answers three times as often), starts every band's peak
 * over, so a byte holding the highest speed since the last stop (it falls at every stop, never while moving) can't take a
 * later lap's lower top as its descent; and an answer asked before its band's peak was last started over (judged after a
 * newer answer passed the band's top) never sets that peak or counts as the descent.
 * Power: 0x72 is fresher than the reports between them (its current led the next report by up to 25 A on throttle
 * changes), so its answer is judged against the band the two reports span: voltage within VOLT_MARGIN_V, current within
 * AMP_MARGIN_A of it. Only loaded answers count (either report at HIGH_AMPS or more): parked time adds nothing. On the
 * owner's captures 99.4% of the voltages and 98.8% of the currents of moving answers sat in it. Passes with POWER_SHARE
 * in the band over SAMPLES loaded answers. Power answers on a link with no 0x90 report carrying power are not judged.
 * A stop of the reads (LAYOUT, REFUSED) fails a reading still being verified; a DISAGREES stop only ends that reading on
 * the link (its disagreements were already judged as samples). Replayed through this class, the owner's riding captures
 * VERIFY speed and power; the walking-pace capture stays UNKNOWN.
 * After VERIFIED the same judgement keeps watching each link (Link): fewer than WATCH_SHARE agreeing over the last
 * WATCH_WINDOW judged answers, or the reads' DISAGREES stop, stops that reading's faster display for the link and counts
 * a strike; STRIKES_TO_DEMOTE strikes in a row (no clean link between them) demote it to FAILED. Pure Java.
 */
final class FastVerify {
    /** app_settings, + profile id: this phone's verdict for that scooter (Record.encode()). Device-only. */
    static final String PREFIX = "faster_verify_";
    /**
     * Each read's pace while verifying: the showing pace (FastSpeedReads.PERIOD_MS). At 1 s, #996's final unwrap finds one
     * band for barely half the answers (two fit a second's window), and the owner's real rides took 8 minutes, or didn't
     * VERIFY at all in 2, against 44 s and 93 s at this pace (local replay, Dec 8 2026).
     */
    static final long VERIFY_PERIOD_MS = FastSpeedReads.PERIOD_MS;
    /** An answer is judged only between two reports at most this far apart (they come about once a second). */
    static final long REPORT_GAP_MS = 2500;
    /** Answers waiting for the next report, at most. */
    static final int PENDING_MAX = 16;
    static final int SAMPLES = 60, HIGH_SAMPLES = 20;
    /**
     * A speed answer is judged only between two reports that, with the report before them, are all at HIGH_KMH or more and
     * each within STEADY_KMH of the one before (about a second apart: under 8 km/h/s). The third report keeps out the
     * turn of a stop-and-go or a launch-and-brake between two reports that happen to read alike.
     */
    static final double HIGH_KMH = 10, STEADY_KMH = 8, CLOSE_KMH = 3, SPEED_SHARE = 0.90;
    /** Speed levels: agreeing answers in this many LEVEL_KMH-wide bins, LEVEL_SAMPLES each, before speed can VERIFY. */
    static final double LEVEL_KMH = 5;
    static final int LEVELS = 4, LEVEL_SAMPLES = 3, LEVEL_BINS = 30;
    /**
     * Slow scooters' second way to the levels, per link: answers within FINE_CLOSE_KMH of the band (LEVEL_SAMPLES each) in
     * SLOW_LEVELS distinct FINE_KMH-wide fine levels under FINE_BINS x FINE_KMH, the lowest and highest SLOW_SPAN_KMH or
     * more apart. FINE_BINS x FINE_KMH stays under FastSpeedReads.WRAP_KMH (a constant byte has one fine level at most),
     * and SLOW_SPAN_KMH over 2 x FINE_CLOSE_KMH + 1 (one steady speed can't span it).
     */
    static final double FINE_KMH = 1, FINE_CLOSE_KMH = 1, SLOW_SPAN_KMH = 4;
    /**
     * Both ways also need a descent: one tight agreeing answer whose fine level (DESCENT_BINS of them, FINE_KMH wide) is this
     * far or more under an earlier tight agreeing answer's on the link, in the same FastSpeedReads.WRAP_KMH band.
     */
    static final double DESCENT_KMH = 2;
    /**
     * A report or answer under this (a stop, or slow enough that one can't be told from a stop between reads) ends the moving
     * segment: the descent's peak starts over in every band. The judged answers' own floor (HIGH_KMH).
     */
    static final double MOVING_KMH = HIGH_KMH;
    static final int DESCENT_BINS = (int) (LEVEL_BINS * LEVEL_KMH / FINE_KMH);
    static final int FINE_BINS = 25, SLOW_LEVELS = 4;
    static final double HIGH_AMPS = 5, VOLT_MARGIN_V = 0.5, AMP_MARGIN_A = 3, POWER_SHARE = 0.90;
    static final int WATCH_WINDOW = 20, STRIKES_TO_DEMOTE = 2;
    static final double WATCH_SHARE = 0.8;
    /** A link that checked this many answers with no strike clears the strikes. */
    static final int CLEAN_LINK = SAMPLES;

    enum State { UNKNOWN, VERIFYING, VERIFIED, FAILED }
    /** Why a reading FAILED (NONE otherwise). Stored by ordinal: only ever add at the end. */
    enum Why { NONE, LAYOUT, REFUSED, DISAGREES, SPREAD, NO_REPORT, DEMOTED }

    /** One reading's (speed or power) verdict and its running counts, as stored. */
    static final class Channel {
        State state = State.UNKNOWN;
        Why why = Why.NONE;
        /** Answers judged, those at speed or load (HIGH_*), those that agreed; strikes since the last clean link. */
        int samples, high, close, strikes;
        /** Speed only: the LEVEL_KMH bins (bit i: i x LEVEL_KMH km/h) holding LEVEL_SAMPLES agreeing answers so far. */
        int levels;

        boolean verified() { return state == State.VERIFIED; }
        boolean failed() { return state == State.FAILED; }
        /** Whether this reading still needs verifying (reads at the slow pace, shows nothing). */
        boolean open() { return state == State.UNKNOWN || state == State.VERIFYING; }
        void fail(Why why) { state = State.FAILED; this.why = why; }
        /** The distinct levels so far (bits of levels). */
        int levelCount() { return Integer.bitCount(levels & ((1 << LEVEL_BINS) - 1)); }
        /**
         * One judged answer: high (at speed or load), close (agreed). needLevels: VERIFIED also needs the link's descent and
         * LEVELS levels, or the link's fine levels (fine: bit i, i x FINE_KMH km/h) passing slowLevels (speed).
         * Never a verdict from one answer: SPREAD only once SAMPLES are judged and fewer than the share agreed.
         */
        void judged(boolean high, boolean close, double share, boolean needLevels, int fine, boolean descended) {
            if (!open()) return;
            state = State.VERIFYING;
            samples = Math.min(samples + 1, 999_999);
            if (high) this.high = Math.min(this.high + 1, 999_999);
            if (close) this.close = Math.min(this.close + 1, 999_999);
            if (samples >= SAMPLES && this.high >= HIGH_SAMPLES) {
                if (this.close < share * samples) fail(Why.SPREAD);
                else if (!needLevels || descended && (levelCount() >= LEVELS || slowLevels(fine))) { state = State.VERIFIED; strikes = 0; }
            }
        }
        /** Whether fine levels (bit i: i x FINE_KMH km/h) pass the slow way: SLOW_LEVELS, lowest to highest SLOW_SPAN_KMH or more. */
        static boolean slowLevels(int fine) {
            int f = fine & ((1 << FINE_BINS) - 1);
            if (Integer.bitCount(f) < SLOW_LEVELS) return false;
            return (31 - Integer.numberOfLeadingZeros(f) - Integer.numberOfTrailingZeros(f)) * FINE_KMH >= SLOW_SPAN_KMH;
        }
        /** "verified", "verifying 23/60", "failed layout": the connection activity's words (English, diagnostic). */
        String text() {
            String s = state.name().toLowerCase(Locale.ROOT);
            if (state == State.VERIFYING) return s + " " + samples + "/" + SAMPLES + " (" + high + " high, " + levelCount() + " levels)";
            if (state == State.FAILED) return s + " " + why.name().toLowerCase(Locale.ROOT);
            return s;
        }
        int code() { return state == State.FAILED ? 3 + Math.max(0, why.ordinal() - 1) : state.ordinal(); }
        static Channel of(int code, int samples, int high, int close, int strikes, int levels) {
            Channel c = new Channel();
            if (code >= 3 && code - 2 < Why.values().length) { c.state = State.FAILED; c.why = Why.values()[code - 2]; }
            else if (code == 1 || code == 2) c.state = State.values()[code];
            if (c.state == State.VERIFYING || c.state == State.VERIFIED) {
                c.samples = clamp(samples); c.high = Math.min(clamp(high), c.samples); c.close = Math.min(clamp(close), c.samples);
                c.levels = levels & ((1 << LEVEL_BINS) - 1);
            }
            if (c.state == State.VERIFIED) c.strikes = Math.min(clamp(strikes), STRIKES_TO_DEMOTE);
            return c;
        }
        private static int clamp(int v) { return Math.max(0, Math.min(v, 999_999)); }
    }

    /**
     * A scooter's record: speed, power and the app version (versionCode) it was written by. Stored as
     * "v=68;s=2;sn=60;sh=20;sw=59;sk=0;sl=120;p=1;pn=12;ph=3;pw=12;pk=0" (DiagnosticsSettings shows it as it is: numbers only).
     */
    static final class Record {
        final Channel speed, power;
        final long version;
        Record(Channel speed, Channel power, long version) { this.speed = speed; this.power = power; this.version = version; }
        static Record fresh(long version) { return new Record(new Channel(), new Channel(), version); }

        String encode() {
            return "v=" + Math.max(0, Math.min(version, 999_999)) + ";s=" + speed.code() + ";sn=" + speed.samples + ";sh=" + speed.high
                    + ";sw=" + speed.close + ";sk=" + speed.strikes + ";sl=" + speed.levels + ";p=" + power.code() + ";pn=" + power.samples
                    + ";ph=" + power.high + ";pw=" + power.close + ";pk=" + power.strikes;
        }
        /**
         * The stored record (null or unreadable: fresh). Written by another app version, a FAILED reading starts again
         * (the owner's rule: no retry until the app changes); the rest carries over.
         */
        static Record decode(String stored, long version) {
            if (stored == null || stored.isEmpty()) return fresh(version);
            java.util.Map<String, Integer> f = new java.util.HashMap<>();
            for (String part : stored.split(";")) {
                int eq = part.indexOf('=');
                if (eq <= 0) return fresh(version);
                try { f.put(part.substring(0, eq), Integer.parseInt(part.substring(eq + 1))); } catch (NumberFormatException e) { return fresh(version); }
            }
            if (!f.containsKey("v") || !f.containsKey("s") || !f.containsKey("p")) return fresh(version);
            Channel speed = Channel.of(f.get("s"), get(f, "sn"), get(f, "sh"), get(f, "sw"), get(f, "sk"), get(f, "sl"));
            Channel power = Channel.of(f.get("p"), get(f, "pn"), get(f, "ph"), get(f, "pw"), get(f, "pk"), 0);
            if (f.get("v") != version) {
                if (speed.failed()) speed = new Channel();
                if (power.failed()) power = new Channel();
            }
            return new Record(speed, power, version);
        }
        private static int get(java.util.Map<String, Integer> f, String k) { Integer v = f.get(k); return v == null ? 0 : v; }

        /** The connection activity's line (English, diagnostic; numbers and fixed words only). */
        String summary() { return "Faster readings check: speed " + speed.text() + ", power " + power.text(); }
    }

    /** One judged answer against the reports either side of it: counted (judged at all), high, close. */
    static final class Verdict {
        final boolean counted, high, close;
        Verdict(boolean counted, boolean high, boolean close) { this.counted = counted; this.high = high; this.close = close; }
    }

    /**
     * Speed: judged only between two steady reports (they and the report before them at HIGH_KMH or more, each within
     * STEADY_KMH of the last; beforeKmh NaN: none); then it agrees within CLOSE_KMH of the band from and to span. NaN kmh
     * (the reads found no band near the report): judged, never close.
     */
    static Verdict speed(double kmh, double beforeKmh, double fromKmh, double toKmh) {
        boolean steady = Math.min(fromKmh, toKmh) >= HIGH_KMH && Math.abs(fromKmh - toKmh) <= STEADY_KMH
                && Double.isFinite(beforeKmh) && beforeKmh >= HIGH_KMH && Math.abs(beforeKmh - fromKmh) <= STEADY_KMH;
        if (!steady) return new Verdict(false, false, false);
        return new Verdict(true, true, Double.isFinite(kmh) && outside(kmh, fromKmh, toKmh) <= CLOSE_KMH);
    }
    /** Power: the answer's voltage and current against the band the two reports span; counted only under load. */
    static Verdict power(double volts, double amps, double fromVolts, double fromAmps, double toVolts, double toAmps) {
        double vOut = outside(volts, fromVolts, toVolts), aOut = outside(amps, fromAmps, toAmps);
        boolean high = Math.max(Math.abs(fromAmps), Math.abs(toAmps)) >= HIGH_AMPS;
        return new Verdict(high, high, vOut <= VOLT_MARGIN_V && aOut <= AMP_MARGIN_A);
    }
    /** How far a value lies outside the band [min(a, b), max(a, b)]; 0 inside. */
    static double outside(double v, double a, double b) {
        double lo = Math.min(a, b), hi = Math.max(a, b);
        return v < lo ? lo - v : v > hi ? v - hi : 0;
    }

    /**
     * Answers waiting for the next report: each is judged against the reports either side of it, at most REPORT_GAP_MS
     * apart, and only when it was asked at or after the first landed and landed at or before the second (one that straddles
     * a report is never judged). Values are {speed} or {volts, amps}.
     */
    static final class Pending {
        private final ArrayDeque<long[]> times = new ArrayDeque<>();
        private final ArrayDeque<double[]> values = new ArrayDeque<>();
        private double[] report, before;
        private long reportMs = -1;

        void clear() { times.clear(); values.clear(); report = before = null; reportMs = -1; }
        boolean reported() { return reportMs >= 0; }
        /** An answer asked at askedMs, landed at atMs (only once a report has come, and asked after the latest one). */
        void answer(double[] v, long askedMs, long atMs) {
            if (reportMs < 0 || askedMs < reportMs || atMs < askedMs) return;
            if (times.size() >= PENDING_MAX) { times.removeFirst(); values.removeFirst(); }
            times.addLast(new long[]{askedMs, atMs}); values.addLast(v.clone());
        }
        interface Judge { void judge(double[] answer, double[] before, double[] from, double[] to); }
        /** A report: the answers since the previous one are judged (if it was recent enough), then it is the new start. */
        void report(double[] v, long atMs, Judge judge) {
            if (reportMs >= 0 && atMs >= reportMs && atMs - reportMs <= REPORT_GAP_MS) {
                while (!times.isEmpty()) {
                    long[] t = times.removeFirst(); double[] a = values.removeFirst();
                    if (t[0] >= reportMs && t[1] <= atMs) judge.judge(a, before, report, v);
                }
            }
            times.clear(); values.clear();
            boolean chained = reportMs >= 0 && atMs >= reportMs && atMs - reportMs <= REPORT_GAP_MS;
            before = chained ? report : null;
            report = v.clone(); reportMs = atMs;
        }
    }

    /**
     * One link's check (BleController: a new one each connection): judges the answers, keeps the record's counts, and on a
     * VERIFIED reading watches for a later disagreement, which ends that reading's faster display for the link.
     */
    static final class Link {
        final Record record;
        private final Pending speedPending = new Pending(), powerPending = new Pending();
        private final boolean[] speedWindow = new boolean[WATCH_WINDOW], powerWindow = new boolean[WATCH_WINDOW];
        /** Agreeing speed answers per level on this link (Channel.levels keeps the levels reached). */
        private final int[] levelHits = new int[LEVEL_BINS];
        /**
         * Tight agreeing answers per fine level on this link (DESCENT_BINS), and the fine levels reached under FINE_BINS (bit
         * i: LEVEL_SAMPLES at level i).
         */
        private final int[] fineHits = new int[DESCENT_BINS];
        private int fine;
        /**
         * Per WRAP_KMH band: the highest fine level of a tight agreeing answer in it since a report or answer was last at or
         * above the band's top (-1: none).
         */
        private final int[] peaks = new int[(int) Math.ceil(DESCENT_BINS * FINE_KMH / FastSpeedReads.WRAP_KMH)];
        /**
         * Per band: when its peak last started over (a report's landing time, an answer's asked time). An answer asked before
         * it (still pending when a newer one passed the top) never touches that band's peak or descent.
         */
        private final long[] resetMs = new long[peaks.length];
        /** Whether a tight agreeing answer came DESCENT_KMH or more under its band's peak on this link. */
        private boolean descended;
        /** The latest report's speed (NaN: none yet on this link). */
        private double reportKmh = Double.NaN;
        private int speedSeen, powerSeen, speedChecked, powerChecked;
        private boolean speedStopped, powerStopped, changed;

        Link(Record record) { this.record = record; java.util.Arrays.fill(peaks, -1); java.util.Arrays.fill(resetMs, Long.MIN_VALUE); }

        /** Whether the record changed since the last call (save it then). */
        boolean takeChanged() { boolean c = changed; changed = false; return c; }
        /** Whether this reading shows faster values on this link: VERIFIED and not stopped on this link. */
        boolean speedShown() { return record.speed.verified() && !speedStopped; }
        boolean powerShown() { return record.power.verified() && !powerStopped; }
        /** Whether this reading stopped on this link (a watch strike, or a disagreement while verifying): a recording closes it. */
        boolean stopped(boolean isSpeed) { return isSpeed ? speedStopped : powerStopped; }

        /**
         * An unwrapped 0x71 answer (FastSpeedReads.checkKmh()), asked at askedMs and landed at atMs: held until the next
         * report, then judged if two steady reports bracket it.
         */
        void speedAnswer(double kmh, long askedMs, long atMs) {
            if (!Double.isFinite(kmh)) return;
            passed(kmh < MOVING_KMH ? Double.POSITIVE_INFINITY : kmh, askedMs);
            speedPending.answer(new double[]{kmh, askedMs}, askedMs, atMs);
        }
        void speedReport(double kmh, long atMs) {
            if (!Double.isFinite(kmh) || kmh < 0) return;
            speedPending.report(new double[]{kmh}, atMs, (a, before, from, to) -> {
                Verdict v = speed(a[0], before == null ? Double.NaN : before[0], from[0], to[0]);
                if (!v.counted) return;
                if (v.close && Double.isFinite(a[0])) level(a[0], outside(a[0], from[0], to[0]) <= FINE_CLOSE_KMH, (long) a[1]);
                judge(true, v);
            });
            reportKmh = kmh;
            passed(kmh < MOVING_KMH ? Double.POSITIVE_INFINITY : kmh, atMs);
        }
        /**
         * Every 0x71 answer's byte as read (FastSpeedReads.wireKmh(), whether a band fitted or not), asked at askedMs: under
         * MOVING_KMH at the band nearest the latest report, it ends the moving segment. Never judged by itself.
         */
        void speedRead(double wireKmh, long askedMs) {
            if (Double.isFinite(wireKmh) && FastSpeedReads.nearest(wireKmh, Double.isFinite(reportKmh) ? reportKmh : 0) < MOVING_KMH) {
                passed(Double.POSITIVE_INFINITY, askedMs);
            }
        }
        /**
         * A report or answer at this speed (at ms: a report's landing, an answer's asking): every band whose top it reaches
         * starts its peak over (the end of a moving segment, passed as infinity: every band).
         */
        private void passed(double kmh, long ms) {
            for (int band = 0; band < peaks.length && kmh >= (band + 1) * FastSpeedReads.WRAP_KMH; band++) {
                peaks[band] = -1; resetMs[band] = Math.max(resetMs[band], ms);
            }
        }
        /**
         * The reads found no band for an answer asked at askedMs (or a report against their chain: askedMs = atMs = that
         * report's time) and dropped their chain (FastSpeedReads.disagreements()): judged like an answer, as one that didn't
         * agree, and only where two steady reports bracket it.
         */
        void speedDisagreed(long askedMs, long atMs) { speedPending.answer(new double[]{Double.NaN, askedMs}, askedMs, atMs); }
        /**
         * An agreeing answer (asked at askedMs): its level, and its fine level when also tight (within FINE_CLOSE_KMH of the
         * band); a tight one DESCENT_KMH or more under its band's peak is the descent, unless asked before that peak last
         * started over.
         */
        private void level(double kmh, boolean tight, long askedMs) {
            int bin = (int) Math.min(LEVEL_BINS - 1, Math.max(0, Math.floor(kmh / LEVEL_KMH)));
            if (++levelHits[bin] >= LEVEL_SAMPLES && (record.speed.levels & 1 << bin) == 0 && record.speed.open()) {
                record.speed.levels |= 1 << bin; changed = true;
            }
            if (!tight || kmh < 0 || kmh >= DESCENT_BINS * FINE_KMH) return;
            int fineBin = (int) Math.floor(kmh / FINE_KMH), band = (int) Math.floor(kmh / FastSpeedReads.WRAP_KMH);
            if (++fineHits[fineBin] >= LEVEL_SAMPLES && fineBin < FINE_BINS) fine |= 1 << fineBin;
            if (askedMs < resetMs[band]) return;
            if (peaks[band] >= 0 && (peaks[band] - fineBin) * FINE_KMH >= DESCENT_KMH) descended = true;
            peaks[band] = Math.max(peaks[band], fineBin);
        }
        /** This link's fine levels (bit i: LEVEL_SAMPLES tight agreeing answers at i x FINE_KMH km/h). */
        int fineLevels() { return fine; }
        /** Whether this link saw a descent (a tight agreeing answer DESCENT_KMH under an earlier one's fine level, same band). */
        boolean descended() { return descended; }
        /** A 0x72 answer (FastPowerReads.decode), asked at askedMs; none is judged before a report carrying power. */
        void powerAnswer(double volts, double amps, long askedMs, long atMs) {
            if (!Double.isFinite(volts) || !Double.isFinite(amps)) return;
            powerPending.answer(new double[]{volts, amps}, askedMs, atMs);
        }
        void powerReport(double volts, double amps, long atMs) {
            if (!Double.isFinite(volts) || !Double.isFinite(amps)) return;
            powerPending.report(new double[]{volts, amps}, atMs, (a, before, from, to) -> {
                Verdict v = power(a[0], a[1], from[0], from[1], to[0], to[1]);
                if (v.counted) judge(false, v);
            });
        }

        /**
         * The reads stopped themselves on this link (FastSpeedReads.Stop, or the power reads' own), on an answer or on a
         * report: a wrong length or an error status fails a reading still being verified. A disagreement ends the reading
         * on this link and is evidence, never a verdict on its own: a strike on a VERIFIED one (two in a row demote it),
         * nothing more on one still verifying (its disagreements were judged as answers). Misses are the link's: nothing.
         */
        void speedStop(FastSpeedReads.Stop stop) { stopped(true, why(stop)); }
        void powerStop(Why why) { stopped(false, why); }
        static Why why(FastSpeedReads.Stop stop) {
            if (stop == null) return Why.NONE;
            switch (stop) {
                case LAYOUT: return Why.LAYOUT;
                case REFUSED: return Why.REFUSED;
                case DISAGREES: return Why.DISAGREES;
                default: return Why.NONE;
            }
        }

        private void stopped(boolean isSpeed, Why why) {
            if (why == Why.NONE) return;
            Channel c = isSpeed ? record.speed : record.power;
            if (why == Why.DISAGREES) {
                if (c.verified()) strike(isSpeed);
                else if (isSpeed) speedStopped = true; else powerStopped = true;
                return;
            }
            if (c.open()) { c.fail(why); changed = true; }
        }

        private void judge(boolean isSpeed, Verdict v) {
            Channel c = isSpeed ? record.speed : record.power;
            if (c.open()) {
                c.judged(v.high, v.close, isSpeed ? SPEED_SHARE : POWER_SHARE, isSpeed, fine, descended);
                changed = true;
                return;
            }
            if (!c.verified() || (isSpeed ? speedStopped : powerStopped)) return;
            boolean[] window = isSpeed ? speedWindow : powerWindow;
            int seen = isSpeed ? speedSeen++ : powerSeen++;
            if (isSpeed) speedChecked++; else powerChecked++;
            window[seen % WATCH_WINDOW] = v.close;
            int agreeing = 0, n = Math.min(seen + 1, WATCH_WINDOW);
            for (int i = 0; i < n; i++) if (window[i]) agreeing++;
            if (n == WATCH_WINDOW && agreeing < WATCH_SHARE * WATCH_WINDOW) strike(isSpeed);
        }

        private void strike(boolean isSpeed) {
            Channel c = isSpeed ? record.speed : record.power;
            if (isSpeed) { if (speedStopped) return; speedStopped = true; } else { if (powerStopped) return; powerStopped = true; }
            c.strikes++;
            if (c.strikes >= STRIKES_TO_DEMOTE) c.fail(Why.DEMOTED);
            changed = true;
        }

        /** The link ended: a VERIFIED reading that checked CLEAN_LINK answers with no strike clears its strikes. */
        void end() {
            if (record.speed.verified() && !speedStopped && speedChecked >= CLEAN_LINK && record.speed.strikes > 0) { record.speed.strikes = 0; changed = true; }
            if (record.power.verified() && !powerStopped && powerChecked >= CLEAN_LINK && record.power.strikes > 0) { record.power.strikes = 0; changed = true; }
        }
    }
}
