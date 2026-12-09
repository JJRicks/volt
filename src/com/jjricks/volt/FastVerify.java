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
 * The numbers, against the owner's three captures on the UT5 Ultra X (Dec 8 2026; 2,800 answers, rides to 59.6 km/h and
 * 58 A), replayed locally:
 * - Speed: an answer counts once either side says moving (MOVING_KMH). It agrees when within CLOSE_KMH of the reports'
 *   straight line at its time (the reports' own timing makes the gap): on the captures 99.5-99.7% of moving answers did,
 *   the worst 3.55 km/h off, and the worst run of 60 had 59 within 3 km/h (but only 55 within 2, so 2 km/h at 95% would
 *   have failed the very model it was measured on). Passes with SPEED_SHARE agreeing over SAMPLES moving answers,
 *   HIGH_SAMPLES of them at HIGH_KMH or more (a byte that only looks right at walking pace doesn't pass); one answer beyond
 *   WILD_KMH fails it at once. A wrong byte is wrong by far more: a whole-km/h byte, a percentage or a counter all fail.
 * - Power: 0x72 is fresher than the reports between them (its current led the next report by up to 25 A on throttle
 *   changes), so its answer is judged against the band the two reports span: voltage within VOLT_MARGIN_V, current within
 *   AMP_MARGIN_A of it. On the captures 99.4% of the voltages and 98.8% of the currents of moving answers sat in it (the
 *   worst 0.83 V and 3.9 A outside), against 87% for a fixed 0.5 V / 3 A around the straight line. Passes with POWER_SHARE in
 *   the band over SAMPLES answers (the captures' worst run of 60: 57), HIGH_SAMPLES of them drawing or regenerating
 *   HIGH_AMPS or more; one voltage beyond WILD_VOLTS fails it at once.
 * Replayed through this class, both riding captures VERIFY speed (after 44 s and 93 s of riding) and the power capture
 * VERIFIES power (89 s), with no strike afterwards; the walking-pace capture stays UNKNOWN (never 3 km/h for long).
 * After VERIFIED the same check keeps watching each link (Link.check): an answer beyond the wild limit, or fewer than
 * WATCH_SHARE agreeing over the last WATCH_WINDOW, stops that reading's faster display for the link and counts a strike;
 * STRIKES_TO_DEMOTE strikes in a row (no clean link between them) demote it to FAILED. Pure Java.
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
    static final double MOVING_KMH = 3, HIGH_KMH = 10, CLOSE_KMH = 3, WILD_KMH = 6, SPEED_SHARE = 0.90;
    static final double HIGH_AMPS = 5, VOLT_MARGIN_V = 0.5, AMP_MARGIN_A = 3, WILD_VOLTS = 3, POWER_SHARE = 0.90;
    static final int WATCH_WINDOW = 20, STRIKES_TO_DEMOTE = 2;
    static final double WATCH_SHARE = 0.8;
    /** Power answers with no status report carrying power before them on a link: the reports have none (NO_REPORT). */
    static final int UNREPORTED = 10;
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

        boolean verified() { return state == State.VERIFIED; }
        boolean failed() { return state == State.FAILED; }
        /** Whether this reading still needs verifying (reads at the slow pace, shows nothing). */
        boolean open() { return state == State.UNKNOWN || state == State.VERIFYING; }
        void fail(Why why) { state = State.FAILED; this.why = why; }
        /** One judged answer: high (at speed or load), close (agreed), wild (fails at once). */
        void judged(boolean high, boolean close, boolean wild, Why wildWhy, double share) {
            if (!open()) return;
            if (wild) { fail(wildWhy); return; }
            state = State.VERIFYING;
            samples = Math.min(samples + 1, 999_999);
            if (high) this.high = Math.min(this.high + 1, 999_999);
            if (close) this.close = Math.min(this.close + 1, 999_999);
            if (samples >= SAMPLES && this.high >= HIGH_SAMPLES) {
                if (this.close >= share * samples) { state = State.VERIFIED; strikes = 0; } else fail(Why.SPREAD);
            }
        }
        /** "verified", "verifying 23/60", "failed layout": the connection activity's words (English, diagnostic). */
        String text() {
            String s = state.name().toLowerCase(Locale.ROOT);
            if (state == State.VERIFYING) return s + " " + samples + "/" + SAMPLES + " (" + high + " high)";
            if (state == State.FAILED) return s + " " + why.name().toLowerCase(Locale.ROOT);
            return s;
        }
        int code() { return state == State.FAILED ? 3 + Math.max(0, why.ordinal() - 1) : state.ordinal(); }
        static Channel of(int code, int samples, int high, int close, int strikes) {
            Channel c = new Channel();
            if (code >= 3 && code - 2 < Why.values().length) { c.state = State.FAILED; c.why = Why.values()[code - 2]; }
            else if (code == 1 || code == 2) c.state = State.values()[code];
            if (c.state == State.VERIFYING || c.state == State.VERIFIED) {
                c.samples = clamp(samples); c.high = Math.min(clamp(high), c.samples); c.close = Math.min(clamp(close), c.samples);
            }
            if (c.state == State.VERIFIED) c.strikes = Math.min(clamp(strikes), STRIKES_TO_DEMOTE);
            return c;
        }
        private static int clamp(int v) { return Math.max(0, Math.min(v, 999_999)); }
    }

    /**
     * A scooter's record: speed, power and the app version (versionCode) it was written by. Stored as
     * "v=68;s=2;sn=60;sh=20;sw=59;sk=0;p=1;pn=12;ph=3;pw=12;pk=0" (DiagnosticsSettings shows it as it is: numbers only).
     */
    static final class Record {
        final Channel speed, power;
        final long version;
        Record(Channel speed, Channel power, long version) { this.speed = speed; this.power = power; this.version = version; }
        static Record fresh(long version) { return new Record(new Channel(), new Channel(), version); }

        String encode() {
            return "v=" + Math.max(0, Math.min(version, 999_999)) + ";s=" + speed.code() + ";sn=" + speed.samples + ";sh=" + speed.high
                    + ";sw=" + speed.close + ";sk=" + speed.strikes + ";p=" + power.code() + ";pn=" + power.samples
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
            Channel speed = Channel.of(f.get("s"), get(f, "sn"), get(f, "sh"), get(f, "sw"), get(f, "sk"));
            Channel power = Channel.of(f.get("p"), get(f, "pn"), get(f, "ph"), get(f, "pw"), get(f, "pk"));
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

    /** One judged answer against the reports either side of it. */
    static final class Verdict {
        final boolean counted, high, close, wild;
        Verdict(boolean counted, boolean high, boolean close, boolean wild) { this.counted = counted; this.high = high; this.close = close; this.wild = wild; }
    }

    /** Speed: the answer against the reports' straight line at its time (only once either says moving). */
    static Verdict speed(double kmh, long atMs, double fromKmh, long fromMs, double toKmh, long toMs) {
        double line = toMs > fromMs ? fromKmh + (toKmh - fromKmh) * (atMs - fromMs) / (double) (toMs - fromMs) : toKmh;
        double off = Math.abs(kmh - line);
        boolean moving = line >= MOVING_KMH || kmh >= MOVING_KMH;
        return new Verdict(moving, line >= HIGH_KMH, off <= CLOSE_KMH, off > WILD_KMH);
    }
    /** Power: the answer's voltage and current against the band the two reports span. */
    static Verdict power(double volts, double amps, double fromVolts, double fromAmps, double toVolts, double toAmps) {
        double vOut = outside(volts, fromVolts, toVolts), aOut = outside(amps, fromAmps, toAmps);
        boolean high = Math.max(Math.abs(fromAmps), Math.abs(toAmps)) >= HIGH_AMPS;
        return new Verdict(true, high, vOut <= VOLT_MARGIN_V && aOut <= AMP_MARGIN_A, vOut > WILD_VOLTS);
    }
    /** How far a value lies outside the band [min(a, b), max(a, b)]; 0 inside. */
    static double outside(double v, double a, double b) {
        double lo = Math.min(a, b), hi = Math.max(a, b);
        return v < lo ? lo - v : v > hi ? v - hi : 0;
    }

    /**
     * Answers waiting for the next report: each is judged against the reports either side of it, at most REPORT_GAP_MS
     * apart. Values are {speed} or {volts, amps}.
     */
    static final class Pending {
        private final ArrayDeque<long[]> times = new ArrayDeque<>();
        private final ArrayDeque<double[]> values = new ArrayDeque<>();
        private double[] report;
        private long reportMs = -1;

        void clear() { times.clear(); values.clear(); report = null; reportMs = -1; }
        boolean reported() { return reportMs >= 0; }
        /** The latest report's values, or null. */
        double[] last() { return report == null ? null : report.clone(); }
        /** An answer (only once a report has come; one older than the last report has missed its turn). */
        void answer(double[] v, long atMs) {
            if (reportMs < 0 || atMs < reportMs) return;
            if (times.size() >= PENDING_MAX) { times.removeFirst(); values.removeFirst(); }
            times.addLast(new long[]{atMs}); values.addLast(v.clone());
        }
        interface Judge { void judge(double[] answer, long atMs, double[] from, long fromMs, double[] to, long toMs); }
        /** A report: the answers since the previous one are judged (if it was recent enough), then it is the new start. */
        void report(double[] v, long atMs, Judge judge) {
            if (reportMs >= 0 && atMs >= reportMs && atMs - reportMs <= REPORT_GAP_MS) {
                while (!times.isEmpty()) {
                    long t = times.removeFirst()[0]; double[] a = values.removeFirst();
                    if (t <= atMs) judge.judge(a, t, report, reportMs, v, atMs);
                }
            }
            times.clear(); values.clear();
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
        private int speedSeen, powerSeen, speedChecked, powerChecked, powerUnreported;
        private boolean speedStopped, powerStopped, changed;

        Link(Record record) { this.record = record; }

        /** Whether the record changed since the last call (save it then). */
        boolean takeChanged() { boolean c = changed; changed = false; return c; }
        /** Whether this reading shows faster values on this link: VERIFIED and not stopped by a disagreement. */
        boolean speedShown() { return record.speed.verified() && !speedStopped; }
        boolean powerShown() { return record.power.verified() && !powerStopped; }

        void speedAnswer(double kmh, long atMs) { speedAnswer(kmh, true, atMs); }
        /**
         * An unwrapped 0x71 answer (FastSpeedReads.checkKmh()). Unsure (no push or sure chain confirmed its band: most of them
         * at the check's 1 s pace) it could be a wrap away, so it is judged but never wild: off, it is one that didn't agree.
         */
        void speedAnswer(double kmh, boolean sure, long atMs) { if (Double.isFinite(kmh)) speedPending.answer(new double[]{kmh, sure ? 1 : 0}, atMs); }
        void speedReport(double kmh, long atMs) {
            if (!Double.isFinite(kmh) || kmh < 0) return;
            speedPending.report(new double[]{kmh}, atMs, (a, t, from, fromMs, to, toMs) -> {
                Verdict v = speed(a[0], t, from[0], fromMs, to[0], toMs);
                if (v.wild && a[1] == 0) v = new Verdict(v.counted, v.high, false, false);
                if (v.counted) judge(true, v);
            });
        }
        /**
         * A push disagreed with the reads' unwrapped speed and they dropped their chain (FastSpeedReads.disagreements()): one
         * answer that didn't agree. Never wild on its own: a wrong band near a wrap is not a wrong layout. Only the reads'
         * DISAGREES stop (several pushes in a row) says that (speedStop()).
         */
        void speedDisagreed() {
            double[] push = speedPending.last();
            judge(true, new Verdict(true, push != null && push[0] >= HIGH_KMH, false, false));
        }
        /** A 0x72 answer (FastPowerReads.decode); UNREPORTED of them before any report with power: NO_REPORT. */
        void powerAnswer(double volts, double amps, long atMs) {
            if (!Double.isFinite(volts) || !Double.isFinite(amps)) return;
            if (!powerPending.reported() && ++powerUnreported >= UNREPORTED) powerUnreported();
            powerPending.answer(new double[]{volts, amps}, atMs);
        }
        void powerReport(double volts, double amps, long atMs) {
            if (!Double.isFinite(volts) || !Double.isFinite(amps)) return;
            powerPending.report(new double[]{volts, amps}, atMs, (a, t, from, fromMs, to, toMs) ->
                    judge(false, power(a[0], a[1], from[0], from[1], to[0], to[1])));
        }

        /**
         * The reads stopped themselves on this link (FastSpeedReads.Stop, or the power reads' own): a wrong length or an
         * error status fails a reading still being verified; a disagreement fails it, or is a strike on a VERIFIED one.
         * Misses are the link's, not the model's: nothing.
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
        /** The reports on this scooter carry no voltage and current (0x90 too short): power has nothing to agree with. */
        void powerUnreported() { Channel c = record.power; if (c.open()) { c.fail(Why.NO_REPORT); changed = true; } }

        private void stopped(boolean isSpeed, Why why) {
            if (why == Why.NONE) return;
            Channel c = isSpeed ? record.speed : record.power;
            if (c.open()) { c.fail(why); changed = true; }
            else if (c.verified() && why == Why.DISAGREES) strike(isSpeed);
        }

        private void judge(boolean isSpeed, Verdict v) {
            Channel c = isSpeed ? record.speed : record.power;
            if (c.open()) {
                c.judged(v.high, v.close, v.wild, Why.DISAGREES, isSpeed ? SPEED_SHARE : POWER_SHARE);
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
            if (v.wild || (n == WATCH_WINDOW && agreeing < WATCH_SHARE * WATCH_WINDOW)) strike(isSpeed);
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
