package com.jjricks.volt;

import java.io.File;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Random;

/**
 * The iPhone parity kit's golden cases for the charging screens' Android-free logic (ios/Parity/charging-views-v1.json;
 * ios/README.md, "Parity kit"): ChargeEstimateHistory and ChargeChartData over saved recordings (journals written by
 * ChargeSessionStore and by hand, as ChargeEstimateHistoryTest writes them), ChargeHistoryBars, ChargeTraceDetail,
 * ChargeTimeReadings' tile switch and touch, LearnedCurveChart and LearnedCurveWords over hand-built and learned
 * summaries, ChargingFit's plans across slot heights (every height where one more pixel changes the plan, both sides),
 * ChargePictureFit, ChargePercentShade, ChargeFolded and ChargeWireModels placement, ChargeTrackShape,
 * ChargingPillStatus, and ChargeBarDrag (its rules, gates, touches and commits). Every input is synthetic.
 *
 * Each case is {"in": [...], "out": [...]}: tokens Swift parses and prints the same way. A float is "f" and its eight
 * hex bit digits, a double "d" and its sixteen; a value that passes through log10, pow, hypot or exp is "e" and nine
 * digits after the point in scientific notation (Swift compares those within 1e-8 relative, and the text stays the same
 * across the JDK's platform math libraries); a float computed from such a value is "g" and seven significant digits
 * (compared within 1e-6 relative); "-" is null.
 */
final class ParityExportChargingViews {
    private ParityExportChargingViews() {}

    static final long WALL = 1_800_000_000_000L, MONO = 1_000_000L;

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportChargingViews.java")
                .key("covers").str("ChargeEstimateHistory, ChargeChartData, ChargeHistoryBars, ChargeTraceDetail, ChargeTimeReadings (tile), "
                        + "LearnedCurveChart, LearnedCurveWords, ChargingFit, ChargePictureFit, ChargePercentShade, ChargeFolded, ChargeWireModels, "
                        + "ChargeTrackShape, ChargingPillStatus, ChargeBarDrag");
        out.key("recordings").open('[');
        recordings(out);
        out.close(']');
        // Export charge recordings (ChargeSessionStore.exportJson) of each folder above: its journals with their names
        // and file times, and Android's export, byte for byte.
        out.key("exports").open('[');
        for (String[] e : EXPORTS) {
            out.open('{').key("name").str(e[0]).key("files").open('[');
            for (int i = 3; i < e.length; i += 3) out.open('{').key("file").str(e[i]).key("modified").num(Long.parseLong(e[i + 1])).key("journal").str(e[i + 2]).close('}');
            out.close(']').key("count").num(Integer.parseInt(e[1])).key("json").str(e[2]).close('}');
        }
        out.close(']');
        out.key("summaries").open('[');
        summaries(out);
        out.close(']');
        group(out, "bars", ParityExportChargingViews::bars);
        group(out, "trace", ParityExportChargingViews::trace);
        group(out, "tile", ParityExportChargingViews::tile);
        group(out, "nice", ParityExportChargingViews::nice);
        group(out, "plans", ParityExportChargingViews::plans);
        group(out, "fitRules", ParityExportChargingViews::fitRules);
        group(out, "slots", ParityExportChargingViews::slots);
        group(out, "picture", ParityExportChargingViews::picture);
        group(out, "shade", ParityExportChargingViews::shade);
        group(out, "track", ParityExportChargingViews::track);
        group(out, "pill", ParityExportChargingViews::pill);
        group(out, "bar", ParityExportChargingViews::bar);
        group(out, "gestures", ParityExportChargingViews::gestures);
        group(out, "commits", ParityExportChargingViews::commits);
        group(out, "liveCards", ParityExportChargingViews::liveCards);
        group(out, "liveRules", ParityExportChargingViews::liveRules);
        group(out, "liveScripts", ParityExportChargingViews::liveScripts);
        group(out, "evidence", ParityExportChargingViews::evidence);
        group(out, "wire", ParityExportChargingViews::wire);
        group(out, "pulses", ParityExportChargingViews::pulses);
        group(out, "comet", ParityExportChargingViews::comet);
        out.close('}');
        return out.toString();
    }

    // ------------------------------------------------------------------------------------------------ tokens and cases

    interface Body { void run(Cases cases) throws Exception; }
    static final class Cases {
        final ParityExport.Json out;
        Cases(ParityExport.Json out) { this.out = out; }
        void add(List<String> in, List<String> result) {
            out.open('{').key("in").open('[');
            for (String s : in) out.str(s);
            out.close(']').key("out").open('[');
            for (String s : result) out.str(s);
            out.close(']').close('}');
        }
        void add(String[] in, String... result) { add(Arrays.asList(in), Arrays.asList(result)); }
    }
    static void group(ParityExport.Json out, String name, Body body) throws Exception {
        out.key(name).open('[');
        body.run(new Cases(out));
        out.close(']');
    }
    static String[] in(String... tokens) { return tokens; }
    static String f(float x) { return "f" + String.format(Locale.ROOT, "%08x", Float.floatToRawIntBits(x)); }
    static String d(double x) { return "d" + String.format(Locale.ROOT, "%016x", Double.doubleToRawLongBits(x)); }
    static String d(Double x) { return x == null ? "-" : d(x.doubleValue()); }
    static String e(double x) { return Double.isFinite(x) ? "e" + String.format(Locale.ROOT, "%.9e", x) : d(x); }
    static String g(float x) { return Float.isFinite(x) ? "g" + String.format(Locale.ROOT, "%.6e", x) : f(x); }
    static String b(boolean x) { return x ? "1" : "0"; }
    static String n(long x) { return Long.toString(x); }
    static String n(Long x) { return x == null ? "-" : x.toString(); }
    static String n(Integer x) { return x == null ? "-" : x.toString(); }
    static String s(String x) { return x == null ? "<null>" : x; }
    static String floats(float[] a) { StringBuilder sb = new StringBuilder(); for (float x : a) sb.append(sb.length() == 0 ? "" : ",").append(f(x)); return sb.toString(); }
    static String ints(int[] a) { StringBuilder sb = new StringBuilder(); for (int x : a) sb.append(sb.length() == 0 ? "" : ",").append(x); return sb.toString(); }

    // ------------------------------------------------------------------------------------------------ recordings

    static ChargeSessionStore.Value value(double v, long mono) { return new ChargeSessionStore.Value(v, mono, 0x72); }
    static ChargeSessionStore.Frame frame(long offset, double soc, long shift, boolean cutoff) {
        long mono = MONO + offset;
        return new ChargeSessionStore.Frame(WALL + offset + shift, mono, value(cutoff ? 0 : 1, mono), value(soc, mono), value(52, mono),
                value(cutoff ? 0 : -2, mono), value(23, mono));
    }
    static ChargeSessionStore.Frame frame(long offset, double soc, double volts, double amps, Double temp) {
        long mono = MONO + offset;
        return new ChargeSessionStore.Frame(WALL + offset, mono, value(1, mono), value(soc, mono), value(volts, mono), value(amps, mono),
                temp == null ? null : value(temp, mono));
    }
    static ChargeSessionStore.Estimate estimate(Double full, Double limit, Double target) {
        return new ChargeSessionStore.Estimate("recorded-v7", full, limit, target, ChargeSessionStore.Source.STOCK_REFERENCE, ChargeSessionStore.Source.CURRENT_RATE, 0);
    }
    static File dir() throws Exception { return Files.createTempDirectory("charge-views-parity").toFile(); }
    static String row(long offset, double soc, boolean gap) { return "s," + (WALL + offset) + "," + (MONO + offset) + "," + soc + ",52.0,-2.0,-104.0,23.0," + (gap ? 1 : 0); }
    static String prediction() { return ",saved-v1,12.3456789,2.5,80.0,STOCK_REFERENCE,CURRENT_RATE,0"; }
    static void journal(File directory, String name, String header, String rows, String stop) throws Exception {
        File file = new File(directory, name + ".csv");
        Files.write(file.toPath(), (header + ",one,STOCK," + WALL + "," + MONO + "\n" + rows + "end," + stop + "\n").getBytes(StandardCharsets.UTF_8));
    }

    /** Every saved recording of profile "one" in dir, newest first, with its journal and what each port makes of it. */
    static void emit(ParityExport.Json out, String name, File dir, List<List<String>> lists) throws Exception {
        // The store names each recording with a random UUID and orders them by file time, then name: real times can tie.
        // Give them fixed names and times in the order they were recorded (the journal's start, then its text), so
        // every export is the same.
        List<String[]> journals = new ArrayList<>();
        for (ChargeSessionStore.HistorySession session : new ChargeSessionStore(dir).recordings("one")) {
            String text = new String(Files.readAllBytes(new File(dir, session.id + ".csv").toPath()), StandardCharsets.UTF_8);
            journals.add(new String[]{String.format("%020d", Long.parseLong(text.substring(0, text.indexOf('\n')).split(",")[3])), text, session.id});
        }
        journals.sort(java.util.Comparator.comparing((String[] j) -> j[0]).thenComparing(j -> j[1]));
        int index = 0;
        for (String[] journal : journals) {
            File from = new File(dir, journal[2] + ".csv"), to = new File(dir, String.format("00000000-0000-4000-8000-%012d.csv", ++index));
            if (!from.renameTo(to)) throw new IllegalStateException("Could not rename " + from);
            if (!to.setLastModified(1_700_000_000_000L + index * 1000L)) throw new IllegalStateException("Could not date " + to);
        }
        ChargeSessionStore store = new ChargeSessionStore(dir);
        List<String> export = new ArrayList<>();
        StringWriter json = new StringWriter();
        int count = store.exportJson("one", json);
        export.add(name); export.add(String.valueOf(count)); export.add(json.toString());
        String[] names = dir.list(); Arrays.sort(names);
        for (String item : names) {
            File file = new File(dir, item);
            export.add(item); export.add(String.valueOf(file.lastModified()));
            export.add(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
        }
        EXPORTS.add(export.toArray(new String[0]));
        List<ChargeSessionStore.HistorySession> sessions = store.recordings("one");
        List<String> charges = new ArrayList<>();
        for (ChargeSessionStore.HistorySession session : sessions) {
            File file = new File(dir, session.id + ".csv");
            if (!file.exists()) throw new IllegalStateException("A compressed or missing journal: " + session.id);
            out.open('{').key("name").str(name).key("id").str(session.id)
                    .key("journal").str(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
            for (int limit = 0; limit < 2; limit++) {
                out.key(limit == 0 ? "full" : "limit").open('[');
                for (ChargeEstimateHistory.Point p : ChargeEstimateHistory.build(session, limit == 1))
                    out.str(String.join(" ", d(p.elapsedMinutes), n(p.wallMs), d(p.remainingMinutes), d(p.actualRemainingMinutes),
                            n(p.predictedFinishWallMs), n(p.actualFinishWallMs), b(p.gap), b(p.actualGap), p.estimate == null ? "-" : p.estimate.version));
                out.close(']');
            }
            for (int fahrenheit = 0; fahrenheit < 2; fahrenheit++) {
                out.key(fahrenheit == 0 ? "chartC" : "chartF").open('[');
                for (RideChartData.Series series : ChargeChartData.build(session, fahrenheit == 1)) {
                    StringBuilder values = new StringBuilder();
                    for (RideChartData.Value v : series.values) values.append(values.length() == 0 ? "" : " ").append(v.time).append(':').append(d(v.value)).append(':').append(v.segment);
                    out.str(String.join(" ", series.key, series.label, series.unit, Integer.toHexString(series.color), n(series.index),
                            e(series.scale.min), e(series.scale.max), b(series.available())));
                    out.str(values.toString());
                }
                out.close(']');
            }
            ChargeHistoryBars.Charge c = ChargeHistoryBars.of(session);
            String charge = String.join(",", d(c.from), d(c.to), n(c.ms));
            charges.add(charge);
            out.key("charge").str(charge).close('}');
        }
        lists.add(charges);
    }

    static final List<List<String>> HISTORIES = new ArrayList<>();
    static final List<String[]> EXPORTS = new ArrayList<>();

    private static void recordings(ParityExport.Json out) throws Exception {
        HISTORIES.clear(); EXPORTS.clear();
        // ChargeEstimateHistoryTest's live recording: a wall-clock jump, an observed 100%, an estimate per sample.
        File live = dir();
        ChargeSessionStore s = new ChargeSessionStore(live);
        s.start("one", ChargeSessionStore.Charger.STOCK, WALL, MONO);
        s.sample(frame(0, 98, 0, false), estimate(2.3456789, 1.2, 100d));
        s.sample(frame(5000, 98, 0, false), estimate(999d, 999d, 100d));
        s.sample(frame(10000, 99, 3_600_000, false), estimate(2d, 1d, 100d));
        s.sampleCompletion(frame(20000, 100, 3_600_000, true), ChargingEstimate.recordingSnapshot(null));
        s.stop(ChargeSessionStore.Stop.COMPLETE);
        emit(out, "live", live, HISTORIES);
        // Missing estimates, a limit-only estimate and an explicit gap.
        File unavailable = dir();
        s = new ChargeSessionStore(unavailable);
        s.start("one", ChargeSessionStore.Charger.STOCK, WALL, MONO);
        s.sample(frame(0, 50, 0, false), null);
        s.sample(frame(10000, 50, 0, false), estimate(null, 5d, 80d));
        s.sample(frame(20000, 50, 0, false), estimate(20d, null, null));
        s.markGap();
        s.sample(frame(30000, 50, 0, false), estimate(19d, null, null));
        s.stop(ChargeSessionStore.Stop.STOPPED);
        emit(out, "unavailable", unavailable, HISTORIES);
        // A version 1 journal (no estimates) and a version 2 one ending at 100% against an 80% cutoff.
        File legacy = dir();
        journal(legacy, "0f8fad5b-d9cb-469f-a165-70867728950e", "charge-v1", row(0, 98, true) + "\n" + row(10000, 99, false) + "\n" + row(20000, 100, false) + "\n", "COMPLETE");
        emit(out, "legacy", legacy, HISTORIES);
        File cutoff = dir();
        journal(cutoff, "7c9e6679-7425-40de-944b-e07fc1f90ae7", "charge-v2", row(0, 99, true) + prediction() + "\n" + row(10000, 100, false) + prediction() + "\n", "COMPLETE");
        emit(out, "cutoff", cutoff, HISTORIES);
        // A huge saved duration (no calendar overflow) and a reconnect at 100% (no observed finish).
        File overflow = dir();
        s = new ChargeSessionStore(overflow);
        s.start("one", ChargeSessionStore.Charger.STOCK, WALL, MONO);
        s.sample(frame(0, 50, 0, false), estimate(Double.MAX_VALUE, null, null));
        s.sample(frame(10000, 51, 0, false), estimate(1e12, 1e9, 90d));
        s.stop(ChargeSessionStore.Stop.STOPPED);
        emit(out, "overflow", overflow, HISTORIES);
        File terminal = dir();
        s = new ChargeSessionStore(terminal);
        s.start("one", ChargeSessionStore.Charger.STOCK, WALL, MONO);
        s.sample(frame(0, 99, 0, false));
        s.markGap();
        s.sampleCompletion(frame(10000, 100, 0, true));
        s.stop(ChargeSessionStore.Stop.COMPLETE);
        emit(out, "terminal gap", terminal, HISTORIES);
        // An empty recording (no battery sample): its bar is the track, its line "No battery samples".
        File empty = dir();
        s = new ChargeSessionStore(empty);
        s.start("one", ChargeSessionStore.Charger.HIGH_SPEED, WALL, MONO);
        s.stop(ChargeSessionStore.Stop.STOPPED);
        emit(out, "empty", empty, HISTORIES);
        // Three generated charges in one folder: a stock charge to 100%, a fast one to an 80% limit with a hot stretch,
        // a gap and a changing estimator version, and a short top-up that ends lower than it began.
        File three = dir();
        s = new ChargeSessionStore(three);
        s.start("one", ChargeSessionStore.Charger.STOCK, WALL, MONO);
        long t = 0;
        for (int p = 40; p < 100; p++) {
            for (int k = 0; k < 6; k++, t += 10000) {
                double volts = Math.round((46 + p * 0.075 + k * 0.01) * 100) / 100d, amps = -(p < 85 ? 1.98 : 1.98 * Math.max(.15, 1 - (p - 85) * .06));
                s.sample(frame(t, p, volts, amps, 23 + (p % 5) * .25), p % 9 == 4 ? null : estimate(120.5 - p, p % 3 == 0 ? null : 60.25 - p / 2d, 100d));
            }
        }
        s.sampleCompletion(new ChargeSessionStore.Frame(WALL + t, MONO + t, value(0, MONO + t), value(100, MONO + t), value(53.5, MONO + t), value(-0.2, MONO + t), value(24, MONO + t)), null);
        s.stop(ChargeSessionStore.Stop.COMPLETE);
        s.start("one", ChargeSessionStore.Charger.HIGH_SPEED, WALL + 50_000_000L, MONO + 50_000_000L);
        t = 50_000_000L;
        for (int p = 20; p < 80; p++) {
            for (int k = 0; k < 3; k++, t += 10000) {
                if (p == 50 && k == 0) s.markGap();
                String version = p < 60 ? "fast-v3" : "fast-v4";
                ChargeSessionStore.Estimate est = new ChargeSessionStore.Estimate(version, 80d - p * .9, p % 7 == 0 ? null : 40d - p * .45, p < 70 ? 80d : 90d,
                        ChargeSessionStore.Source.FAST_REFERENCE, ChargeSessionStore.Source.PERSONAL, 3);
                s.sample(frame(t, p, 47 + p * .06, -6.5, p >= 55 && p < 62 ? 39.5 : 30d), est);
            }
        }
        s.stop(ChargeSessionStore.Stop.CHARGING_ENDED);
        s.start("one", ChargeSessionStore.Charger.STOCK, WALL + 90_000_000L, MONO + 90_000_000L);
        s.sample(frame(90_000_000L, 64, 0, false), estimate(30d, null, null));
        s.sample(frame(90_010_000L, 63, 0, false), estimate(29d, null, null));
        s.stop(ChargeSessionStore.Stop.STOPPED);
        emit(out, "three", three, HISTORIES);
    }

    // ------------------------------------------------------------------------------------------------ learned curves

    static final ChargeSessionStore.Summary.Coverage NONE = ChargeSessionStore.Summary.Coverage.NONE, ONE = ChargeSessionStore.Summary.Coverage.PROVISIONAL,
            TWO = ChargeSessionStore.Summary.Coverage.ROBUST, SPLIT = ChargeSessionStore.Summary.Coverage.DISAGREEING, JUMP = ChargeSessionStore.Summary.Coverage.JUMP;

    interface Minutes { Double at(int bin); }
    static ChargeSessionStore.Summary summary(ChargeSessionStore.Charger charger, int sessions, Object[] spans, Minutes minutes, int[] outside, int[] jump, Double... finish) {
        ChargeSessionStore.Summary.Coverage[] coverage = new ChargeSessionStore.Summary.Coverage[100];
        Arrays.fill(coverage, NONE);
        for (int i = 0; i < spans.length; i += 3) for (int bin = (Integer) spans[i]; bin < (Integer) spans[i + 1]; bin++) coverage[bin] = (ChargeSessionStore.Summary.Coverage) spans[i + 2];
        boolean[] hot = new boolean[100];
        for (int i = 0; outside != null && i < outside.length; i += 2) for (int bin = outside[i]; bin < outside[i + 1]; bin++) hot[bin] = true;
        List<ChargeSessionStore.Summary.Bin> bins = new ArrayList<>();
        for (int bin = 0; bin < 100; bin++) {
            ChargeSessionStore.Summary.Coverage c = coverage[bin];
            boolean usable = c == ONE || c == TWO;
            bins.add(new ChargeSessionStore.Summary.Bin(bin, c, c == NONE ? 0 : c == ONE ? 1 : 2, usable ? minutes.at(bin) : null, null, false, hot[bin]));
        }
        return new ChargeSessionStore.Summary(charger, sessions, Arrays.asList(finish), bins, jump);
    }

    private static void summaries(ParityExport.Json out) throws Exception {
        ChargeSessionStore.Charger STOCK = ChargeSessionStore.Charger.STOCK, FAST = ChargeSessionStore.Charger.HIGH_SPEED;
        Minutes taper = bin -> bin >= 95 ? 10d : 2.5;
        Random random = new Random(0x5eed24);
        List<ChargeSessionStore.Summary> all = new ArrayList<>();
        // LearnedCurveChartTest's shapes: learned span with gaps below, between and above, disagreeing stretches, finish starts.
        all.add(summary(STOCK, 2, new Object[]{18, 100, TWO}, taper, null, null, 46d));
        all.add(summary(STOCK, 1, new Object[]{0, 50, ONE}, taper, null, null));
        all.add(summary(FAST, 3, new Object[]{10, 30, ONE, 32, 40, TWO, 41, 45, ONE, 50, 54, SPLIT, 60, 70, TWO, 71, 72, ONE, 75, 80, SPLIT, 85, 90, SPLIT, 92, 100, ONE},
                bin -> 1 + bin * .05, null, null, 91.5d, 95d));
        all.add(summary(STOCK, 2, new Object[]{20, 40, SPLIT}, taper, null, null));
        all.add(summary(FAST, 1, new Object[]{}, taper, new int[]{30, 40}, null));
        all.add(summary(FAST, 2, new Object[]{20, 30, TWO, 45, 100, TWO}, bin -> bin < 80 ? .55 : 1.6 + (bin - 80) * .21, new int[]{30, 35, 38, 41, 42, 44}, null, Double.NaN, 101d, 60d));
        all.add(summary(STOCK, 0, new Object[]{0, 100, TWO}, taper, null, null));
        // LearnedJumpTest's: the scooter's own jump, brisk percents inside it drawn as the jump, a jump too wide or reversed.
        all.add(summary(FAST, 2, new Object[]{30, 84, TWO, 84, 95, JUMP, 95, 100, TWO}, bin -> bin < 84 ? 1.8 : bin < 95 ? .3 : 1.6, null, new int[]{83, 95, 2}, 50d));
        all.add(summary(FAST, 2, new Object[]{30, 100, TWO}, bin -> bin > 83 && bin < 95 ? (bin % 2 == 0 ? .5 : .9) : 1.8, null, new int[]{83, 95}));
        all.add(summary(FAST, 1, new Object[]{30, 84, ONE, 84, 95, JUMP, 95, 100, ONE}, bin -> 1.7, null, null));
        all.add(summary(FAST, 1, new Object[]{30, 100, ONE}, bin -> 1.7, null, new int[]{95, 83}));
        // Odd minutes: zero, negative, NaN and infinite where the coverage says usable (drawn as none), a tiny largest.
        all.add(summary(STOCK, 1, new Object[]{0, 100, ONE}, bin -> bin == 10 ? 0d : bin == 11 ? -1d : bin == 12 ? Double.NaN : bin == 13 ? Double.POSITIVE_INFINITY : .013 * (1 + bin % 4), null, null));
        all.add(summary(STOCK, 4, new Object[]{5, 99, TWO}, bin -> 14.1 + bin * 0.01, null, null, 0d));
        for (int k = 0; k < 8; k++) {
            List<Object> spans = new ArrayList<>();
            int at = random.nextInt(20);
            ChargeSessionStore.Summary.Coverage[] kinds = {NONE, ONE, TWO, SPLIT};
            while (at < 100) { int to = Math.min(100, at + 1 + random.nextInt(18)); spans.add(at); spans.add(to); spans.add(kinds[random.nextInt(4)]); at = to; }
            final double scale = .2 + random.nextDouble() * 6;
            final long seed = random.nextLong();
            int[] hot = random.nextBoolean() ? new int[]{40 + k, 47 + k} : null;
            all.add(summary(k % 2 == 0 ? STOCK : FAST, 1 + random.nextInt(5), spans.toArray(), bin -> scale * (1 + ((seed >>> (bin % 60)) & 7) / 7.0), hot, null,
                    random.nextBoolean() ? Double.valueOf(random.nextInt(100)) : 100d));
        }
        // Learned from recordings through the production store (ChargeSessionStore.Curve.summary).
        File learned = dir();
        ChargeSessionStore s = new ChargeSessionStore(learned);
        for (int r = 0; r < 3; r++) {
            ChargeSessionStore.Charger charger = r == 2 ? FAST : STOCK;
            s.start("one", charger, WALL + r * 100_000_000L, MONO + r * 100_000_000L);
            long t = r * 100_000_000L;
            int from = r == 1 ? 55 : 30;
            for (int p = from; p < 100; p++) {
                double minutes = charger == STOCK ? (p < 85 ? 1.6 + r * .05 : 1.6 + (p - 85) * .32) : (p < 80 ? .9 : .9 + (p - 80) * .2);
                long span = Math.round(minutes * 60000);
                for (long k = 0; k < span; k += 10000, t += 10000) {
                    double amps = charger == STOCK ? (p < 85 ? 1.98 : 1.98 * Math.max(.15, 1 - (p - 85) * .06)) : (p < 80 ? 6.5 : 6.5 * Math.max(.15, 1 - (p - 80) * .05));
                    s.sample(frame(t, p, Math.round((46 + p * 0.075) * 100) / 100d, -amps, charger == FAST ? 30d : 23d), null);
                }
            }
            s.sampleCompletion(new ChargeSessionStore.Frame(WALL + t, MONO + t, value(0, MONO + t), value(100, MONO + t), value(53.5, MONO + t), value(-0.2, MONO + t), value(24, MONO + t)), null);
            s.stop(ChargeSessionStore.Stop.COMPLETE);
        }
        java.util.Map<String, ChargeSessionStore.Curve> curves = new ChargeSessionStore(learned).snapshot().curves;
        List<String> keys = new ArrayList<>(curves.keySet());
        Collections.sort(keys);
        for (String key : keys) all.add(curves.get(key).summary());

        for (ChargeSessionStore.Summary summary : all) {
            out.open('{').key("charger").str(summary.charger.name()).key("sessions").num(summary.qualifiedSessions)
                    .key("jump").str(summary.jumpFrom + "," + summary.jumpTo + "," + summary.jumpRecordings);
            StringBuilder finish = new StringBuilder();
            for (Double at : summary.finishStarts) finish.append(finish.length() == 0 ? "" : " ").append(d(at));
            out.key("finish").str(finish.toString()).key("bins").open('[');
            for (ChargeSessionStore.Summary.Bin bin : summary.bins)
                out.str(String.join(" ", n(bin.percent), bin.coverage.name(), n(bin.sessions), d(bin.minutes), d(bin.watts), b(bin.finishCovered), b(bin.outsideTemperature)));
            out.close(']');
            LearnedCurveChart chart = LearnedCurveChart.of(summary);
            out.key("signature").str(chart.signature());
            out.key("chart").str(String.join(" ", n(chart.recordings), n(chart.unlisted), n(chart.finishFrom), e(chart.scaleMax), n(chart.slowest), d(chart.toFullMinutes),
                    n(chart.toFullFrom), b(chart.outsideTemperature), n(chart.jumpFrom), n(chart.jumpTo), chart.why().name(), b(chart.any()), n(chart.learnedFrom()),
                    n(chart.learnedTo()), b(chart.jumps())));
            out.key("runs").str(chart.runs.toString()).key("learned").str(chart.learned.toString()).key("gaps").str(chart.gaps.toString()).key("legend").str(chart.legend().toString());
            Words words = new Words();
            out.key("words").open('[');
            out.str(words.title(chart.charger)).str(words.recordings(chart.recordings)).str(words.axis()).str(words.finish());
            if (chart.scaleMax > 0) out.str(words.minutes(chart.scaleMax));
            if (chart.any()) out.str(words.learned(chart.learnedFrom(), chart.learnedTo()));
            if (chart.finishFrom >= 0) out.str(words.finishFrom(chart.finishFrom));
            if (chart.jumps()) out.str(words.jump(chart.jumpFrom, chart.jumpTo));
            for (LearnedCurveChart.Gap gap : chart.gaps) out.str(words.gap(gap));
            if (chart.unlisted > 0) out.str(words.more(chart.unlisted));
            if (Double.isFinite(chart.toFullMinutes)) out.str(words.toFull(chart.toFullFrom, chart.toFullMinutes));
            for (LearnedCurveChart.Run run : chart.runs) out.str(words.spokenRun(run.coverage, run.from, run.to));
            for (ChargeSessionStore.Summary.Coverage kind : chart.legend()) out.str(words.kind(kind));
            out.close(']');
            out.close('}');
        }
        // LearnedCurveChart.of over lists: stock first, curves without a recording left out.
        out.open('{').key("list").str("of");
        List<LearnedCurveChart> charts = LearnedCurveChart.of(Arrays.asList(all.get(2), null, all.get(6), all.get(0), all.get(4)));
        StringBuilder order = new StringBuilder();
        for (LearnedCurveChart c : charts) order.append(order.length() == 0 ? "" : " ").append(c.charger.name()).append(':').append(c.recordings);
        out.key("order").str(order.toString()).close('}');
    }


    /**
     * LearnedCurveWords' bodies, line for line: that class implements LearnedCurveCard.Words, an interface inside an
     * Android view, so the JVM suite cannot compile it. A change there must be copied here (and to Swift's port).
     */
    static final class Words {
        String title(ChargeSessionStore.Charger charger) { return charger == ChargeSessionStore.Charger.HIGH_SPEED ? T.statsChargeHighSpeedCharger() : T.statsChargeStockCharger(); }
        String recordings(int count) { return T.moreLearnedRecordings(count, count); }
        String axis() { return T.moreLearnedAxis(); }
        String minutes(double value) {
            boolean whole = Math.abs(value - Math.rint(value)) < 1e-6;
            return T.statsChargeDurationMinutes(whole ? Fmt.integer(Math.round(value)) : Fmt.decimal(Locale.getDefault(), value, 1));
        }
        String percent(int value) { return T.fmtPercent(Fmt.integer(value)); }
        String kind(ChargeSessionStore.Summary.Coverage kind) {
            switch (kind) {
                case PROVISIONAL: return T.moreLearnedKindOne();
                case ROBUST: return T.moreLearnedKindAgree();
                case DISAGREEING: return T.moreLearnedKindDisagree();
                case JUMP: return T.moreLearnedKindJump();
                default: return T.moreLearnedKindNone();
            }
        }
        String finish() { return T.moreLearnedKindFinish(); }
        String learned(int from, int to) { return T.moreLearnedSpan(Fmt.integer(from), Fmt.integer(to)); }
        String finishFrom(int from) { return T.moreLearnedFinishFrom(Fmt.integer(from)); }
        String jump(int from, int to) { return T.moreLearnedJump(Fmt.integer(from), Fmt.integer(to)); }
        String gap(LearnedCurveChart.Gap gap) {
            switch (gap.where) {
                case BELOW: return T.moreLearnedGapBelow(Fmt.integer(gap.to));
                case ABOVE: return T.moreLearnedGapAbove(Fmt.integer(gap.from));
                case DISAGREE: return T.moreLearnedGapDisagree(Fmt.integer(gap.from), Fmt.integer(gap.to));
                case TEMPERATURE: return T.moreLearnedGapTemperature(Fmt.integer(gap.from), Fmt.integer(gap.to));
                default: return T.moreLearnedGapBetween(Fmt.integer(gap.from), Fmt.integer(gap.to));
            }
        }
        String more(int count) { return T.moreLearnedGapMore(count, count); }
        String toFull(int from, double minutes) {
            long whole = Math.round(minutes);
            String duration = whole >= 60 ? T.statsChargeDurationHours(Fmt.integer(whole / 60), Fmt.integer(whole % 60)) : T.statsChargeDurationMinutes(Fmt.integer(whole));
            return T.moreLearnedToFull(Fmt.integer(from), duration);
        }
        String spokenRun(ChargeSessionStore.Summary.Coverage kind, int from, int to) { return T.moreLearnedSpokenRun(kind(kind), Fmt.integer(from), Fmt.integer(to)); }
        String emptyTitle() { return T.moreLearnedEmptyTitle(); }
        String empty() { return T.moreLearnedEmpty(); }
        String unusable() { return T.moreLearnedNoneUsable(); }
        String temperature() { return T.moreLearnedTemperature(); }
        String tooLittle() { return T.moreLearnedTooLittle(); }
    }

    private static void nice(Cases c) {
        double[] values = {0.013, 0.1, 0.105, 0.94, 1, 1.0000000001, 1.05, 1.19, 1.2, 1.21, 1.5, 2, 2.4, 2.5, 2.51, 3, 3.9, 4, 4.4, 5, 5.5, 6, 7.9, 8, 8.4, 9.4, 10, 10.5, 13.9, 14.8, 15, 25, 99, 120, 1234.5};
        for (double v : values) c.add(in(d(v)), e(LearnedCurveChart.niceCeiling(v)));
        Words words = new Words();
        for (double v : new double[]{0.3, 1, 1.2, 2.5, 5, 10, 12, 15, 0.0000001, 2.9999999}) c.add(in("minutes", d(v)), words.minutes(v));
        for (double m : new double[]{0, 0.4, 0.5, 59.4, 59.5, 60, 61, 125.5, 600}) c.add(in("toFull", d(m)), words.toFull(18, m));
        for (int k : new int[]{0, 1, 2, 5}) c.add(in("counts", n(k)), words.recordings(k), words.more(k), words.percent(k * 25));
        c.add(in("states"), words.emptyTitle(), words.empty(), words.unusable(), words.temperature(), words.tooLittle());
    }

    // ------------------------------------------------------------------------------------------------ history bars and the trace line

    private static void bars(Cases c) {
        for (float w = -2; w <= 700; w += 1f) c.add(in("max", f(w)), n(ChargeHistoryBars.maxBars(w)), n(ChargeHistoryBars.slots(w, 3)), n(ChargeHistoryBars.slots(w, 10)));
        for (float w : new float[]{Float.NaN, 0, 100, 287.5f, 333.3f, 520}) for (int count = -1; count <= 13; count++) c.add(in("width", f(w), n(count)), f(ChargeHistoryBars.barWidth(w, count)));
        // Lists: the recordings' charges (newest first, as the store gives them), plus hand-made ones with holes.
        List<List<String>> lists = new ArrayList<>(HISTORIES);
        lists.add(Collections.emptyList());
        lists.add(Arrays.asList(charge(42, 90, 7_800_000), charge(Double.NaN, Double.NaN, 0), charge(80, 70, 60_000), charge(10, 100, -5)));
        lists.add(Arrays.asList(charge(Double.NaN, 50, 1000), charge(Double.NaN, Double.NaN, 0)));
        List<String> many = new ArrayList<>();
        for (int i = 0; i < 15; i++) many.add(charge(5 * i, 5 * i + 1 + i * 6, i * 60_000L));
        lists.add(many);
        for (List<String> list : lists) {
            List<ChargeHistoryBars.Charge> charges = new ArrayList<>();
            for (String text : list) charges.add(parse(text));
            for (int slots : new int[]{0, 4, 7, 12}) {
                StringBuilder fills = new StringBuilder();
                for (double fill : ChargeHistoryBars.fills(charges, slots)) fills.append(fills.length() == 0 ? "" : ",").append(d(fill));
                ChargeHistoryBars.Charge last = ChargeHistoryBars.last(charges);
                c.add(in("fills", String.join(";", list), n(slots)), fills.toString(), ChargeHistoryBars.line(false, charges).name(), ChargeHistoryBars.line(true, charges).name(),
                        last == null ? "-" : String.join(",", d(last.from), d(last.to), n(last.ms)), d(charges.isEmpty() ? 0 : charges.get(0).gained()));
            }
        }
        c.add(in("fills-null"), ChargeHistoryBars.line(false, null).name(), String.valueOf(ChargeHistoryBars.fills(null, 3).length));
    }
    static String charge(double from, double to, long ms) { return String.join(",", d(from), d(to), n(ms)); }
    static ChargeHistoryBars.Charge parse(String text) {
        String[] p = text.split(",");
        return new ChargeHistoryBars.Charge(Double.longBitsToDouble(Long.parseUnsignedLong(p[0].substring(1), 16)),
                Double.longBitsToDouble(Long.parseUnsignedLong(p[1].substring(1), 16)), Long.parseLong(p[2]));
    }

    private static void trace(Cases c) {
        for (String v : new String[]{null, "", "   ", "ut5-fast-cvpoint-v11.stitch-v1.temps-v1", " charge-estimate-v9 ", "v1", ".hidden", "a.b", "a-b-c.d-e", "no-dots-here", "x."}) {
            List<String> outs = new ArrayList<>();
            outs.add(s(ChargeTraceDetail.shortVersion(v)));
            for (ChargeTraceDetail.Rung r : ChargeTraceDetail.Rung.values()) outs.add(s(ChargeTraceDetail.shown(v, r)));
            c.add(Arrays.asList("version", s(v)), outs);
        }
        float[] widths = {Float.NaN, Float.POSITIVE_INFINITY, -1, 0, 80, 120, 199.5f, 200, 200.5f, 320};
        for (float full : widths) for (float version : widths) for (float room : new float[]{Float.NaN, 0, 120, 200, 320})
            c.add(in("pick", f(full), f(version), f(100), f(room)), ChargeTraceDetail.pick(full, version, 100, room).name());
    }

    // ------------------------------------------------------------------------------------------------ the time tile

    static String sw(ChargeTimeReadings.Switch s) {
        return String.join(" ", n(s.resting), n(s.target), n(s.direction), f(s.progress), b(s.dragging), b(s.atRest()), f(s.goal()),
                f(ChargeTimeReadings.dotFill(s, ChargeTimeReadings.LIMIT)), f(ChargeTimeReadings.dotFill(s, ChargeTimeReadings.FULL)));
    }

    private static void tile(Cases c) {
        for (float p = -0.2f; p <= 1.25f; p += 0.05f) for (int dir : new int[]{-1, 1})
            c.add(in("fade", f(p), n(dir)), f(ChargeTimeReadings.outgoingAlpha(p)), f(ChargeTimeReadings.incomingAlpha(p)), f(ChargeTimeReadings.outgoingShift(p, dir)), f(ChargeTimeReadings.incomingShift(p, dir)));
        c.add(in("fade", f(Float.NaN), n(1)), f(ChargeTimeReadings.outgoingAlpha(Float.NaN)), f(ChargeTimeReadings.incomingAlpha(Float.NaN)), f(ChargeTimeReadings.outgoingShift(Float.NaN, 1)), f(ChargeTimeReadings.incomingShift(Float.NaN, 1)));
        for (int from = 0; from < 2; from++) for (int rtl = 0; rtl < 2; rtl++) c.add(in("tapDirection", n(from), b(rtl == 1)), n(ChargeTimeReadings.tapDirection(from, rtl == 1)));
        // Scripts through the switch: ops, and the state (and any returned reading) after each.
        String[][] scripts = {
                {"tap 0", "step 0.3", "step 0.7", "step 1"},
                {"tap 1", "step 0.5", "tap 0", "step 0.2", "step 0"},
                {"tap 0", "step 0.5", "tap 0", "tap 0", "step 1"},
                {"startDrag", "drag -0.2", "drag -0.45", "release 0", "step 1"},
                {"startDrag", "drag 0.3", "release 0", "step 0"},
                {"startDrag", "drag 0.1", "release 1", "step 1"},
                {"startDrag", "drag -0.6", "release 1", "step 0"},
                {"startDrag", "drag 0", "release -1"},
                {"startDrag", "drag 0.9", "cancel", "step 0"},
                {"tap 0", "step 0.4", "startDrag", "drag 2", "release 0", "settle"},
                {"rest 1", "tap 1", "step 0.6", "settle", "tap 0", "rest 0"},
                {"drag 0.5", "release 0", "cancel", "tap 0", "startDrag", "tap 0", "step 0.5", "drag -1", "release -1"},
                {"startDrag", "drag NaN", "release 0", "step NaN", "step 1.5"},
        };
        for (String[] script : scripts) {
            ChargeTimeReadings.Switch s = new ChargeTimeReadings.Switch();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                String result = "";
                switch (p[0]) {
                    case "tap": result = n(s.tap(p[1].equals("1"))); break;
                    case "step": s.step(Float.parseFloat(p[1])); break;
                    case "startDrag": s.startDrag(); break;
                    case "drag": s.drag(Float.parseFloat(p[1])); break;
                    case "release": result = n(s.release(Integer.parseInt(p[1]))); break;
                    case "cancel": s.cancelDrag(); break;
                    case "settle": s.settle(); break;
                    case "rest": s.rest(Integer.parseInt(p[1])); break;
                    default: throw new IllegalStateException(op);
                }
                outs.add(result + "|" + sw(s));
            }
            c.add(Arrays.asList(script), outs);
        }
        String[][] touches = {
                {"begin 1", "changed 1", "changed 0", "cut", "cut", "end", "cut"},
                {"begin 0", "changed 0", "changed 1", "cut", "begin 1", "end"},
                {"cut", "begin 1", "cut", "changed 1", "begin 0", "changed 1"},
        };
        for (String[] script : touches) {
            ChargeTimeReadings.Touch t = new ChargeTimeReadings.Touch();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                String result = "";
                switch (p[0]) {
                    case "begin": t.begin(p[1].equals("1")); break;
                    case "end": t.end(); break;
                    case "cut": result = b(t.cut()); break;
                    case "changed": result = b(t.changed(p[1].equals("1"))); break;
                    default: throw new IllegalStateException(op);
                }
                outs.add(result + "|" + t.phase + " " + b(t.own()) + " " + b(t.dead()));
            }
            c.add(Arrays.asList(script), outs);
        }
    }


    // ------------------------------------------------------------------------------------------------ Live charging

    /** The scripts' clock: a wall time as minutes since the epoch ("@29999999"), so Swift formats it the same way. */
    static String clock(long wall) { return "@" + Math.floorDiv(wall, 60_000L); }

    static String card(ChargeLiveState s) {
        return String.join("|", s.kind.name(), s.title, s.text, s(s.subText), s(s.publicTitle), s(s.publicText), s(s.publicSubText), n(s.progress), n(s.max),
                n(s.watts), s.detail.id, n(s.percent), n(s.dialPercent), s.dialTitle, s(s.finish));
    }
    static String update(ChargeLiveUpdate u) {
        StringBuilder out = new StringBuilder();
        for (ChargeLiveUpdate.Segment g : u.segments) out.append(g.length).append(':').append(g.role.name()).append(',');
        out.append('/');
        for (ChargeLiveUpdate.Point p : u.points) out.append(p.position).append(':').append(p.role.name()).append(',');
        return out + "|" + u.progress + "|" + b(u.indeterminate) + "|" + s(u.shortCritical);
    }
    static ChargeLiveState.Input input(String[] p) {
        ChargeLiveState.Input in = new ChargeLiveState.Input();
        in.percent = p[0].equals("-") ? null : Integer.valueOf(p[0]);
        in.percentStale = p[1].equals("1");
        in.limit = p[2].equals("-") ? null : Integer.valueOf(p[2]);
        in.minutesLeft = p[3].equals("-") ? null : Double.longBitsToDouble(Long.parseUnsignedLong(p[3].substring(1), 16));
        in.watts = p[4].equals("-") ? null : Double.longBitsToDouble(Long.parseUnsignedLong(p[4].substring(1), 16));
        in.waiting = p[5].equals("1");
        in.startWallMs = Long.parseLong(p[6]);
        in.doneByWallMs = Long.parseLong(p[7]);
        in.reconnecting = p[8].equals("1");
        in.scooter = p[9].equals("<null>") ? null : p[9];
        in.detail = ChargeLiveState.Detail.of(p[10]);
        in.nowWall = Long.parseLong(p[11]);
        return in;
    }

    private static void liveCards(Cases c) {
        String[] percents = {"-", "0", "72", "100", "130", "-4"}, limits = {"-", "0", "80", "100"};
        String[] minutes = {"-", d(Double.NaN), d(0.4), d(42.6), d(-3d)}, watts = {"-", d(0.5), d(412.49), d(Double.POSITIVE_INFINITY)};
        String[] kinds = {"0 0", "1 0", "0 1", "1 1"};
        String[] details = {"details", "level", "hidden", "bogus"};
        int i = 0;
        for (String pct : percents) for (String limit : limits) for (String m : minutes) for (String w : watts) for (String kind : kinds) {
            i++;
            String stale = i % 3 == 0 ? "1" : "0", detail = details[i % 4], name = i % 5 == 0 ? "" : i % 7 == 0 ? "<null>" : "Blue";
            String doneBy = i % 2 == 0 ? "0" : "1800003600000";
            String[] in = {pct, stale, limit, m, w, kind.substring(0, 1), "1800001200000", doneBy, kind.substring(2), name, detail, "1800000000000"};
            ChargeLiveState state = ChargeLiveState.of(input(in), ParityExportChargingViews::clock);
            Integer alert = i % 4 == 0 ? Integer.valueOf(90) : i % 4 == 1 ? null : i % 4 == 2 ? Integer.valueOf(100) : Integer.valueOf(0);
            c.add(Arrays.asList(in).toArray(new String[0]), card(state), update(ChargeLiveUpdate.of(state, alert)), update(ChargeLiveUpdate.of(state, alert, ChargeLiveState.Chip.FINISH)),
                    n(alert), String.valueOf(state.dedupeKey));
        }
    }

    private static void liveRules(Cases c) {
        for (String id : new String[]{"details", "level", "hidden", "", "LEVEL", "finish", "<null>"}) {
            String v = id.equals("<null>") ? null : id;
            c.add(in("of", id), ChargeLiveState.Detail.of(v).id, ChargeLiveState.Chip.of(v).id);
        }
        for (Integer limit : new Integer[]{null, 0, 1, 50, 80, 99, 100, 120}) c.add(in("finishAt", n(limit)), n(ChargeLiveHold.finishAt(limit)));
        for (int i = 0; i < 128; i++) {
            boolean[] v = new boolean[7];
            for (int k = 0; k < 7; k++) v[k] = (i >> k & 1) != 0;
            c.add(in("cardShown", b(v[0]), b(v[1]), b(v[2]), b(v[3]), b(v[4]), b(v[5]), b(v[6])), b(ChargeLiveHold.cardShown(v[0], v[1], v[2], v[3], v[4], v[5], v[6])));
        }
        for (int i = 0; i < 32; i++) for (int[] levels : new int[][]{{80, 80}, {79, 80}, {100, 99}}) {
            boolean[] v = new boolean[5];
            for (int k = 0; k < 5; k++) v[k] = (i >> k & 1) != 0;
            c.add(in("announced", b(v[0]), b(v[1]), n(levels[0]), n(levels[1]), b(v[2]), b(v[3]), b(v[4])),
                    b(ChargeLiveHold.alreadyAnnounced(v[0], v[1], levels[0], levels[1], v[2], v[3], v[4])));
        }
        for (ChargeLiveState.Kind kind : ChargeLiveState.Kind.values()) for (int i = 0; i < 4; i++)
            c.add(in("recordingStopped", b((i & 1) != 0), b((i & 2) != 0), kind.name()), b(ChargeLiveUpdate.recordingStopped((i & 1) != 0, (i & 2) != 0, kind)));
        // Words: the card's own, or the paused recording's, for each lock screen choice, kind and level.
        for (String[] in : new String[][]{{"72", "0", "80", d(30d), d(400d), "0", "0", "0", "0", "Blue", "details", "1800000000000"},
                {"72", "0", "80", d(30d), d(400d), "0", "0", "0", "1", "Blue", "level", "1800000000000"},
                {"-", "0", "-", "-", "-", "1", "1800001200000", "0", "0", "Blue", "hidden", "1800000000000"},
                {"55", "1", "-", "-", "-", "0", "0", "0", "0", "<null>", "level", "1800000000000"}}) {
            ChargeLiveState state = ChargeLiveState.of(input(in), ParityExportChargingViews::clock);
            for (int stopped = 0; stopped < 2; stopped++) for (int level = 0; level < 2; level++) {
                ChargeLiveUpdate.Words w = ChargeLiveUpdate.words(state, stopped == 1, "Charge recording is active", level == 1 ? ChargeLiveUpdate::recordingLevelTitle : null,
                        "Stock charger · charger stopped");
                List<String> ins = new ArrayList<>(Arrays.asList("words", b(stopped == 1), b(level == 1)));
                ins.addAll(Arrays.asList(in));
                c.add(ins, Arrays.asList(w.title, w.text, s(w.publicTitle), s(w.publicText)));
            }
        }
        c.add(in("labels"), ChargeLiveState.actionLabel(), ChargeLiveState.estimatingText().render(), ChargeLiveUpdate.recordingLevelTitle(64));
        // The dial's number: widths as a scripted measure (7 px a character, 4 px a space).
        for (float room : new float[]{10, 20, 25, 28, 30, 40, 60}) for (float floor : new float[]{6, 9})
            for (String[] t : new String[][]{{"72%", "72"}, {"100 %", "100"}, {"%100", "100"}}) {
                ChargeLiveState.DialFit fit = ChargeLiveState.dialFit(t[0], t[1], 12, floor, room, ParityExportChargingViews::measure);
                c.add(Arrays.asList("dial", t[0], t[1], f(12), f(floor), f(room)), Arrays.asList(fit.text, f(fit.size)));
            }
        // Reposts: a card's key, the power's pace, a lost and regained reading.
        String[][] reposts = {
                {"post 0 72 - 400", "due 1000 72 - 400", "due 5000 72 - 405", "due 31000 72 - 405", "due 31000 72 - 411", "due 31000 72 - 450", "post 31000 72 - 450",
                        "due 32000 72 - 450", "due 33000 72 - -", "due 34000 73 - 450", "reset", "due 35000 73 - 450", "post 36000 - - -", "due 37000 73 - 450"},
                {"due 0 50 80 1000", "post 0 50 80 1000", "due 40000 50 80 1099", "due 40000 50 80 1100", "due 40000 50 80 900", "due 40000 50 80 899"},
        };
        for (String[] script : reposts) {
            ChargeLiveState.Reposts r = new ChargeLiveState.Reposts();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                if (p[0].equals("reset")) { r.reset(); outs.add(""); continue; }
                long now = Long.parseLong(p[1]);
                ChargeLiveState state = p[2].equals("-") && p[0].equals("post") && p[4].equals("-") ? null : ChargeLiveState.of(input(new String[]{p[2], "0", p[3], d(30d),
                        p[4].equals("-") ? "-" : d(Double.parseDouble(p[4])), "0", "0", "0", "0", "Blue", "details", "1800000000000"}), ParityExportChargingViews::clock);
                if (p[0].equals("post")) { r.posted(state, now); outs.add(""); } else outs.add(b(r.due(state, now)));
            }
            c.add(Arrays.asList(script), outs);
        }
    }
    static double measure(String text) {
        double w = 0;
        for (int i = 0; i < text.length(); i++) w += text.charAt(i) == ' ' ? 4 : 7;
        return w;
    }

    static String hold(ChargeLiveHold h, long now) {
        StringBuilder stops = new StringBuilder();
        for (ChargeLiveHold.Stopped s : h.stopped(now)) stops.append(s.profile).append(':').append(s.best).append(':').append(s.ageMs).append(',');
        return b(h.active()) + " " + b(h.reconnecting()) + " " + h.deadline() + " " + h.nextCheck() + " " + stops;
    }

    /**
     * Scripted charges on a scripted clock (monotonic ms; wall = 1.8e12 + mono): each step hands the hold its facts and
     * builds the card and its bar from the same reading. "t mono enabled connected charging scheduled percent limit profile
     * minutes watts" with "-" for null, then the op (leave, step, shown, opened, stop, restore, stopped).
     */
    private static void liveScripts(Cases c) {
        String[][] scripts = {
                // A charge to an 80% limit: armed on leave, the card follows the level, then finished at 79%.
                {"leave 0 1 1 1 0 60 80 a 40 410", "step 15000 1 1 1 0 62 80 a 36 405", "step 600000 1 1 1 0 75 80 a 9 300", "step 900000 1 1 0 0 79 80 a - -",
                        "step 905000 1 1 1 0 79 80 a 1 50"},
                // An unplug below the limit: a fresh off reading, then off past UNPLUG_MS; and a gap in the readings.
                {"leave 0 1 1 1 0 40 - a 120 600", "step 15000 1 1 0 0 41 - a - -", "step 20000 1 1 0 0 41 - a - -", "step 20001 1 1 0 0 41 - a - -"},
                {"leave 0 1 1 1 0 40 - a 120 600", "step 15000 1 1 - 0 - - a - -", "step 100000 1 1 - 0 - - a - -", "step 195001 1 1 - 0 - - a - -"},
                // A pause for a schedule: off with a schedule waiting holds; the card waits for the start.
                {"leave 0 1 1 0 1 55 90 a - -", "step 60000 1 1 0 1 55 90 a - -", "step 1200000 1 1 1 0 56 90 a 50 400", "step 1300000 1 1 0 0 56 90 a - -",
                        "step 1305001 1 1 0 0 56 90 a - -"},
                // A lost link: reconnecting inside the window, back, then lost past RECONNECT_MS.
                {"leave 0 1 1 1 0 50 - a 60 500", "step 10000 1 0 - 0 - - a - -", "step 28000 1 0 - 0 - - a - -", "step 29000 1 1 1 0 51 - a 58 500",
                        "step 30000 1 0 - 0 - - a - -", "step 48001 1 0 - 0 - - a - -"},
                // Stop: no arming again for this charge or this scooter; another scooter arms; the charge ends; opened clears.
                {"leave 0 1 1 1 0 50 - a 60 500", "stop 1000 50 a", "leave 2000 1 1 1 0 51 - a 58 500", "leave 3000 1 1 1 0 51 - b 58 500", "shown",
                        "step 5000 1 1 1 0 53 - a 50 500", "step 6000 1 1 1 0 50 - a 50 500", "leave 7000 1 1 1 0 50 - a 50 500", "stop 8000 50 a",
                        "step 9000 1 1 0 0 50 - a - -", "step 189001 1 1 0 0 50 - a - -", "leave 190000 1 1 1 0 50 - a 40 500", "stop 191000 - a",
                        "opened a", "leave 192000 1 1 1 0 50 - a 40 500"},
                // A restart: a new hold takes back stored Stops (and drops expired or odd ones); the setting turned off; the time limit.
                {"restore a 70 1000 5000", "restore b 200 5000 5000", "restore c 10 43200000 5000", "restore - 10 1 5000", "stopped 6000",
                        "leave 7000 1 1 1 0 70 - a 30 500", "leave 8000 1 1 1 0 20 - c 30 500", "step 9000 0 1 1 0 21 - c 30 500",
                        "leave 10000 1 1 1 0 21 - c 30 500", "step 43210000 1 1 1 0 99 - c 1 50"},
                // Not armed: setting off, not connected, not charging; a scheduled start arms; the clock going back.
                {"leave 0 0 1 1 0 50 - a 30 400", "leave 0 1 0 - 0 - - a - -", "leave 0 1 1 0 0 50 - a - -", "leave 1000 1 1 - 1 - - a - -", "step 500 1 1 - 1 - - a - -"},
                // More than eight Stops: the oldest goes first.
                {"stop 0 10 p1", "stop 1 10 p2", "stop 2 10 p3", "stop 3 10 p4", "stop 4 10 p5", "stop 5 10 p6", "stop 6 10 p7", "stop 7 10 p8", "stop 8 10 p9",
                        "stop 9 12 p3", "stopped 10"},
        };
        for (String[] script : scripts) {
            ChargeLiveHold h = new ChargeLiveHold();
            List<String> outs = new ArrayList<>();
            long last = 0;
            for (String op : script) {
                String[] p = op.split(" ");
                String result = "";
                // Ops without a time of their own (shown, opened) happen at the last step's time.
                long now = p.length > 1 && !p[0].equals("opened") && !p[0].equals("restore") ? Long.parseLong(p[1]) : p[0].equals("restore") ? Long.parseLong(p[4]) : last;
                last = now;
                switch (p[0]) {
                    case "leave": case "step": {
                        ChargeLiveHold.Facts f = new ChargeLiveHold.Facts(p[2].equals("1"), p[3].equals("1"), p[4].equals("-") ? null : Boolean.valueOf(p[4].equals("1")),
                                p[5].equals("1"), p[6].equals("-") ? null : Integer.valueOf(p[6]), p[7].equals("-") ? null : Integer.valueOf(p[7]), p[8]);
                        result = p[0].equals("leave") ? b(h.leave(now, f)) : h.step(now, f).name();
                        ChargeLiveState.Input in = new ChargeLiveState.Input();
                        in.percent = f.percent; in.limit = f.limit; in.minutesLeft = p[9].equals("-") ? null : Double.valueOf(p[9]);
                        in.watts = p[10].equals("-") ? null : Double.valueOf(p[10]); in.waiting = f.scheduled && !Boolean.TRUE.equals(f.charging);
                        in.startWallMs = in.waiting ? WALL + 1_200_000 : 0; in.reconnecting = h.reconnecting(); in.scooter = "Blue"; in.nowWall = WALL + now;
                        ChargeLiveState state = ChargeLiveState.of(in, ParityExportChargingViews::clock);
                        result += "|" + card(state) + "|" + update(ChargeLiveUpdate.of(state, null, ChargeLiveState.Chip.FINISH));
                        break;
                    }
                    case "shown": h.shown(); break;
                    case "opened": h.opened(p[1]); break;
                    case "stop": h.stop(p[2].equals("-") ? null : Integer.valueOf(p[2]), p[3], now); break;
                    case "restore": h.restoreStopped(p[1].equals("-") ? null : p[1], Integer.parseInt(p[2]), Long.parseLong(p[3]), now); break;
                    case "stopped": break;
                    default: throw new IllegalStateException(op);
                }
                outs.add(result + "#" + hold(h, now));
            }
            c.add(Arrays.asList(script), outs);
        }
    }


    // ------------------------------------------------------------------------------------------------ ChargeEvidence

    static final String EA = "0b0c5e9e-2d1f-4c3a-9a51-7f5b2e8d1c00", EB = "9f8e7d6c-5b4a-4321-8fed-cba987654321";
    static final long EWALL = 1_792_026_000_000L;

    /** ChargeEvidenceTest's saved-record encoding for these values. */
    static String encoded(int mode, long armed, long start, int outcome, long outcomeWall, int test, long testWall) {
        return "5|" + mode + "|480|" + start + "|" + (start / 1000 - 21600) + "|" + (start + 86_400_000L) + "|" + armed + "|90.0|0.0|false|0|0|-1.0|55.0|"
                + outcome + "|" + outcomeWall + "|" + (outcome == 0 ? 0 : start) + "|" + (outcome == 0 ? "-1.0" : "56.0")
                + "|1|0|-1|0|" + (outcome == 0 ? "-1.0" : "55.0") + "|false|" + testWall + "|" + (testWall == 0 ? 0 : testWall + 120_000) + "|0|" + test + "|-1|false";
    }

    static final class EvidenceRig {
        final java.util.concurrent.atomic.AtomicLong wall = new java.util.concurrent.atomic.AtomicLong(EWALL), elapsed = new java.util.concurrent.atomic.AtomicLong(1_000_000);
        final List<CommandLog.Record> log = new ArrayList<>();
        final java.util.Map<String, String> records = new java.util.HashMap<>();
        final File dir;
        ChargeEvidence evidence;
        EvidenceRig() throws Exception { dir = dir(); open(); }
        void open() { evidence = new ChargeEvidence(dir, () -> new ArrayList<>(log), wall::get, elapsed::get); }
        void flush() throws Exception { evidence.flush().get(10, java.util.concurrent.TimeUnit.SECONDS); }
        String state(String scope) throws Exception {
            File file = new File(dir, scope);
            ChargeEvidence.Snapshot snap = evidence.snapshot(scope);
            String fileState = "-";
            if (file.exists()) {
                byte[] bytes = Files.readAllBytes(file.toPath());
                StringBuilder tail = new StringBuilder();
                for (int i = Math.max(0, bytes.length - 8); i < bytes.length; i++) tail.append(String.format(Locale.ROOT, "%02x", bytes[i] & 255));
                fileState = bytes.length + ":" + tail;
            }
            return fileState + " " + b(snap.loaded) + b(snap.book.healthy);
        }
    }
    static String hex(byte[] bytes) { StringBuilder sb = new StringBuilder(); for (byte x : bytes) sb.append(String.format(Locale.ROOT, "%02x", x & 255)); return sb.toString(); }

    /**
     * Scripts through ChargeEvidence on scripted clocks, flushed after every step: the file's length and CRC for each
     * scooter, and whether its book is loaded and healthy; "dump" gives a file's every byte. Ops: adv ms; offer scope
     * generation charging enabled wire lock limit soc [pendingKey pendingValue] ("-" unknown); unlinked; saved scope
     * record generation; record scope encoded (for open); open scopes; operation scope OP RESULT WHY duration testWall
     * TEST_OUTCOME; log session simulated | log cmd wallOffset kind key value time outcome; prefetch; forget; prune
     * scopes; restart; damage scope how; dump scope.
     */
    private static void evidence(Cases c) throws Exception {
        long start = EWALL + 3_600_000;
        String armedRecord = encoded(1, EWALL, start, 0, 0, 0, 0), doneByRecord = encoded(2, EWALL + 1000, start + 60_000, 0, 0, 0, 0);
        String endedRecord = encoded(1, EWALL, start, 1, start + 4_000_000, 0, 0), testRecord = encoded(0, 0, 0, 0, 0, 1, EWALL + 5_000);
        String testDone = encoded(0, 0, 0, 0, 0, 2, EWALL + 5_000);
        String[][] scripts = {
                // The timeline: the first reading with a charging state, changes, a disconnection, a new connection.
                {"offer A 1 - 1 1792000000 1 90 60", "adv 2000", "offer A 1 1 1 1792000000 1 90 60", "adv 500", "offer A 1 1 1 1792000000 1 90 60",
                        "adv 5000", "offer A 1 0 1 1792000000 1 90 60", "adv 5000", "offer A 1 - 1 1792000000 1 90 61", "unlinked A", "adv 60000",
                        "offer A 2 1 1 1792000000 1 90 61", "adv 1000", "offer A 3 1 1 1792000000 1 90 62", "restart", "offer A 4 0 1 1792000000 1 90 62", "dump A"},
                // Flapping: more than 30 changes a minute are counted on the next stored row.
                {"offer A 1 0 1 - 1 90 60", "flap A 40", "adv 61000", "offer A 1 1 1 - 1 90 60", "dump A"},
                // Intentions: arming waits for a sample after it; the start's moment; an end; a replaced start; a plan change.
                {"offer A 1 0 1 1792000000 1 90 60", "saved A " + armedRecord + " 1", "adv 1500", "offer A 1 0 1 1792000000 1 90 60", "adv 3600000",
                        "offer A 1 1 1 1792000000 0 90 61", "adv 2000", "offer A 1 1 1 1792000000 0 90 61", "saved A " + doneByRecord + " 1", "adv 1000",
                        "offer A 1 1 1 1792000000 0 85 62", "saved A " + encoded(2, EWALL + 1000, start + 60_000, 0, 0, 0, 0).replace("|90.0|", "|85.0|") + " 1",
                        "saved A " + endedRecord + " 1", "adv 1000", "offer A 1 0 0 1792000000 1 85 80", "dump A"},
                // Tests and operations: a test running, its end with an interruption, a restart finding a test still running.
                {"saved A " + testRecord + " 1", "operation A TEST_START OK - 1200 " + (EWALL + 5_000) + " RUNNING", "adv 130000",
                        "operation A TEST_END INTERRUPTED READINGS_STALE 999999999999 " + (EWALL + 5_000) + " INTERRUPTED", "offer A 1 1 1 - 1 90 60", "adv 2500",
                        "offer A 1 1 1 - 1 90 60", "restart", "prefetch A", "saved A " + testDone + " 1", "operation A MANUAL_ON BLOCKED_WAIT_TEST - -5 0 -", "dump A"},
                // Changes Volt did not make; its own write in flight; a lost confirmation that reads back later; a refused one.
                {"log session 0", "offer A 1 0 0 1792000000 1 90 60", "adv 2000", "offer A 1 0 0 1792000000 1 90 60 timed_charging 1",
                        "log cmd 2000 SET timed_charging 1 - TIMEOUT", "adv 2000", "offer A 1 0 0 1792000000 1 90 60", "adv 2000", "offer A 1 0 1 1792000000 1 90 60",
                        "adv 2000", "offer A 1 0 1 1792000000 0 90 60", "adv 2000", "offer A 1 0 1 1792000000 0 90 60 lock 1", "log cmd 0 SET lock 1 - REFUSED",
                        "adv 2000", "offer A 1 0 1 1792000000 1 90 60", "adv 2000", "offer A 1 0 1 1792000000 1 80 60 charge_limit 80", "adv 2000",
                        "offer A 1 0 1 1792000000 1 80 60", "adv 2000", "offer A 1 0 1 1792000100 1 80 60 charge_start 1792000100", "log session 1",
                        "log cmd 0 SET charge_start - 1792000100 ACK", "adv 2000", "offer A 2 0 1 1792000200 1 80 60", "dump A"},
                // Two scooters, open with saved records, prune, forget; a damaged file reads as empty and unhealthy.
                {"record A " + armedRecord, "record B " + testRecord, "open A,B", "offer B 1 1 1 - 1 90 50", "prune A", "offer A 1 1 1 - 1 90 50",
                        "offer simulation:x 1 1 1 - 1 90 50", "forget A", "offer B 1 1 1 - 1 90 51", "damage B flip", "restart", "prefetch B", "offer B 1 1 1 - 1 90 52",
                        "damage B short", "restart", "prefetch B", "damage B version9", "restart", "prefetch B", "damage B trailing", "restart", "prefetch B", "dump B"},
                // Older files: version 1 and version 2 still read, and write back as version 3.
                {"damage A v1", "restart", "prefetch A", "offer A 1 1 1 - 1 90 60", "dump A"},
                {"damage A v2", "restart", "prefetch A", "offer A 1 1 1 - 0 90 60", "dump A"},
                // Dense windows around a Volt-armed start and after a test.
                {"offer A 1 0 1 - 1 90 60", "saved A " + encoded(1, EWALL, EWALL + 20_000, 0, 0, 0, 0) + " 1", "dense A 200 2100", "operation A TEST_END OK - 10 0 PASSED",
                        "dense A 30 1000", "dump A"},
        };
        for (String[] script : scripts) {
            EvidenceRig r = new EvidenceRig();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                String result = "";
                switch (p[0]) {
                    case "adv": r.wall.addAndGet(Long.parseLong(p[1])); r.elapsed.addAndGet(Long.parseLong(p[1])); break;
                    case "offer": offer(r, p); break;
                    case "flap": for (int i = 0; i < Integer.parseInt(p[2]); i++) { r.wall.addAndGet(1000); r.elapsed.addAndGet(1000);
                        offer(r, new String[]{"offer", p[1], "1", String.valueOf(i % 2 == 0 ? 1 : 0), "1", "-", "1", "90", "60"}); } break;
                    case "dense": for (int i = 0; i < Integer.parseInt(p[2]); i++) { r.wall.addAndGet(Long.parseLong(p[3])); r.elapsed.addAndGet(Long.parseLong(p[3]));
                        offer(r, new String[]{"offer", p[1], "1", "1", "1", "-", "1", "90", String.valueOf(60 + i % 7)}); } break;
                    case "unlinked": r.evidence.unlinked(scope(p[1])); break;
                    case "saved": r.evidence.saved(scope(p[1]), ChargeScheduleController.diagnostics(p[2], Integer.parseInt(p[3]))); break;
                    case "record": r.records.put(scope(p[1]), p[2]); break;
                    case "open": { List<String> saved = new ArrayList<>(); for (String x : p[1].split(",")) saved.add(scope(x)); r.evidence.open(saved, r.records::get); break; }
                    case "operation":
                        r.evidence.operation(scope(p[1]), ChargeScheduleController.Op.valueOf(p[2]), ChargeScheduleController.Result.valueOf(p[3]),
                                p[4].equals("-") ? null : ChargeScheduleController.Interruption.valueOf(p[4]), Long.parseLong(p[5]), Long.parseLong(p[6]),
                                p[7].equals("-") ? null : ChargeScheduleTest.Outcome.valueOf(p[7]));
                        break;
                    case "log":
                        if (p[1].equals("session")) r.log.add(new CommandLog.Session(r.wall.get(), "1.13.1", "24011", ModelRegistry.Layer.values()[0], "", "", p[2].equals("1")));
                        else {
                            CommandLog.Outcome outcome = CommandLog.Outcome.valueOf(p[7]);
                            Long time = p[6].equals("-") ? null : Long.valueOf(p[6]);
                            r.log.add(new CommandLog.Command(r.wall.get() + Long.parseLong(p[2]), CommandLog.Kind.valueOf(p[3]), MutationGate.Origin.USER, p[4],
                                    p[5].equals("-") ? null : Integer.valueOf(p[5]), outcome, outcome == CommandLog.Outcome.REJECTED ? 3 : -1,
                                    outcome == CommandLog.Outcome.REFUSED ? CapabilityResolver.Reason.values()[0] : null, null, -1, time, time == null ? null : -21600));
                        }
                        break;
                    case "prefetch": r.evidence.prefetch(scope(p[1])); break;
                    case "forget": r.evidence.forget(scope(p[1])); break;
                    case "prune": { List<String> keep = new ArrayList<>(); for (String x : p[1].split(",")) keep.add(scope(x)); r.evidence.prune(keep); break; }
                    case "restart": r.flush(); r.evidence.close(); r.open(); break;
                    case "damage": result = hex(damage(new File(r.dir, scope(p[1])), p[2])); break;
                    case "dump": { File f = new File(r.dir, scope(p[1])); result = f.exists() ? hex(Files.readAllBytes(f.toPath())) : "-"; break; }
                    default: throw new IllegalStateException(op);
                }
                r.flush();
                outs.add(result + "|" + r.state(EA) + "|" + r.state(EB));
            }
            r.evidence.close();
            c.add(Arrays.asList(script), outs);
        }
    }
    static String scope(String s) { return s.equals("A") ? EA : s.equals("B") ? EB : s; }
    static void offer(EvidenceRig r, String[] p) {
        long[] s = new long[ChargeEvidence.S_COLUMNS];
        Arrays.fill(s, ChargeEvidence.NONE);
        s[ChargeEvidence.S_WALL] = r.wall.get(); s[ChargeEvidence.S_ELAPSED] = r.elapsed.get(); s[ChargeEvidence.S_GENERATION] = Long.parseLong(p[2]);
        Long charging = p[3].equals("-") ? null : Long.valueOf(p[3]);
        if (charging != null) s[ChargeEvidence.S_CHARGING] = charging;
        s[ChargeEvidence.S_SOC] = Long.parseLong(p[8]); s[ChargeEvidence.S_MV] = 50_400; s[ChargeEvidence.S_MA] = charging != null && charging == 1 ? 3_000 : 0;
        s[ChargeEvidence.S_W] = 151; s[ChargeEvidence.S_TEMP] = 24; s[ChargeEvidence.S_ENABLED] = p[4].equals("-") ? ChargeEvidence.NONE : Long.parseLong(p[4]);
        s[ChargeEvidence.S_WIRE] = p[5].equals("-") ? ChargeEvidence.NONE : Long.parseLong(p[5]);
        s[ChargeEvidence.S_LOCK] = p[6].equals("-") ? ChargeEvidence.NONE : Long.parseLong(p[6]);
        s[ChargeEvidence.S_LIMIT] = p[7].equals("-") ? ChargeEvidence.NONE : Long.parseLong(p[7]); s[ChargeEvidence.S_VISIBLE] = 0;
        r.evidence.offer(scope(p[1]), s, p.length > 9 ? p[9] : null, p.length > 10 ? Long.valueOf(p[10]) : null);
    }
    /** Damaged and older files, written where a scooter's file goes. */
    static byte[] damage(File file, String how) throws Exception {
        byte[] bytes = file.exists() ? Files.readAllBytes(file.toPath()) : new byte[0];
        switch (how) {
            case "flip": if (bytes.length > 20) bytes[20] ^= 1; break;
            case "short": bytes = Arrays.copyOf(bytes, 12); break;
            case "version9": case "trailing": {
                ChargeEvidence.Book b = new ChargeEvidence.Book();
                byte[] body = ChargeEvidence.encode(b);
                byte[] raw = Arrays.copyOf(body, body.length - 8);
                if (how.equals("version9")) raw[7] = 9; else raw = Arrays.copyOf(raw, raw.length + 1);
                bytes = withCrc(raw);
                break;
            }
            case "v1": case "v2": {
                boolean one = how.equals("v1");
                java.io.ByteArrayOutputStream buffer = new java.io.ByteArrayOutputStream();
                try (java.io.DataOutputStream out = new java.io.DataOutputStream(buffer)) {
                    out.writeInt(0x56434556); out.writeInt(one ? 1 : 2);
                    int columns = one ? ChargeEvidence.I_COLUMNS_V1 : ChargeEvidence.I_COLUMNS_V2;
                    long[] row = new long[columns]; Arrays.fill(row, ChargeEvidence.NONE);
                    row[ChargeEvidence.I_ARMED] = EWALL; row[ChargeEvidence.I_MODE] = 1; row[ChargeEvidence.I_START] = EWALL + 60_000; row[ChargeEvidence.I_ARMED_SOC] = 55;
                    row[ChargeEvidence.I_TARGET] = 90; row[ChargeEvidence.I_STARTED] = 0; row[ChargeEvidence.I_END] = ChargeEvidence.END_OPEN; row[ChargeEvidence.I_LOCK_ARMED] = 1;
                    row[ChargeEvidence.I_LOCK_START] = 0; row[ChargeEvidence.I_START_SEEN] = 1;
                    out.writeShort(1); out.writeByte(columns); for (long v : row) out.writeLong(v);
                    int[] empty = {ChargeEvidence.X_COLUMNS, ChargeEvidence.T_COLUMNS, ChargeEvidence.O_COLUMNS, ChargeEvidence.C_COLUMNS, ChargeEvidence.W_COLUMNS};
                    for (int columnsOf : empty) { out.writeShort(0); out.writeByte(columnsOf); }
                    out.writeShort(ChargeEvidence.Watched.values().length); out.writeByte(ChargeEvidence.F_COLUMNS_V2);
                    for (int i = 0; i < ChargeEvidence.Watched.values().length; i++) {
                        if (i == 2) { out.writeLong(1); out.writeLong(EWALL - 3_000); out.writeLong(900_000); }
                        else for (int k = 0; k < ChargeEvidence.F_COLUMNS_V2; k++) out.writeLong(ChargeEvidence.NONE);
                    }
                    out.writeShort(0); out.writeByte(ChargeEvidence.S_COLUMNS); out.writeBoolean(false);
                    if (!one) {
                        out.writeShort(2); out.writeByte(ChargeEvidence.OW_COLUMNS_V2);
                        out.writeLong(2); out.writeLong(0); out.writeLong(EWALL - 6_000);
                        out.writeLong(2); out.writeLong(0); out.writeLong(EWALL - 9_000);
                    }
                }
                bytes = withCrc(buffer.toByteArray());
                break;
            }
            default: throw new IllegalStateException(how);
        }
        Files.write(file.toPath(), bytes);
        return bytes;
    }
    static byte[] withCrc(byte[] body) {
        java.util.zip.CRC32 crc = new java.util.zip.CRC32(); crc.update(body);
        byte[] all = Arrays.copyOf(body, body.length + 8); long v = crc.getValue();
        for (int i = 0; i < 8; i++) all[body.length + i] = (byte) (v >>> (56 - 8 * i));
        return all;
    }


    // ------------------------------------------------------------------------------------------------ the wire

    private static void wire(Cases c) {
        for (double ext : new double[]{320, 100, 800.5}) {
            ChargeWire w = new ChargeWire(ChargeWireModels.UT5_MAX, ext);
            c.add(in("path", d(ext)), e(w.ext), e(w.length), e(w.cableStart), e(w.step), n(w.count), n(w.cellCount), f(w.rx), f(w.ry), f(w.wall));
            for (int i = 0; i < w.count; i += 97) c.add(in("sample", d(ext), n(i)), g(w.xs[i]), g(w.ys[i]));
            c.add(in("sample", d(ext), n(w.count - 1)), g(w.xs[w.count - 1]), g(w.ys[w.count - 1]));
            for (double sArc = -40.37; sArc < w.length + 60; sArc += 61.3) {
                float[] pt = new float[2]; w.point(sArc, pt);
                c.add(in("at", d(ext), d(sArc)), g(pt[0]), g(pt[1]), g(w.xAt(sArc)), n(w.after(sArc)));
            }
        }
        ChargeWire w = new ChargeWire(ChargeWireModels.UT5_MAX);
        for (int i = 0; i < w.cellCount; i++) c.add(in("cell", n(i)), f(w.cellX[i]), f(w.cellY[i]), n(w.cellRow[i]), n(w.cellColumn[i]));
        for (int r = 0; r < ChargeWire.ROWS; r++) c.add(in("row", n(r)), f(w.rowY[r]));
        c.add(in("panel"), d(w.panelTop()), d(w.panelBottom()), d(w.panelRight()), d(w.panelLeft(w.panelTop())), d(w.panelLeft(500.25)), d(w.panelLeft(w.panelBottom())));
        c.add(in("constants"), d(ChargeWire.WALL), n(ChargeWire.HALF_COLUMNS));
    }

    static String state(ChargeWirePulses.State s) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < s.pulses; i++) out.append(s.number[i]).append(':').append(d(s.progress[i])).append(':').append(s.mode[i].name).append(',');
        out.append('/');
        for (int i = 0; i < s.lands; i++) out.append(d(s.since[i])).append(':').append(s.landMode[i].name).append(',');
        return out.toString();
    }

    private static void pulses(Cases c) {
        Double[] watts = {null, Double.NaN, 0d, 194.9, 195d, 199.9, 200d, 204.9, 205d, 600d};
        for (Double w : watts) for (int run = 0; run < 3; run++) {
            ChargeWirePulses.Mode running = run == 0 ? null : run == 1 ? ChargeWirePulses.STOCK : ChargeWirePulses.FAST;
            c.add(in("mode", d(w), n(run)), ChargeWirePulses.mode(w).name, ChargeWirePulses.mode(running, w).name);
        }
        for (ChargeWirePulses.Mode m : new ChargeWirePulses.Mode[]{ChargeWirePulses.STOCK, ChargeWirePulses.FAST})
            c.add(in("modeFacts", m.name), d(m.trip), d(m.period), d(m.trail), d(m.sweep), d(m.decay), e(m.peak), d(m.onCable()));
        for (float scale : new float[]{Float.NaN, -1, 0, .5f, 1, 10, Float.POSITIVE_INFINITY}) c.add(in("timeScale", f(scale)), d(ChargeWirePulses.timeScale(scale)));
        {
            ChargeWirePulses.Clock clock = new ChargeWirePulses.Clock();
            List<String> ops = Arrays.asList("start 1000 1", "at 2500", "rescale 3000 0.5", "at 3500", "rescale 3500 0.5", "rescale 4000 0", "at 6000", "start 7000 2", "at 9000");
            List<String> outs = new ArrayList<>();
            for (String op : ops) {
                String[] p = op.split(" ");
                if (p[0].equals("start")) clock.start(Long.parseLong(p[1]), Float.parseFloat(p[2]));
                else if (p[0].equals("rescale")) clock.rescale(Long.parseLong(p[1]), Float.parseFloat(p[2]));
                outs.add(d(clock.seconds(p[0].equals("at") ? Long.parseLong(p[1]) : Long.parseLong(p[1]))) + " " + d(clock.divisor()));
            }
            c.add(ops, outs);
        }
        for (double x = -0.5; x <= 3; x += 0.137) c.add(in("curves", d(x)), e(ChargeWirePulses.landing(x, .42)), d(ChargeWirePulses.easeIn(x)),
                x >= 0 && x <= 1 ? e(ChargeWirePulses.easeOut(x, 1.25)) : "-", d(ChargeWirePulses.headVisible(x)), d(ChargeWirePulses.head(1734.5, x)));
        for (long n : new long[]{Long.MIN_VALUE, -7, -1, 0, 4, 5, 12, Long.MAX_VALUE}) c.add(in("slot", n(n)), n(ChargeWirePulses.slot(n)));
        for (ChargeWirePulses.Mode m : new ChargeWirePulses.Mode[]{ChargeWirePulses.STOCK, ChargeWirePulses.FAST}) {
            c.add(in("trail", m.name), d(ChargeWirePulses.trail(1734.5, m)));
            ChargeWirePulses.State st = new ChargeWirePulses.State();
            float[] levels = new float[ChargeWire.HALF_COLUMNS];
            for (double t = -1; t <= 12; t += 0.173) {
                ChargeWirePulses.state(t, m, st);
                double energy = ChargeWirePulses.cells(st, m, levels);
                StringBuilder lv = new StringBuilder();
                for (float l : levels) lv.append(lv.length() == 0 ? "" : ",").append(g(l));
                c.add(in("state", m.name, d(t)), state(st), e(energy), lv.toString());
            }
        }
        // Schedules: the power changing while the animation runs.
        String[][] schedules = {
                {"follow 150 0", "state 1", "state 3.3", "follow 250 3.4", "state 3.5", "state 4.6", "state 6", "follow 198 7", "state 7.2", "follow 150 7.5",
                        "state 8", "state 10", "state 12.5", "follow - 13", "state 14"},
                {"follow 300 0", "state 0.5", "follow 100 0.55", "follow 300 0.6", "follow 100 0.65", "follow 300 0.7", "follow 100 0.75", "state 1", "state 5", "reset",
                        "follow 100 9", "state 9.5"},
        };
        for (String[] script : schedules) {
            ChargeWirePulses.Schedule sched = new ChargeWirePulses.Schedule();
            ChargeWirePulses.State st = new ChargeWirePulses.State();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                if (p[0].equals("follow")) outs.add(sched.follow(p[1].equals("-") ? null : Double.valueOf(p[1]), Double.parseDouble(p[2])).name);
                else if (p[0].equals("reset")) { sched.reset(); outs.add(String.valueOf(sched.mode())); }
                else { sched.state(Double.parseDouble(p[1]), st); outs.add(state(st)); }
            }
            c.add(Arrays.asList(script), outs);
        }
        for (double[] ws : new double[][]{{44, 11}, {24.2, 11}, {7.6, 11}, {0.5, 11}, {44, 0.25}}) {
            double[] half = new double[ChargeWirePulses.GLOW_Z.length], profile = new double[ChargeWirePulses.GLOW_Z.length], alpha = new double[ChargeWirePulses.GLOW_Z.length];
            int n = ChargeWirePulses.glowRings(ws[0], ws[1], half, profile);
            List<String> outs = new ArrayList<>();
            outs.add(n(n));
            for (int k = 0; k < n; k++) outs.add(d(half[k]) + " " + e(profile[k]));
            for (double peak : new double[]{0, .46, 1, 3}) {
                ChargeWirePulses.glowAlphas(peak, profile, n, alpha);
                StringBuilder sb = new StringBuilder();
                for (int k = 0; k < n; k++) sb.append(e(alpha[k])).append(' ');
                outs.add(sb.toString().trim());
            }
            c.add(Arrays.asList("glow", d(ws[0]), d(ws[1])), outs);
        }
    }

    /** A sink that writes each stroke as Swift's test writes it. */
    static final class Recorder implements ChargeWireComet.Sink {
        final List<String> calls = new ArrayList<>();
        @Override public void piece(double s0, double s1, int argb, float width) { calls.add("p " + e(s0) + " " + e(s1) + " " + Integer.toHexString(argb) + " " + f(width)); }
        @Override public void cap(double s, int argb, float radius) { calls.add("c " + e(s) + " " + Integer.toHexString(argb) + " " + f(radius)); }
        @Override public void glow(double s, int layer, float alpha) { calls.add("g " + e(s) + " " + layer + " " + g(alpha)); }
    }

    private static void comet(Cases c) {
        int[][] palettes = {{0xff22c55e, 0xff16a34a, 0xffbbf7d0, 0xff4ade80, 0xfff0fdf4}, {0xff15803d, 0xff166534, 0xff86efac, 0xff22c55e, 0xffffffff}};
        float[] shares = {1, .6f};
        ChargeWire w = new ChargeWire(ChargeWireModels.UT5_MAX);
        for (int pi = 0; pi < 2; pi++) {
            int[] pal = palettes[pi];
            ChargeWireComet comet = new ChargeWireComet(7.6f, pal[0], pal[1], pal[2], pal[3], pal[4], shares[pi]);
            for (int j = 0; j < comet.layers.length; j++) {
                ChargeWireComet.Layer layer = comet.layers[j];
                StringBuilder colors = new StringBuilder();
                for (int col : layer.colors) colors.append(colors.length() == 0 ? "" : ",").append(Integer.toHexString(col));
                List<String> outs = new ArrayList<>(Arrays.asList(b(layer.glow), b(layer.head), f(layer.width), d(layer.length), n(layer.pieces), colors.toString(),
                        n(layer.rings), e(layer.sigma), e(layer.radius), e(layer.spacing), e(layer.centre)));
                for (double r = 0; r <= 40; r += 3.7) outs.add(e(layer.stamp(r)));
                for (double t = -0.1; t <= 1.1; t += 0.0625) outs.add(g(layer.stampAlpha(t)));
                for (double u = -0.05; u <= 1.05; u += 0.07) outs.add(Integer.toHexString(layer.colorAt(u)));
                c.add(Arrays.asList("layer", n(pi), n(j)), outs);
                if (layer.glow) c.add(Arrays.asList("stamp", n(pi), n(j)), Collections.singletonList(ints(ChargeWireComet.stampPixels(layer, pal[0], 12))));
            }
            ChargeWirePulses.State st = new ChargeWirePulses.State();
            for (ChargeWirePulses.Mode m : new ChargeWirePulses.Mode[]{ChargeWirePulses.STOCK, ChargeWirePulses.FAST})
                for (double t : new double[]{0.05, 0.9, 1.75, 2.1, 4.37}) for (double[] fade : new double[][]{{Double.POSITIVE_INFINITY, Double.POSITIVE_INFINITY}, {1200, 1500}}) {
                    ChargeWirePulses.state(t, m, st);
                    Recorder rec = new Recorder();
                    int drawn = comet.draw(w, st, m, fade[0], fade[1], rec);
                    List<String> outs = new ArrayList<>(rec.calls);
                    outs.add(0, n(drawn));
                    c.add(Arrays.asList("draw", n(pi), m.name, d(t), d(fade[0]), d(fade[1])), outs);
                }
        }
        for (double x : new double[]{Double.NaN, 0, 1199, 1200, 1300, 1499.9, 1500, 2000}) c.add(in("fadeAt", d(x)), d(ChargeWireComet.fadeAt(x, 1200, 1500)));
        for (float t : new float[]{0, .25f, .5f, 1}) c.add(in("mix", f(t)), Integer.toHexString(ChargeWireComet.mix(0xff102030, 0x80ffeedd, t)), Integer.toHexString(ChargeWireComet.withAlpha(0x12345678, (int) (t * 300) - 20)));
    }

    // ------------------------------------------------------------------------------------------------ ChargingFit

    /** Measured sizes for a phone at a density and text scale: the pill on one line or wrapped, the percentage, the readings. */
    static int[][] sizes(float density, float textScale) {
        int line = Math.round((12.5f * 1.4f * textScale + 8) * density), wrapped = Math.round((12.5f * 1.4f * 2 * textScale + 8) * density);
        int percent = Math.round(60 * 1.18f * textScale * density), readings = Math.round((66 * textScale) * density), stacked = Math.round((66 * 2 * textScale + 8) * density);
        return new int[][]{{line, line, percent, readings}, {wrapped, line, percent, readings}, {wrapped, line, percent, stacked}};
    }
    static final float[] DENSITIES = {1f, 2f, 2.625f, 3f};
    static final float[] TEXT_SCALES = {1f, 1.3f, 1.4f, 2f};

    static String plan(ChargingFit.Plan p) {
        return String.join(" ", b(p.line), b(p.shortLine), b(p.percent), f(p.percentScale), n(p.stageHeight), n(p.photoHeight), b(p.track), b(p.readings), n(p.readingsGap), n(p.kept), b(p.photo()));
    }

    /** What a plan decides, without the heights that follow the slot pixel by pixel: where this changes, the answer changes. */
    static String decision(ChargingFit.Plan p) {
        return String.join(" ", b(p.line), b(p.shortLine), b(p.percent), p.percentScale >= 1 ? "full" : p.percentScale >= ChargingFit.HALF_SCALE ? "half"
                : p.percentScale >= ChargingFit.PERCENT_MIN_SCALE ? "min" : "tiny", b(p.photo()), b(p.track), b(p.readings), n(p.readingsGap), b(p.kept > 0));
    }

    private static void plans(Cases c) {
        for (float density : DENSITIES) for (float textScale : TEXT_SCALES) for (int[] m : sizes(density, textScale)) for (int keep = 0; keep < 2; keep++) {
            int top = m[0] + m[2] + m[3] + Math.round(120 * density);
            String previous = null;
            for (int inner = -1; inner <= top; inner++) {
                ChargingFit.Plan p = keep == 1 ? ChargingFit.plan(inner, m[0], m[1], m[2], m[3], density, true) : ChargingFit.plan(inner, m[0], m[1], m[2], m[3], density);
                String text = plan(p), decided = decision(p);
                // Every height where one more pixel changes what the plan decides (both sides), and every 53rd height.
                if (!decided.equals(previous) || inner % 53 == 0 || inner == top) {
                    if (previous != null && !decided.equals(previous)) {
                        ChargingFit.Plan before = keep == 1 ? ChargingFit.plan(inner - 1, m[0], m[1], m[2], m[3], density, true) : ChargingFit.plan(inner - 1, m[0], m[1], m[2], m[3], density);
                        c.add(in(n(inner - 1), n(m[0]), n(m[1]), n(m[2]), n(m[3]), f(density), b(keep == 1)), plan(before), n(before.stacked(m[0], m[1], Math.round(4 * density), m[3])));
                    }
                    c.add(in(n(inner), n(m[0]), n(m[1]), n(m[2]), n(m[3]), f(density), b(keep == 1)), text, n(p.stacked(m[0], m[1], Math.round(4 * density), m[3])));
                }
                previous = decided;
            }
        }
        // A short form taller than the line (it is capped at the line) and zero sizes.
        c.add(in(n(300), n(40), n(60), n(100), n(80), f(1), b(false)), plan(ChargingFit.plan(300, 40, 60, 100, 80, 1)), n(ChargingFit.plan(300, 40, 60, 100, 80, 1).stacked(40, 60, 4, 80)));
        c.add(in(n(300), n(0), n(0), n(0), n(0), f(1), b(false)), plan(ChargingFit.plan(300, 0, 0, 0, 0, 1)), n(ChargingFit.plan(300, 0, 0, 0, 0, 1).stacked(0, 0, 4, 0)));
    }

    private static void fitRules(Cases c) {
        for (float density : DENSITIES) {
            c.add(in("photoStage", f(density)), n(ChargingFit.photoStage(density)));
            for (int height : new int[]{0, 1, 33, 70, 141, 212}) for (float scale : new float[]{0, .15f, .3f, .3333f, .5f, 1})
                c.add(in("scaled", n(height), f(scale), f(density)), n(ChargingFit.scaled(height, scale)), b(ChargingFit.readable(height, scale, density)));
        }
        for (int stage : new int[]{-10, 0, 99, 100, 101, 300}) c.add(in("noPhotoTop", n(stage), n(40), n(19)), n(ChargingFit.noPhotoTop(stage, 40, 19)));
        for (int clean = 0; clean < 2; clean++) for (float w : new float[]{100, 169.9f, 170, 221, 238, 300}) for (float ts : new float[]{1, 1.3f, 1.4f})
            { ChargingFit.Tile t = ChargingFit.tile(clean == 1, w, ts); c.add(in("tile", b(clean == 1), f(w), f(ts)), n(t.insetDp), b(t.icon), f(t.labelMinScale)); }
        // extraFits: the plan with a taller readings row against the plan without, over heights.
        for (int inner = 300; inner <= 900; inner += 25) {
            ChargingFit.Plan without = ChargingFit.plan(inner, 40, 25, 180, 170, 2.625f), with = ChargingFit.plan(inner, 40, 25, 180, 214, 2.625f);
            c.add(in("extraFits", n(inner)), b(ChargingFit.extraFits(with, without)), b(ChargingFit.extraFits(without, without)));
        }
    }

    // ------------------------------------------------------------------------------------------------ ChargePictureFit

    static String fit(ChargePictureFit.Fit fit, float width) {
        return String.join(" ", f(fit.text), f(fit.box), f(fit.percentTop), f(fit.floor), f(fit.shadeSize()), f(fit.boxShare(width)));
    }

    private static void slots(Cases c) {
        for (float density : new float[]{2f, 2.625f, 3f}) for (float textScale : TEXT_SCALES) for (float widthDp : new float[]{308, 344, 560}) {
            int[] m = sizes(density, textScale)[1];
            float width = widthDp * density, foot = 24 * density, lift = 4 * density, padTop = 2 * density, textSize = 60 * textScale * density;
            float growth = textScale > 1.3f ? 1 + (textScale - 1) * .5f : textScale;
            int top = m[0] + m[2] + m[3] + Math.round(160 * density);
            String previous = null;
            java.util.TreeSet<Integer> heights = new java.util.TreeSet<>();
            for (int inner = 0; inner <= top; inner++) {
                String planText = decision(ChargingFit.plan(inner, m[0], m[1], m[2], m[3], density));
                // Both sides of every height where the plan's decision changes, and every 41st height.
                if (!planText.equals(previous) && previous != null) { heights.add(inner - 1); heights.add(inner); }
                if (inner % 41 == 0) heights.add(inner);
                previous = planText;
            }
            for (int inner : heights) {
                ChargePictureFit.SlotFit slot = ChargePictureFit.cleanSlot(inner, m[0], m[1], m[2], m[3], width, foot, lift, padTop, .93f, textSize, textScale, density);
                ChargePictureFit.SlotFit grown = ChargePictureFit.cleanSlot(inner, m[0], m[1], m[2], m[3], width, foot, lift, padTop, .93f, textSize, textScale, growth, density);
                c.add(in(n(inner), n(m[0]), n(m[1]), n(m[2]), n(m[3]), f(width), f(foot), f(lift), f(padTop), f(.93f), f(textSize), f(textScale), f(growth), f(density)),
                        plan(slot.plan), fit(slot.fit, width), fit(grown.fit, width));
            }
        }
    }

    private static void picture(Cases c) {
        for (float w : new float[]{-1, 0, 1, 308, 344 * 2.625f, 560 * 3f, 1200}) c.add(in("widthBox", f(w)), f(ChargePictureFit.widthBox(w)));
        float[] boxes = {0, 40, 90, 120.5f, 136.29f, 200, 400};
        for (float box : boxes) for (float full : new float[]{60, 157.5f, 220.5f}) for (float scale : new float[]{1, 1.3f, 2})
            c.add(in("text", f(box), f(full), f(full / scale), f(scale)), f(ChargePictureFit.text(box, full, full / scale, scale)));
        for (float width : new float[]{0, 308, 344 * 2.625f, 800}) for (float floor : new float[]{0, 60, 300, 700}) for (float top : new float[]{-8, 0, 12})
            for (float scale : new float[]{1, 1.4f}) {
                ChargePictureFit.Fit fit = ChargePictureFit.clean(width, floor, top, .93f, 157.5f * scale, 157.5f, scale, 2.625f);
                c.add(in("clean", f(width), f(floor), f(top), f(.93f), f(157.5f * scale), f(157.5f), f(scale), f(2.625f)), fit(fit, width), fit(ChargePictureFit.attached(fit, .93f), width));
            }
        for (float width : new float[]{0, 200, 308 * 2.625f, 560 * 3f}) for (float scale : new float[]{1, 1.4f, 2}) for (float density : new float[]{1, 2.625f})
            c.add(in("widgets", f(width), f(.93f), f(60 * scale * density), f(60 * density), f(scale), f(density)), fit(ChargePictureFit.widgets(width, .93f, 60 * scale * density, 60 * density, scale, density), width));
        int[] specs = {0, 1 << 30 | 500, 2 << 30 | 500, 3 << 30 | 77, (1 << 30) - 1, 1 << 30};
        for (int spec : specs) c.add(in("layerHeight", n(spec)), n(ChargePictureFit.layerHeight(spec)));
        for (int i = 0; i < 32; i++) {
            boolean[] v = {(i & 1) != 0, (i & 2) != 0, (i & 4) != 0, (i & 8) != 0, (i & 16) != 0};
            boolean rest = ChargePictureFit.atRest(v[0], v[1], v[2], v[3], v[4]);
            c.add(in("atRest", b(v[0]), b(v[1]), b(v[2]), b(v[3]), b(v[4])), b(rest), b(ChargePictureFit.unclipped(rest, true)), b(ChargePictureFit.unclipped(rest, false)));
        }
        for (float edge : new float[]{Float.NaN, 300, 357.5f, 357.6f, 1000}) for (float clip : new float[]{350, 900, Float.POSITIVE_INFINITY}) {
            float[] ends = ChargePictureFit.cableEnd(300, edge, .958f, new float[2]);
            c.add(in("cable", f(300), f(edge), f(.958f), f(clip)), f(ends[0]), f(ends[1]), b(ChargePictureFit.needsRoom(ends, clip)));
        }
        for (float ts : new float[]{1, 1.3f}) for (float fs : new float[]{Float.NaN, -1, 0, 1, 1.3f, Float.POSITIVE_INFINITY})
            c.add(in("growth", f(ts), f(fs)), f(ChargePictureFit.growth(ts, fs)));
        for (float px : new float[]{0, -1, 157.5f, 189, Float.POSITIVE_INFINITY}) for (float density : new float[]{0, 2.625f})
            c.add(in("sizeGrowth", f(px), f(60), f(density)), f(ChargePictureFit.sizeGrowth(px, 60, density)));
        // Placement of every animated and folded picture.
        for (ChargeWireModels.Model m : ChargeWireModels.all()) for (int width : new int[]{0, 308, 903, 1680}) for (float box : new float[]{0, 120, 257.4f}) {
            ChargeWireModels.Placement p = ChargeWireModels.place(m, width, 300.5f, box);
            c.add(in("wirePlace", m.key, n(width), f(300.5f), f(box)), f(p.scale), f(p.left), f(p.top), f(p.width(m)), f(p.height(m)));
        }
        for (ChargeFolded.Model m : ChargeFolded.all()) for (int width : new int[]{0, 308, 903}) for (float share : new float[]{0, .5f, 1, 1.5f}) {
            ChargeWireModels.Placement p = ChargeFolded.place(m, width, 300.5f, share);
            c.add(in("foldedPlace", m.key, n(width), f(300.5f), f(share)), f(p.scale), f(p.left), f(p.top), n(m.width), n(m.height), n(m.tyreY));
        }
        for (String key : new String[]{null, "", "ut5max", "ut5ultrax", "st3pro", "n65iii", "gt3", "UT5MAX"}) {
            ChargeWireModels.Model w = ChargeWireModels.forKey(key);
            ChargeFolded.Model fm = ChargeFolded.forKey(key);
            c.add(in("forKey", s(key)), w == null ? "-" : w.key + " " + w.width + "x" + w.height, fm == null ? "-" : fm.key);
        }
    }

    private static void shade(Cases c) {
        for (float size : new float[]{0, 60, 157.5f}) for (float em : new float[]{60, 120.25f}) {
            float[] halo = ChargePercentShade.halo(100.5f, 250.25f, 300, size, em, new float[3]);
            float[] box = ChargePercentShade.cutoffBox(100.5f, 250.25f, 300, size, em, new float[4]);
            c.add(in("shade", f(size), f(em)), floats(halo), floats(box), f(ChargePercentShade.cutoffRadius(size)), f(ChargePercentShade.cutoffSigma(size)),
                    f(ChargePercentShade.cutoffReach(size)), f(ChargePercentShade.percentLeft(size)));
        }
        float[] box = ChargePercentShade.cutoffBox(100.5f, 250.25f, 300, 157.5f, 157.5f, new float[4]);
        float radius = ChargePercentShade.cutoffRadius(157.5f), sigma = ChargePercentShade.cutoffSigma(157.5f);
        for (double x = 60; x <= 290; x += 11.5) for (double y = 160; y <= 340; y += 9.25)
            c.add(in("alpha", floats(box), f(radius), f(sigma), d(x), d(y)), e(ChargePercentShade.cutoffAlpha(box, radius, sigma, x, y)));
        c.add(in("alpha", floats(box), f(radius), f(0), d(175), d(250)), e(ChargePercentShade.cutoffAlpha(box, radius, 0, 175, 250)));
        c.add(in("alpha", floats(box), f(radius), f(0), d(10), d(10)), e(ChargePercentShade.cutoffAlpha(box, radius, 0, 10, 10)));
        int[] mask = ChargePercentShade.cutoffMask(new float[]{4, 4, 20, 12}, 2, 1.5f, 0, 0, 24, 16);
        c.add(in("mask", floats(new float[]{4, 4, 20, 12}), f(2), f(1.5f), f(0), f(0), n(24), n(16)), ints(mask));
        for (double z = -6; z <= 6; z += 0.25) c.add(in("phi", d(z)), e(ChargePercentShade.phi(z)));
    }

    private static void track(Cases c) {
        double[] levels = {Double.NaN, -5, 0, 0.5, 1, 3, 50, 79.9, 99.99, 100, 120, Double.POSITIVE_INFINITY};
        for (float width : new float[]{-1, 0, 7, 300.5f}) for (double level : levels)
            c.add(in("track", f(width), f(7), d(level)), f(ChargeTrackShape.fillEnd(width, 7, level)), f(ChargeTrackShape.tickAt(width, level)));
        for (float above : new float[]{-3, 0, 4}) c.add(in("tickSpan", f(10.5f), f(7), f(above), f(4.5f)), floats(ChargeTrackShape.tickSpan(10.5f, 7, above, 4.5f)));
    }

    // ------------------------------------------------------------------------------------------------ the pill and the bar

    private static void pill(Cases c) {
        Double[] temps = {null, Double.NaN, Double.POSITIVE_INFINITY, -0.4, -0.6, 0d, 21.6, 45d, 45.5, 113.2};
        for (int limit = 0; limit < 2; limit++) for (int slowed = 0; slowed < 2; slowed++) for (ChargeSlowdown.Cause cause : new ChargeSlowdown.Cause[]{null, ChargeSlowdown.Cause.COLD, ChargeSlowdown.Cause.HOT, ChargeSlowdown.Cause.PLAIN}) {
            ChargingPillStatus.Kind kind = ChargingPillStatus.kind(limit == 1, slowed == 1, cause);
            c.add(in("kind", b(limit == 1), b(slowed == 1), cause == null ? "-" : cause.name()), kind.name(), ChargingPillStatus.glyph(kind), b(ChargingPillStatus.accent(kind)),
                    Integer.toHexString(ChargingPillStatus.base(kind, true)), Integer.toHexString(ChargingPillStatus.base(kind, false)),
                    Integer.toHexString(ChargingPillStatus.ink(kind, true)), Integer.toHexString(ChargingPillStatus.ink(kind, false)), n(ChargingPillStatus.alpha(true)), n(ChargingPillStatus.alpha(false)));
        }
        for (ChargingPillStatus.Kind kind : ChargingPillStatus.Kind.values()) for (Double t : temps) for (int fahrenheit = 0; fahrenheit < 2; fahrenheit++)
            c.add(Arrays.asList("rungs", kind.name(), d(t), b(fahrenheit == 1)), Arrays.asList(ChargingPillStatus.rungs(kind, t, fahrenheit == 1, "Charging to your 80% limit")));
        float[][] needed = {{}, {120}, {300, 200, 100}, {300, 200, 100.5f}, {Float.NaN, 90}};
        for (float[] n : needed) for (float room : new float[]{Float.NaN, 0, 100, 100.25f, 150, 250, 400}) c.add(in("pick", floats(n), f(room)), n(ChargingPillStatus.pick(n, room)));
        for (float size = 0; size <= 80; size += 1.25f) c.add(in("glyphPx", f(size)), n(ChargingPillStatus.glyphPx(size)));
    }

    private static void bar(Cases c) {
        Double[] limits = {null, Double.NaN, -1d, 0d, 0.5, 80d, 100d, 100.5, Double.POSITIVE_INFINITY};
        for (int control = 0; control < 2; control++) for (Double limit : limits) for (int offered = 0; offered < 2; offered++) for (int on = 0; on < 2; on++)
            c.add(in("kind", b(control == 1), d(limit), b(offered == 1), b(on == 1)), n(ChargeBarDrag.kind(control == 1, limit, offered == 1, on == 1)), b(ChargeBarDrag.validPercent(limit)));
        int[][] offeredLists = {null, {}, {0, 101, -5}, {100, 50, 80, 80, 90, 60, 70}, {1, 100}, {85}};
        for (int[] list : offeredLists) c.add(in("limitValues", list == null ? "-" : ints(list)), ints(ChargeBarDrag.limitValues(list)));
        for (int[] st : new int[][]{{50, 100, 5}, {50, 100, 0}, {100, 50, 5}, {50, 52, 5}, {1, 1, 1}}) c.add(in("steps", n(st[0]), n(st[1]), n(st[2])), ints(ChargeBarDrag.steps(st[0], st[1], st[2])));
        double[] percents = {Double.NaN, Double.NEGATIVE_INFINITY, -10, 0, 12.5, 33.3, 50, 66.6, 99.9, 100, 140};
        for (double p : percents) for (int rtl = 0; rtl < 2; rtl++)
            c.add(in("x", d(p), f(8.25f), f(331.5f), b(rtl == 1)), f(ChargeBarDrag.fraction(p)), f(ChargeBarDrag.x(p, 8.25f, 331.5f, rtl == 1)));
        for (float x = -20; x <= 360; x += 7.75f) for (int rtl = 0; rtl < 2; rtl++)
            c.add(in("percentAt", f(x), f(8.25f), f(331.5f), b(rtl == 1)), d(ChargeBarDrag.percentAt(x, 8.25f, 331.5f, rtl == 1)));
        c.add(in("percentAt", f(10), f(50), f(50), b(false)), d(ChargeBarDrag.percentAt(10, 50, 50, false)));
        c.add(in("percentAt", f(10), f(Float.NaN), f(50), b(false)), d(ChargeBarDrag.percentAt(10, Float.NaN, 50, false)));
        int[] allowed = {50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100}, sparse = {60, 80, 100};
        for (double p = 40; p <= 105; p += 1.25) c.add(in("snap", d(p)), n(ChargeBarDrag.snap(p, allowed)), n(ChargeBarDrag.snap(p, sparse)));
        for (int v : new int[]{40, 50, 52, 60, 80, 99, 100, 110}) for (int dir : new int[]{-1, 0, 1})
            c.add(in("step", n(v), n(dir)), n(ChargeBarDrag.step(v, dir, allowed)), n(ChargeBarDrag.step(v, dir, sparse)), n(ChargeBarDrag.step(v, dir, new int[0])));
        for (float lift : new float[]{0, .3f, 1}) for (int pending = 0; pending < 2; pending++) for (int focused = 0; focused < 2; focused++)
            c.add(in("labelShown", f(lift), b(pending == 1), b(focused == 1)), f(ChargeBarDrag.labelShown(lift, pending == 1, focused == 1)));
        for (int pending = 0; pending < 2; pending++) for (String confirming : new String[]{null, "Confirming. "}) for (String note : new String[]{null, "Unconfirmed here"})
            c.add(Arrays.asList("spoken", b(pending == 1), s(confirming), s(note)), Collections.singletonList(ChargeBarDrag.spokenState(pending == 1, confirming, note)));
        for (float y : new float[]{-1, 0, 10, 10.5f, 30}) c.add(in("overhang", f(5), f(y), f(300), f(10), f(30)), b(ChargeBarDrag.overhang(5, y, 300, 10, 30)), b(ChargeBarDrag.overhang(-1, y, 300, 10, 30)));
        // The gates: from a state that passes, each field flipped alone, then a seeded spread of mixed states.
        Random random = new Random(0xba7d);
        Integer[] values = {null, 50, 80, 85, 101};
        int[][] choices = {{}, allowed, sparse, {0, 101}};
        for (int i = 0; i < 700; i++) {
            ChargeBarDrag.LimitState st = new ChargeBarDrag.LimitState();
            boolean base = i < 14 * 5;
            int flip = base ? i / 5 : -1;
            boolean[] v = new boolean[9];
            for (int k = 0; k < 9; k++) v[k] = base ? k != 5 && k != 8 : random.nextInt(5) != 0;
            if (base && flip < 9) v[flip] = !v[flip];
            st.service = v[0]; st.knownEncoding = v[1]; st.lab = base ? flip == 2 : !v[2]; st.rule = base ? flip == 3 : !v[3]; st.ready = v[4];
            st.busy = base ? flip == 5 : !v[5]; st.fresh = v[6]; st.available = v[7]; st.parkedOnly = v[8];
            st.actual = base ? (flip == 9 ? null : Integer.valueOf(80)) : random.nextInt(4) == 0 ? null : Integer.valueOf(new int[]{50, 80, 85}[random.nextInt(3)]);
            st.choices = base ? (flip == 10 ? new int[0] : flip == 11 ? choices[3] : allowed) : choices[random.nextInt(choices.length)];
            Integer value = values[base ? i % 5 : random.nextInt(values.length)];
            c.add(in("gate", b(st.service), b(st.knownEncoding), b(st.lab), b(st.rule), b(st.ready), b(st.busy), b(st.fresh), b(st.available), b(st.parkedOnly),
                    n(st.actual), ints(st.choices), n(value)), ChargeBarDrag.limitGate(st, value).name());
        }
    }

    private static void gestures(Cases c) {
        String all = "50,55,60,65,70,75,80,85,90,95,100";
        String[][] scripts = {
                // A tap: down on the mark and up with no move.
                {"down 270 20 270 20 24 24 24 1 80 " + all, "up"},
                // A drag past each end, and one that ends where it began.
                {"down 270 20 270 20 24 24 24 1 80 " + all, "move 285 21 8 8 331.5 0 " + all, "move 400 22 8 8 331.5 0 " + all, "move 420 22 8 8 331.5 0 " + all, "up"},
                {"down 270 20 270 20 24 24 24 1 80 " + all, "move 255 21 8 8 331.5 0 " + all, "move -100 22 8 8 331.5 0 " + all, "up"},
                {"down 270 20 270 20 24 24 24 1 80 " + all, "move 290 20 8 8 331.5 0 " + all, "move 271 20 8 8 331.5 0 " + all, "up"},
                // Cancelled with the finger down, then the rest of the touch ignored; cancelled after the lift.
                {"down 270 20 270 20 24 24 24 1 80 " + all, "move 300 20 8 8 331.5 0 " + all, "cancel 1", "move 330 20 8 8 331.5 0 " + all, "up", "cancel 0"},
                // Up or down first: the page keeps it.
                {"down 270 20 270 20 24 24 24 1 80 " + all, "move 272 40 8 8 331.5 0 " + all, "move 330 40 8 8 331.5 0 " + all, "up"},
                // A mark that can't move: the drag is refused once; no choices refuses too.
                {"down 270 20 270 20 24 24 24 0 80 " + all, "move 300 20 8 8 331.5 0 " + all, "move 320 20 8 8 331.5 0 " + all, "up"},
                {"down 270 20 270 20 24 24 24 1 80 -", "move 300 20 8 8 331.5 0 -", "up"},
                // Outside the band or away from the mark: not taken.
                {"down 270 50 270 20 24 24 24 1 80 " + all, "move 330 50 8 8 331.5 0 " + all, "up"},
                {"down 200 20 270 20 24 24 24 1 80 " + all, "up"},
                // Right to left, sparse choices, and the slop exactly.
                {"down 70 20 70 20 24 24 24 1 80 60,80,100", "move 62 20 8 8 331.5 1 60,80,100", "move 61.9 20 8 8 331.5 1 60,80,100", "move 0 20 8 8 331.5 1 60,80,100", "up"},
                // The choices emptied while dragging.
                {"down 270 20 270 20 24 24 24 1 80 " + all, "move 300 20 8 8 331.5 0 " + all, "move 320 20 8 8 331.5 0 -", "up"},
        };
        for (String[] script : scripts) {
            ChargeBarDrag.Gesture g = new ChargeBarDrag.Gesture();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                String result;
                switch (p[0]) {
                    case "down": result = b(g.down(Float.parseFloat(p[1]), Float.parseFloat(p[2]), Float.parseFloat(p[3]), Float.parseFloat(p[4]), Float.parseFloat(p[5]),
                            Float.parseFloat(p[6]), Float.parseFloat(p[7]), p[8].equals("1"), Integer.parseInt(p[9]))); break;
                    case "move": {
                        int[] choices = p[7].equals("-") ? new int[0] : Arrays.stream(p[7].split(",")).mapToInt(Integer::parseInt).toArray();
                        try { result = n(g.move(Float.parseFloat(p[1]), Float.parseFloat(p[2]), Float.parseFloat(p[3]), Float.parseFloat(p[4]), Float.parseFloat(p[5]), p[6].equals("1"), choices)); }
                        catch (IllegalArgumentException empty) { result = "throws"; }
                        break;
                    }
                    case "up": result = n(g.up()); break;
                    case "cancel": result = b(g.cancel(p[1].equals("1"))); break;
                    default: throw new IllegalStateException(op);
                }
                outs.add(result + "|" + g.phase + " " + g.startValue + " " + g.value + " " + b(g.dragging()) + " " + b(g.active()));
            }
            c.add(Arrays.asList(script), outs);
        }
    }

    private static void commits(Cases c) {
        String[][] scripts = {
                {"report 80", "ask 90", "accepted", "resolve 1 80", "resolve 0 90"},
                {"report 80", "ask 90", "accepted", "resolve 0 80"},
                {"report 80", "ask 90", "accepted", "resolve 0 -"},
                {"report 80", "ask 90", "refused", "resolve 0 90"},
                {"ask 70", "resolve 0 70", "accepted", "accepted", "report 60", "resolve 0 70"},
                {"report -", "accepted", "ask 100", "report 85", "accepted", "resolve 0 85"},
        };
        for (String[] script : scripts) {
            ChargeBarDrag.Commit m = new ChargeBarDrag.Commit();
            List<String> outs = new ArrayList<>();
            for (String op : script) {
                String[] p = op.split(" ");
                String result = "";
                switch (p[0]) {
                    case "report": m.report(p[1].equals("-") ? null : Integer.valueOf(p[1])); break;
                    case "ask": m.ask(Integer.parseInt(p[1])); break;
                    case "accepted": m.accepted(); break;
                    case "refused": m.refused(); break;
                    case "resolve": result = n(m.resolve(p[1].equals("1"), p[2].equals("-") ? null : Integer.valueOf(p[2]))); break;
                    default: throw new IllegalStateException(op);
                }
                outs.add(result + "|" + m.phase + " " + n(m.confirmed) + " " + n(m.target) + " " + n(m.shown()) + " " + b(m.pending()));
            }
            c.add(Arrays.asList(script), outs);
        }
    }
}
