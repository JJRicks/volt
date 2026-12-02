package com.jjricks.volt;

import java.io.File;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;

/**
 * The iPhone parity kit's charging cases (ios/README.md): ios/Parity/charging-v1.json, which ios/VoltKit's charging
 * port replays. ParityExport.main writes or checks it with the other files.
 *
 * <ul>
 *   <li>units: the pure functions behind the estimate (the UT5 MAX references and models, FastChargeTaper's voltage
 *   model, FinishAllowance, UsableCapacity, ChargeSlowdown's helpers, ChargingEstimate.calculate and the status
 *   helpers) over grids of inputs taken from their Java tests' ranges;</li>
 *   <li>curves: learned curves built from per-recording evidence, and from the owner's committed charge recordings
 *   (docs/validation/data/fast-charge-taper-v7/sessions.csv, through the production store as FastChargeTaperReplay
 *   does), with their queries and withObservedCurve;</li>
 *   <li>traces: charges fed frame by frame through Pipeline, which runs the charge observers and the estimate in
 *   ScooterService's order (ChargeEstimator in Swift): those committed recordings, StockVoltageReplayTrace's charges
 *   and synthetic ones (other models, a cold and a hot slowdown, a learned charger, restarts, stale readings).</li>
 * </ul>
 *
 * Numbers are written as Java's Double.toString, which round-trips exactly; the Swift side parses them with
 * Double(String). Strings repeated across results (labels, statuses) are written once, in tables.
 */
final class ParityExportCharging {
    private ParityExportCharging() {}

    static final String PROFILE = "fixture", SERIAL = "serial";
    static final ChargeSessionStore.Charger STOCK = ChargeSessionStore.Charger.STOCK, FAST = ChargeSessionStore.Charger.HIGH_SPEED;

    // ---------------------------------------------------------------- the pipeline (ScooterService's order)

    /** One battery frame: nulls are missing or stale readings; volts, amps and soc are paired when frameMs > 0. */
    static final class Frame {
        long now; Double state, soc, volts, amps; long frameMs; Double temp, rated, limit; boolean linked = true;
        Frame(long now, Double state, Double soc, Double volts, Double amps, long frameMs, Double temp, Double rated, Double limit) {
            this.now = now; this.state = state; this.soc = soc; this.volts = volts; this.amps = amps; this.frameMs = frameMs;
            this.temp = temp; this.rated = rated; this.limit = limit;
        }
    }

    /** ScooterService.updateChargerDetection and computedChargingEstimate for one profile, without storage or settings. */
    static final class Pipeline {
        final int reference, finish;
        final ChargeSessionStore.Charger chosen;
        final ChargeSessionStore.Curve stock, fast;
        final UsableCapacity.Learned usable;
        final ChargerDetection detection = new ChargerDetection();
        final LearnedChargerMatch learned = new LearnedChargerMatch();
        final ChargeProgressTracker progress = new ChargeProgressTracker();
        final ChargeCurrentAverage current = new ChargeCurrentAverage();
        final FastChargeTaper taper = new FastChargeTaper();
        final ChargeSlowdown slowdown = new ChargeSlowdown();
        final ChargeEstimateHold hold = new ChargeEstimateHold();
        final ChargeReferenceGate gate = new ChargeReferenceGate();

        Pipeline(int reference, int finish, ChargeSessionStore.Charger chosen, ChargeSessionStore.Curve stock, ChargeSessionStore.Curve fast,
                UsableCapacity.Learned usable) {
            this.reference = reference; this.finish = finish; this.chosen = chosen; this.stock = stock; this.fast = fast; this.usable = usable;
        }

        ChargeSessionStore.Charger charger(long now) {
            if (chosen != null) return chosen;
            ChargeSessionStore.Charger detected = detection.selected(PROFILE, now);
            return detected != null ? detected : learned.selected(PROFILE, now);
        }

        /** updateChargerDetection, then changed()'s reset of the gate whenever the reference can't be kept. */
        void observe(Frame f) {
            observeOnly(f);
            if (!canRetain(f)) gate.reset();
        }

        private void observeOnly(Frame f) {
            long now = f.now;
            if (!f.linked) { detection.disconnected(); learned.disconnected(); progress.linkLost(); return; }
            if (f.state == null || !Double.isFinite(f.state)) return;
            boolean charging = f.state == 1d;
            boolean paired = f.soc != null && f.volts != null && f.amps != null && f.frameMs > 0;
            Double soc = paired ? f.soc : null, volts = paired ? f.volts : null, amps = paired ? f.amps : null;
            long mono = paired ? f.frameMs : 0;
            detection.observe(PROFILE, reference, charging, soc, volts, amps, mono, now);
            learned.observe(PROFILE, charging, soc, volts, amps, mono, now, stock, fast);
            progress.observe(PROFILE, charging, soc, amps, mono, now);
            current.observe(PROFILE, charging, amps, mono);
            taper.observe(PROFILE, charging, volts, amps, now);
            slowdown.observe(PROFILE, reference, f.rated, charger(now), charging, soc, volts, amps, f.temp, f.limit, mono);
            hold.observe(PROFILE, reference, charging, charger(now), chosen != null, volts, amps, mono, now);
        }

        ChargingEstimate.Result computed(Frame f, Double limit) {
            long now = f.now, stamp = f.frameMs;
            ChargingEstimate.Value soc = v(f.soc, stamp), rated = v(f.rated, stamp), state = v(f.state, stamp), volts = v(f.volts, stamp),
                    raw = v(f.amps, stamp);
            ChargingEstimate.Value amps = current.steady(PROFILE, raw, now);
            ChargingEstimate.Result baseline = ChargingEstimate.calculate(state, volts, amps, soc, rated, v(limit, stamp));
            ChargeSessionStore.Charger charger = charger(now);
            ChargeSessionStore.Curve curve = charger == null ? null : charger == STOCK ? stock : fast;
            ChargingEstimate.Result shown;
            if (!canRetain(f)) {
                gate.reset();
                shown = ChargingEstimate.forScooter(baseline, soc, rated, reference, charger, curve);
            } else {
                shown = ChargingEstimate.forScooter(baseline, soc, rated, reference, charger, curve, gate, PROFILE + ":" + SERIAL, raw.observedMs, now,
                        progress.progress(PROFILE, now), taper.tracking(PROFILE) ? taper : null, slowdown.state(PROFILE, now));
            }
            ChargingEstimate.Result withUsable = ChargingEstimate.withUsableCapacity(shown, baseline, soc, rated, usable);
            return ChargingEstimate.withFinishAllowance(withUsable, baseline, soc, rated, finish, charger, progress.progress(PROFILE, now));
        }

        static boolean canRetain(Frame f) {
            return f.linked && f.state != null && f.state == 1d && f.soc != null && f.volts != null && f.amps != null && f.rated != null && f.frameMs > 0;
        }

        static ChargingEstimate.Value v(Double number, long stamp) { return new ChargingEstimate.Value(number, number != null, stamp); }
    }

    // ---------------------------------------------------------------- the file

    static String build(Path repo) throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        Tables tables = new Tables();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportCharging.java")
                .key("covers").str("ChargingEstimate and its layers: the UT5 MAX references and models, FastChargeTaper, ChargeSlowdown, "
                        + "FinishAllowance, UsableCapacity, the learned curve, the charge observers and ScooterService's composition");
        out.key("estimatorVersion").str(ChargingEstimate.ESTIMATOR_VERSION);
        units(out, tables);
        List<ChargeSessionStore.Curve> curves = new ArrayList<ChargeSessionStore.Curve>();
        curves(out, tables, repo, curves);
        traces(out, tables, repo, curves);
        alerts(out);
        measure(out);
        finishFrom(out);
        out.key("labels").open('[');
        for (String label : tables.labels) out.str(label);
        out.close(']');
        out.key("statuses").open('[');
        for (String status : tables.statuses) out.str(status);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    /** Labels and statuses, each written once. */
    static final class Tables {
        final List<String> labels = new ArrayList<String>(), statuses = new ArrayList<String>();
        final Map<String, Integer> labelIndex = new LinkedHashMap<String, Integer>(), statusIndex = new LinkedHashMap<String, Integer>();
        int label(String s) { return index(s, labels, labelIndex); }
        int status(String s) { return index(s, statuses, statusIndex); }
        private static int index(String s, List<String> list, Map<String, Integer> map) {
            if (s == null) return -1;
            Integer i = map.get(s);
            if (i == null) { i = list.size(); list.add(s); map.put(s, i); }
            return i;
        }
    }

    /** A frame field: Double.toString (exact), without a whole number's ".0"; empty for null. */
    static String c(Double value) {
        if (value == null) return "";
        String text = Double.toString(value);
        return text.endsWith(".0") ? text.substring(0, text.length() - 2) : text;
    }

    static String d(Double value) { return value == null ? null : Double.toString(value); }
    static void dbl(ParityExport.Json out, Double value) { if (value == null) out.nul(); else out.str(Double.toString(value)); }
    static void dbls(ParityExport.Json out, double... values) { for (double value : values) out.str(Double.toString(value)); }

    /** A result as one array: see ios/VoltKit/Tests/VoltKitTests/ChargingParityTests.swift for the order. */
    static void result(ParityExport.Json out, Tables t, ChargingEstimate.Result r) {
        if (r == null) { out.nul(); return; }
        out.open('[');
        out.num(r.charging ? 1 : 0);
        dbl(out, r.inputWatts); dbl(out, r.inputAmps); dbl(out, r.remainingMinutesToLimit); dbl(out, r.remainingMinutesToFull); dbl(out, r.targetPercent);
        out.num(t.label(r.label)).num(t.status(r.status));
        int flags = (r.learnedToLimit ? 1 : 0) | (r.learnedToFull ? 2 : 0) | (r.referenceToLimit ? 4 : 0) | (r.referenceToFull ? 8 : 0)
                | (r.stockVoltageToFull ? 16 : 0) | (r.stockPackModel ? 32 : 0) | (r.provisional ? 64 : 0) | (r.provisionalFull ? 128 : 0);
        out.num(flags);
        if (r.referenceCharger == null) out.nul(); else out.str(r.referenceCharger.name());
        out.num(r.learnedSessions);
        planning(out, r.planningMinutesToLimit, r.remainingMinutesToLimit); planning(out, r.planningMinutesToFull, r.remainingMinutesToFull);
        dbl(out, r.limitRate);
        out.close(']');
    }

    /** Charge done by's minutes: 1 when they are the displayed minutes (the same bits), else the value or null. */
    private static void planning(ParityExport.Json out, Double planning, Double shown) {
        if (planning != null && shown != null && planning.equals(shown)) out.num(1); else dbl(out, planning);
    }

    // ---------------------------------------------------------------- units

    private static void unit(ParityExport.Json out, String fn, Object[] args, Object expect) {
        out.open('{').key("fn").str(fn).key("args").open('[');
        for (Object arg : args) value(out, arg);
        out.close(']').key("expect");
        value(out, expect);
        out.close('}');
    }

    private static void value(ParityExport.Json out, Object v) {
        if (v == null) out.nul();
        else if (v instanceof Double) out.str(Double.toString((Double) v));
        else if (v instanceof Integer || v instanceof Long) out.num(((Number) v).longValue());
        else if (v instanceof Boolean) out.bool((Boolean) v);
        else if (v instanceof String) out.str((String) v);
        else if (v instanceof Object[]) { out.open('['); for (Object o : (Object[]) v) value(out, o); out.close(']'); }
        else if (v instanceof double[]) { out.open('['); for (double o : (double[]) v) out.str(Double.toString(o)); out.close(']'); }
        else throw new IllegalArgumentException(String.valueOf(v));
    }

    private static Object[] a(Object... values) { return values; }

    private static void units(ParityExport.Json out, Tables t) throws Exception {
        out.key("units").open('[');
        double[] socs = {0, 25.5, 60, 71.5, 72, 75.25, 85, 88.9, 89, 95, 99, 99.5, 100};
        double[] targets = {80, 89.5, 90, 95.5, 99, 100};
        // Ut5MaxStockChargeReference: watts across its admission band, both tolerances.
        for (double soc : socs) for (double target : targets) for (double watts : new double[] {36.98, 100, 115, 140})
            for (double amps : new double[] {0.7, 1.94, 2.3}) for (boolean grace : new boolean[] {false, true}) {
                if (grace && amps != 1.94) continue;
                unit(out, "stock.estimate", a(soc, target, 15.3, amps, watts, grace), Ut5MaxStockChargeReference.estimate(soc, target, 15.3, amps, watts, grace));
            }
        for (double volts : new double[] {53.0, 53.6, 54.0, 54.1, 54.3, 54.39, 54.6, 55.2}) for (double amps : new double[] {0.04, 0.5, 0.68, 1.0, 1.3, 1.5, 1.7, 1.94, 2.5, 3.1})
            unit(out, "stock.finishMinutes", a(volts, amps), Ut5MaxStockChargeReference.finishMinutes(volts, amps));
        for (double soc : socs) for (double rated : new double[] {13.7, 15.3, 16.9})
            unit(out, "stock.bulkPlanningWeight", a(soc, rated), Ut5MaxStockChargeReference.bulkPlanningWeight(soc, rated));
        // Ut5MaxFastChargeReference.
        for (double soc : socs) for (double target : targets) for (double volts : new double[] {50.5, 53.6, 54.1, 54.4})
            for (double amps : new double[] {0.8, 4.5, 9.9}) for (boolean grace : new boolean[] {false, true}) {
                if (grace && amps != 4.5) continue;
                unit(out, "fast.estimate", a(soc, target, 15.3, amps, volts * amps, grace), Ut5MaxFastChargeReference.estimate(soc, target, 15.3, amps, volts * amps, grace));
            }
        // Ut5MaxStockPackModel: StockPackParity's generated cases, then a grid.
        for (double[] c : StockPackParity.CASES) {
            Ut5MaxStockPackModel.Estimate e = Ut5MaxStockPackModel.estimate(c[0], c[1], c[2], c[3], c[4], c[5], 15.3);
            unit(out, "pack.estimate", a(c[0], c[1], c[2], c[3], c[4], c[5], 15.3), e == null ? null : new double[] {e.display, e.planning});
        }
        for (double soc : new double[] {20, 60, 88.5}) for (double volts : new double[] {46.0, 48.4, 52.0, 53.4})
            for (double age : new double[] {0, 60}) for (double start : new double[] {Double.NaN, 40}) {
                Ut5MaxStockPackModel.Estimate e = Ut5MaxStockPackModel.estimate(soc, 95, volts, 2.05, age, start, 15.3);
                unit(out, "pack.estimate", a(soc, 95.0, volts, 2.05, age, start, 15.3), e == null ? null : new double[] {e.display, e.planning});
            }
        Random random = new Random(20261202);
        for (int i = 0; i < 12; i++) {
            int count = 3 + random.nextInt(30);
            double[] minutes = new double[count], amps = new double[count];
            double age = random.nextInt(4) * 20, settled = 1.9 + random.nextDouble() * 0.3;
            for (int k = 0; k < count; k++) {
                minutes[k] = k * (0.5 + random.nextDouble() * 0.2);
                amps[k] = Math.round(settled * (1 + 0.166667 * Math.exp(-(age + minutes[k]) / 25)) * 100 + random.nextGaussian()) / 100.0;
            }
            unit(out, "pack.inferStartAge", a(minutes, amps), Ut5MaxStockPackModel.inferStartAge(minutes, amps, count));
        }
        // Ut5MaxStockVoltageReference.
        for (double soc : new double[] {30, 70, 88.9, 89}) for (double volts : new double[] {49.3, 49.62, 50.0, 50.768, 51.5, 52.7, 53.79, 53.9})
            for (double amps : new double[] {1.7, 1.96, 2.05, 2.3, 2.6}) {
                Ut5MaxStockVoltageReference.Match m = Ut5MaxStockVoltageReference.match(soc, 15.3, amps, volts * amps);
                unit(out, "voltage.match", a(soc, 15.3, amps, volts * amps), m == null ? null : new double[] {m.minutes, m.weight});
            }
        // FastChargeTaper's static model.
        for (double volts : new double[] {48.0, 50.5, 52.9, 53.6, 54.2, 54.5}) for (double amps : new double[] {0.5, 0.68, 2.0, 4.5, 8.0, 10.05, 12})
            unit(out, "taper.minutes", a(volts, amps, 15.3), FastChargeTaper.minutes(volts, amps, 15.3, null));
        for (double soc : new double[] {20, 50, 70, 78, 79.5, 80, 85, 95}) for (double volts : new double[] {48.5, 50.6, 52.1, 53.2, 53.5})
            for (double amps : new double[] {8.03, 9.6, 10.05}) {
                FastChargeTaper.CvPoint cv = FastChargeTaper.cvPoint(soc, volts, amps, 15.3);
                unit(out, "taper.cvPoint", a(soc, volts, amps, 15.3), cv == null ? null : a(cv.cvSoc, cv.bulk, cv.tail, cv.full, cv.stage, cv.deep,
                        cv.minutesTo(60), cv.minutesTo(80), cv.minutesTo(90), cv.minutesTo(95), cv.minutesTo(100)));
            }
        for (double h : new double[] {-1, 0, 0.05, 1.234, 3.3, 5.79, 5.8, 5.81}) unit(out, "taper.bulkAh", a(h), FastChargeTaper.bulkAh(h));
        // FinishAllowance.
        for (int product : new int[] {0, FinishAllowance.GT3_MAX, 2538}) for (String charger : new String[] {null, "STOCK", "HIGH_SPEED"})
            for (double full : new double[] {0.8, 1.27, 1.6, 3.0}) for (double rated : new double[] {10.4, 0}) {
                ChargeSessionStore.Charger c = charger == null ? null : ChargeSessionStore.Charger.valueOf(charger);
                FinishAllowance.Shape s = FinishAllowance.shape(product, c, rated, full);
                unit(out, "finish.shape", a(product, charger, rated, full), s == null ? null
                        : a(s.from, s.ccAhFrom, s.ccAhPerPercent, s.fadeMinutes, s.endFraction, s.amps, s.seed));
            }
        for (boolean seed : new boolean[] {true, false}) {
            FinishAllowance.Shape s = seed ? FinishAllowance.GT3_MAX_STOCK : FinishAllowance.generic(10.4);
            for (double live : new double[] {0.5, 1.27}) for (double peak : new double[] {Double.NaN, 0.6, 1.3}) for (boolean own : new boolean[] {false, true})
                unit(out, "finish.fullAmps", a(seed, live, peak, own), FinishAllowance.fullAmps(s, live, peak, own));
            for (double soc : new double[] {80, 89.5, 90, 93, 96, 99.5, 100}) for (double live : new double[] {0.3, 0.55, 1.0, 1.2, 1.27})
                for (double level : new double[] {Double.NaN, 0, 12.5}) for (double low : new double[] {Double.NaN, 0, 1.5, 3}) {
                    if (low == 1.5 && level == 12.5) continue;
                    unit(out, "finish.minutes", a(seed, soc, live, 1.27, level, low), FinishAllowance.minutes(s, soc, live, 1.27, level, low));
                }
        }
        // UsableCapacity.
        double[][][] recordingSets = {
            {}, {{8.4, 70}}, {{8.4, 9}}, {{8.4, 70}, {8.5, 70}}, {{8.4, 70}, {9.4, 70}}, {{8.4, 70}, {8.5, 70}, {9.9, 70}},
            {{8.4, 70}, {9.9, 70}, {7.0, 70}}, {{6.2, 50}, {6.3, 50}, {6.25, 49}, {6.1, 50}},
        };
        for (double[][] set : recordingSets) {
            List<double[]> list = new ArrayList<double[]>(Arrays.asList(set));
            UsableCapacity.Learned l = UsableCapacity.combine(list);
            Object[] recs = new Object[set.length];
            for (int i = 0; i < set.length; i++) recs[i] = set[i];
            unit(out, "usable.combine", a((Object) recs), l == null ? null : a(l.ahPer100, l.recordings, l.provisional));
        }
        for (double learned : new double[] {9.0, 11.5, 12.4, 14.0}) {
            UsableCapacity.Learned l = new UsableCapacity.Learned(learned, 2, false);
            unit(out, "usable.usable", a(learned, 12.8), UsableCapacity.usable(l, 12.8));
        }
        for (double soc : new double[] {10, 55.5, 79, 80, 90}) for (double target : new double[] {80, 85, 100})
            unit(out, "usable.minutes", a(soc, target, 2.5, 11.0, 12.8), UsableCapacity.minutes(soc, target, 2.5, 11.0, 12.8));
        // ChargeSlowdown's helpers and the slowed estimate's extra bulk minutes.
        for (double temp : new double[] {Double.NaN, 5, 14.6, 15.5, 16.2, 19.9, 20, 30}) for (double amps : new double[] {5.4, 6.0, 8.3, 9.5})
            for (double expected : new double[] {10.05, 8.0}) {
                Double tc = Double.isNaN(temp) ? null : temp;
                unit(out, "slowdown.coldExplains", a(tc, amps, expected), ChargeSlowdown.coldExplains(tc, amps, expected));
            }
        for (double temp : new double[] {Double.NaN, 8, 14.2, 17, 25}) for (double soc : new double[] {30, 60, 79})
            for (double amps : new double[] {1.5, 5.5, 8.5}) for (double warm : new double[] {0.25, 0.13}) {
                Double tc = Double.isNaN(temp) ? null : temp;
                double expected = ChargeSlowdown.expectedAmps(soc);
                unit(out, "estimate.extraBulkMinutes", a(soc, 80.0, amps, expected, tc, warm, 0.5, 15.3),
                        ChargingEstimate.extraBulkMinutes(soc, 80, amps, expected, tc, warm, .5, 15.3));
            }
        for (String charger : new String[] {null, "STOCK", "HIGH_SPEED"}) for (double current : new double[] {1.5, 1.95, 7.7, 9.6})
            for (long lowFast : new long[] {0, 90_000, 50_000}) for (long lowAny : new long[] {0, 95_000}) {
                ChargeSessionStore.Charger c = charger == null ? null : ChargeSessionStore.Charger.valueOf(charger);
                unit(out, "slowdown.risen", a(charger, current, 10.05, lowFast, lowAny, 100_000L), ChargeSlowdown.risen(c, current, 10.05, lowFast, lowAny, 100_000));
            }
        // ChargeTaperMatcher, on a stage like FinishingCurve's (watts, volts, minutes left).
        double[][] stage = {{104.3, 53.79, 31.5}, {102.1, 54.05, 23.5}, {90.3, 54.09, 21.4}, {77.9, 54.14, 18.4}, {64.5, 54.19, 14.4},
            {52.6, 54.26, 9.4}, {45.0, 54.30, 5.3}, {39.1, 54.34, 1.3}};
        for (double watts : new double[] {38, 50, 64, 80, 103, 125}) for (double volts : new double[] {53.7, 54.1, 54.25, 54.5})
            unit(out, "matcher.estimate", a(watts, volts), ChargeTaperMatcher.estimate(watts, volts, stage));
        // LearnedChargerMatch.closer.
        for (double watts : new double[] {80, 120, 200, 300, 480}) for (double fast : new double[] {130, 450})
            unit(out, "learned.closer", a(watts, 110.0, fast), name(LearnedChargerMatch.closer(watts, 110, fast)));
        // ChargingEstimate.calculate on the edges (stale, unpaired, low current, out of range, no capacity, limits).
        calculateUnits(out, t);
        out.close(']');
    }

    private static String name(Enum<?> e) { return e == null ? null : e.name(); }

    private static void calculateUnits(ParityExport.Json out, Tables t) {
        Object[][] cases = {
            // state, volts, amps, voltsMs, ampsMs, soc, rated, limit, freshState
            {null, 50.0, 2.0, 1L, 1L, 50.0, 15.3, 100.0, true},
            {0.0, 50.0, 2.0, 1L, 1L, 50.0, 15.3, 100.0, true},
            {1.0, 50.0, 2.0, 1L, 1L, 50.0, 15.3, 100.0, false},
            {1.0, 50.0, 2.0, 1L, 2L, 50.0, 15.3, 100.0, true},
            {1.0, 50.0, -2.0, 0L, 0L, 50.0, 15.3, 100.0, true},
            {1.0, -1.0, 2.0, 5L, 5L, 50.0, 15.3, 100.0, true},
            {1.0, 1e308, 1e308, 5L, 5L, 50.0, 15.3, 100.0, true},
            {1.0, 50.0, 0.04, 5L, 5L, 50.0, 15.3, 80.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, null, 80.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, 0.0, 80.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, null, 15.3, 80.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 101.0, 15.3, 80.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, 15.3, null, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, 15.3, 0.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, 15.3, 120.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, 15.3, 40.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 50.0, 15.3, 100.0, true},
            {1.0, 50.0, -2.0, 5L, 5L, 99.7, 15.3, 95.5, true},
            {1.0, 53.1, 9.87, 7L, 7L, 33.0, 15.3, 85.0, true},
        };
        for (Object[] c : cases) {
            ChargingEstimate.Value state = new ChargingEstimate.Value((Double) c[0], (Boolean) c[8], 1);
            ChargingEstimate.Value volts = new ChargingEstimate.Value((Double) c[1], true, (Long) c[3]);
            ChargingEstimate.Value amps = new ChargingEstimate.Value((Double) c[2], true, (Long) c[4]);
            ChargingEstimate.Value soc = new ChargingEstimate.Value((Double) c[5], c[5] != null, 1);
            ChargingEstimate.Value rated = new ChargingEstimate.Value((Double) c[6], c[6] != null, 1);
            ChargingEstimate.Value limit = new ChargingEstimate.Value((Double) c[7], c[7] != null, 1);
            out.open('{').key("fn").str("estimate.calculate").key("args").open('[');
            for (int i = 0; i < 9; i++) value(out, c[i]);
            out.close(']').key("expect");
            result(out, t, ChargingEstimate.calculate(state, volts, amps, soc, rated, limit));
            out.close('}');
        }
        String[] statuses = {
            "At the current rate; taper and balancing can lengthen charging. Charge cutoff unknown; the 100% time assumes charging continues.",
            "Experimental UT5 MAX high-speed reference from one observed charge. Time to displayed 100%; balancing may continue. Cutoff unknown; 100% assumes charging continues.",
            "Current-rate estimate; not enough matching charge curves cover the remaining range. Taper can lengthen charging. Cutoff unknown; 100% assumes charging continues.",
            "  Not charging.  ", "Nothing to remove.",
        };
        for (String s : statuses) unit(out, "estimate.knownFullCutoff", a(s), ChargingEstimate.knownFullCutoff(s));
    }

    // ---------------------------------------------------------------- curves

    private static Object newPrivate(String name, Class<?>[] types, Object... args) throws Exception {
        Constructor<?> c = Class.forName("com.jjricks.volt.ChargeSessionStore$" + name).getDeclaredConstructor(types);
        c.setAccessible(true);
        return c.newInstance(args);
    }

    private static Object field(Object owner, String name) throws Exception {
        Field f = owner.getClass().getDeclaredField(name);
        f.setAccessible(true);
        return f.get(owner);
    }

    /** A recording's evidence: minutes and watts per percent (NaN where none) and its finish's points ({mono, soc, watts, volts}). */
    static final class Evidence {
        final double[] minutes = new double[100], watts = new double[100];
        double[][] finish;
        Evidence() { Arrays.fill(minutes, Double.NaN); Arrays.fill(watts, Double.NaN); }
    }

    private static ChargeSessionStore.Curve curve(ChargeSessionStore.Charger charger, List<Evidence> evidence) throws Exception {
        List<Object> sessions = new ArrayList<Object>();
        Class<?> pointClass = Class.forName("com.jjricks.volt.ChargeSessionStore$Point");
        for (Evidence e : evidence) {
            Object session = newPrivate("Evidence", new Class<?>[0]);
            System.arraycopy(e.minutes, 0, (double[]) field(session, "minutes"), 0, 100);
            System.arraycopy(e.watts, 0, (double[]) field(session, "watts"), 0, 100);
            if (e.finish != null) {
                List<Object> points = new ArrayList<Object>();
                for (double[] p : e.finish) {
                    Constructor<?> c = pointClass.getDeclaredConstructor(long.class, long.class, double.class, double.class, double.class, double.class,
                            Double.class, boolean.class, ChargeSessionStore.Estimate.class);
                    c.setAccessible(true);
                    points.add(c.newInstance((long) p[0], (long) p[0], p[1], p[3], p[2] / p[3], p[2], null, false, null));
                }
                Field finishing = session.getClass().getDeclaredField("finishing");
                finishing.setAccessible(true);
                finishing.set(session, newPrivate("FinishingCurve", new Class<?>[] {List.class, boolean.class}, points, false));
            }
            sessions.add(session);
        }
        Constructor<?> c = ChargeSessionStore.Curve.class.getDeclaredConstructor(String.class, ChargeSessionStore.Charger.class, List.class);
        c.setAccessible(true);
        return (ChargeSessionStore.Curve) c.newInstance(PROFILE, charger, sessions);
    }

    /** A synthetic recording: from start to end at amps on a rated pack (minutes per percent), with noise and a finish. */
    private static Evidence synthetic(Random random, int from, int to, double amps, double rated, double volts, double noise, boolean finish) {
        return synthetic(random, from, to, amps, rated, volts, noise, finish, 0.35);
    }

    /** As above; slowing: how much longer each percent from 90% takes than the one before it, as a share of the bulk's. */
    private static Evidence synthetic(Random random, int from, int to, double amps, double rated, double volts, double noise, boolean finish,
            double slowing) {
        Evidence e = new Evidence();
        for (int bin = from; bin < to; bin++) {
            double slow = bin >= 90 ? 1 + (bin - 89) * slowing : 1;
            e.minutes[bin] = rated / 100 / amps * 60 * slow * (1 + noise * random.nextGaussian());
            e.watts[bin] = volts * amps / (bin >= 90 ? slow : 1) * (1 + noise * random.nextGaussian());
        }
        if (finish) {
            List<double[]> points = new ArrayList<double[]>();
            long mono = 1_000_000;
            for (int bin = 88; bin < 100; bin++) {
                int samples = bin < 96 ? 4 : 9;
                for (int k = 0; k < samples; k++) {
                    double watts = volts * amps * Math.exp(-Math.max(0, bin - 95 + k / (double) samples) / 2.2);
                    points.add(new double[] {mono, bin, Math.round(watts * 100) / 100.0, volts + 0.02 * (bin - 88) + 0.001 * k});
                    // Within MAX_GAP_MS (25 s), as FinishingCurve.from requires: the Swift port validates a restored finish.
                    mono += 20_000;
                }
            }
            points.add(new double[] {mono, 100, Math.round(volts * amps * 0.25 * 100) / 100.0, volts + 0.26});
            e.finish = points.toArray(new double[0][]);
        }
        return e;
    }

    private static void evidence(ParityExport.Json out, Evidence e) {
        out.open('{').key("minutes").open('[');
        for (double m : e.minutes) out.str(Double.toString(m));
        out.close(']').key("watts").open('[');
        for (double w : e.watts) out.str(Double.toString(w));
        out.close(']').key("finish");
        if (e.finish == null) out.nul();
        else { out.open('['); for (double[] p : e.finish) value(out, p); out.close(']'); }
        out.close('}');
    }

    /** A curve's state as Java's constructor left it (for a curve the production store built). */
    @SuppressWarnings("unchecked")
    private static void state(ParityExport.Json out, ChargeSessionStore.Curve curve) throws Exception {
        out.open('{').key("charger").str(curve.charger.name()).key("qualified").num(curve.qualifiedSessions);
        for (String name : new String[] {"minutes", "watts", "familyWatts"}) {
            out.key(name).open('[');
            for (double x : (double[]) field(curve, name)) out.str(Double.toString(x));
            out.close(']');
        }
        out.key("counts").open('[');
        for (int x : (int[]) field(curve, "counts")) out.num(x);
        out.close(']').key("sources").open('[');
        for (long x : (long[]) field(curve, "sources")) out.str(Long.toUnsignedString(x));
        out.close(']').key("singleWatts").open('[');
        for (boolean x : (boolean[]) field(curve, "singleWatts")) out.bool(x);
        out.close(']').key("finishing").open('[');
        List<Object> finishing = (List<Object>) field(curve, "finishing");
        List<Long> sources = (List<Long>) field(curve, "finishingSource");
        for (int i = 0; i < finishing.size(); i++) {
            out.open('{').key("source").str(Long.toUnsignedString(sources.get(i))).key("points").open('[');
            for (Object p : (List<Object>) field(finishing.get(i), "points")) {
                value(out, new double[] {((Long) field(p, "mono")).doubleValue(), (Double) field(p, "soc"), (Double) field(p, "power"), (Double) field(p, "voltage")});
            }
            out.close(']').close('}');
        }
        out.close(']').close('}');
    }

    private static void queries(ParityExport.Json out, Tables t, ChargeSessionStore.Curve curve, double watts, double volts) {
        out.key("queries").open('[');
        double[] socs = {0, 20.5, 45, 60, 79.3, 85, 88, 89, 90, 92, 95, 96, 98, 99, 99.5};
        for (double soc : socs) {
            for (double target : new double[] {80, 90, 95, 100}) {
                query(out, "estimate", soc, target, duration(curve.estimate(soc, target)));
                query(out, "estimateProvisional", soc, target, duration(curve.estimateProvisional(soc, target)));
                query(out, "estimateJoined", soc, target, duration(curve.estimateJoined(soc, target, true)));
                query(out, "estimateJoinedStrict", soc, target, duration(curve.estimateJoined(soc, target, false)));
            }
            for (double w : new double[] {watts * 0.2, watts * 0.5, watts * 0.9, watts, watts * 1.4}) {
                query(out, "estimateFinishing", soc, w, duration(curve.estimateFinishing(soc, w)));
                query(out, "estimateFinishingVolts", soc, w, duration(curve.estimateFinishing(soc, w, volts + 0.3)));
                query(out, "powerMatch", soc, w, curve.powerMatch(soc, w).name());
                query(out, "powerMatchSingle", soc, w, curve.powerMatch(soc, w, true).name());
                query(out, "familyPowerMatch", soc, w, curve.familyPowerMatch(soc, w).name());
            }
            query(out, "familyWatts", soc, 0, curve.familyWatts(soc));
            query(out, "hasFinishingCoverage", soc, 0, curve.hasFinishingCoverage(soc));
        }
        out.close(']');
        // withObservedCurve on current-rate baselines at these levels, with and without provisional evidence.
        out.key("observed").open('[');
        for (double soc : new double[] {20.5, 60, 85, 89, 92, 96, 99, 99.5}) for (Double limit : new Double[] {null, 80d, 95d, 100d})
            for (double scale : new double[] {0.5, 1})
            for (boolean provisional : new boolean[] {false, true}) {
                double amps = watts * scale / volts;
                ChargingEstimate.Value now = new ChargingEstimate.Value(soc, true, 9);
                ChargingEstimate.Result base = ChargingEstimate.calculate(new ChargingEstimate.Value(1d, true, 9), new ChargingEstimate.Value(volts, true, 9),
                        new ChargingEstimate.Value(amps, true, 9), now, new ChargingEstimate.Value(12.8, true, 9), new ChargingEstimate.Value(limit, limit != null, 9));
                out.open('{').key("args").open('[').str(Double.toString(soc));
                dbl(out, limit);
                out.str(Double.toString(volts)).str(Double.toString(amps)).bool(provisional).close(']').key("expect");
                result(out, t, ChargingEstimate.withObservedCurve(base, now, curve, provisional));
                out.close('}');
            }
        out.close(']');
    }

    private static void query(ParityExport.Json out, String fn, double soc, double x, Object expect) {
        out.open('{').key("fn").str(fn).key("args").open('[').str(Double.toString(soc)).str(Double.toString(x)).close(']').key("expect");
        value(out, expect);
        out.close('}');
    }

    private static Object duration(ChargeSessionStore.Duration d) {
        return d == null ? null : a(d.minutes, d.sessions, d.provisional, d.single, d.joinedAt);
    }

    /** Synthetic curves (evidence written out, so Swift builds them with its own constructor) and the store's own. */
    private static void curves(ParityExport.Json out, Tables t, Path repo, List<ChargeSessionStore.Curve> curves) throws Exception {
        out.key("curves").open('[');
        Random random = new Random(1202);
        // 0: stock family, three agreeing recordings, one with a finish. 1: fast family, one recording (provisional only).
        // 2: stock, two strongly disagreeing recordings. 3: fast, two recordings with finishes, a gap below 50%.
        Object[][] specs = {
            {STOCK, new Evidence[] {synthetic(random, 20, 100, 2.6, 12.8, 50.2, 0.03, true), synthetic(random, 35, 100, 2.6, 12.8, 50.2, 0.03, false),
                    synthetic(random, 10, 92, 2.6, 12.8, 50.2, 0.03, false)}},
            {FAST, new Evidence[] {synthetic(random, 30, 100, 7.5, 12.8, 51.0, 0.02, false)}},
            {STOCK, new Evidence[] {synthetic(random, 40, 100, 2.6, 12.8, 50.2, 0.02, false), synthetic(random, 40, 100, 0.9, 12.8, 50.2, 0.02, false)}},
            {FAST, new Evidence[] {synthetic(random, 55, 100, 7.5, 12.8, 51.0, 0.03, true), synthetic(random, 60, 100, 7.5, 12.8, 51.0, 0.03, true),
                    synthetic(random, 20, 45, 7.5, 12.8, 51.0, 0.03, false)}},
            // 4: stock, two agreeing recordings that stop at 92% (a limit's charges): past charges' time to a limit, not to 100%.
            {STOCK, new Evidence[] {synthetic(random, 15, 92, 1.95, 12.8, 52.0, 0.02, false), synthetic(random, 25, 92, 1.95, 12.8, 52.0, 0.02, false)}},
            // 5: a UT5 MAX standard-charger history at its own bulk power, three recordings (beside the stock reference).
            {STOCK, new Evidence[] {synthetic(random, 30, 100, 1.98, 15.3, 52.0, 0.02, false), synthetic(random, 40, 100, 1.98, 15.3, 52.0, 0.02, false),
                    synthetic(random, 45, 100, 1.98, 15.3, 52.0, 0.02, false)}},
            // 6: the same with a quicker finish than the reference's: history shorter than the bundled time (guarded, blended).
            {STOCK, new Evidence[] {synthetic(random, 30, 100, 2.2, 15.3, 50.0, 0.02, false, 0.02), synthetic(random, 40, 100, 2.2, 15.3, 50.0, 0.02, false, 0.02)}},
        };
        for (Object[] spec : specs) {
            ChargeSessionStore.Charger charger = (ChargeSessionStore.Charger) spec[0];
            List<Evidence> evidence = Arrays.asList((Evidence[]) spec[1]);
            ChargeSessionStore.Curve curve = curve(charger, evidence);
            curves.add(curve);
            out.open('{').key("charger").str(charger.name()).key("evidence").open('[');
            for (Evidence e : evidence) evidence(out, e);
            out.close(']');
            double amps = charger == STOCK ? 2.6 : 7.5, volts = charger == STOCK ? 50.2 : 51.0;
            queries(out, t, curve, volts * amps, volts);
            out.close('}');
        }
        // The owner's committed UT5 MAX recordings, learned by the production store: each family from every recording.
        List<List<FastChargeTaperReplay.Sample>> sessions = FastChargeTaperReplay.read(sessionsCsv(repo));
        Path tmp = Files.createTempDirectory("parity-charging-");
        try {
            for (int i = 0; i < sessions.size(); i++) {
                File file = tmp.resolve(String.format("00000000-0000-0000-0000-%012d.csv", i)).toFile();
                FastChargeTaperReplay.journal(sessions.get(i), file);
                file.setLastModified(FastChargeTaperReplay.BASE_WALL + i * 1000L);
            }
            ChargeSessionStore.Snapshot snapshot = new ChargeSessionStore(tmp.toFile()).snapshot();
            for (ChargeSessionStore.Charger charger : new ChargeSessionStore.Charger[] {STOCK, FAST}) {
                ChargeSessionStore.Curve curve = snapshot.curves.get(ChargeSessionStore.key("fixture", charger));
                curves.add(curve);
                out.open('{').key("charger").str(charger.name()).key("state");
                state(out, curve);
                double amps = charger == STOCK ? 2.0 : 9.9, volts = charger == STOCK ? 52.5 : 53.0;
                queries(out, t, curve, volts * amps, volts);
                out.close('}');
            }
        } finally {
            File[] files = tmp.toFile().listFiles();
            if (files != null) for (File f : files) Files.delete(f.toPath());
            Files.delete(tmp);
        }
        out.close(']');
    }

    static Path sessionsCsv(Path repo) { return repo.resolve("docs/validation/data/fast-charge-taper-v7/sessions.csv"); }

    // ---------------------------------------------------------------- traces

    /** A trace's setup and frames. */
    static final class Trace {
        final String name; int reference = 2538, finish = 2538; ChargeSessionStore.Charger chosen; Integer stockCurve, fastCurve;
        UsableCapacity.Learned usable; Double alert;
        /** Frames without a link are only observed: no estimate is asked for them (the app's screens are not drawn). */
        boolean skipUnlinked;
        /** Record a step every this many frames, and at every change of what the estimate shows. */
        int every = 1;
        final List<Frame> frames = new ArrayList<Frame>();
        Trace(String name) { this.name = name; }
    }

    private static void traces(ParityExport.Json out, Tables t, Path repo, List<ChargeSessionStore.Curve> curves) throws Exception {
        List<Trace> traces = new ArrayList<Trace>();
        ownerSessions(repo, traces);
        replayCases(traces);
        synthetic(traces);
        withHistory(repo, traces);
        out.key("traces").open('[');
        for (Trace trace : traces) trace(out, t, trace, curves);
        out.close(']');
    }

    /** The committed owner recordings (10 s readings), each through the pipeline: Automatic, a chosen charger, lower limits. */
    private static void ownerSessions(Path repo, List<Trace> traces) throws Exception {
        List<List<FastChargeTaperReplay.Sample>> sessions = FastChargeTaperReplay.read(sessionsCsv(repo));
        for (int index = 0; index < sessions.size(); index++) {
            List<FastChargeTaperReplay.Sample> session = sessions.get(index);
            ChargeSessionStore.Charger charger = ChargeSessionStore.Charger.valueOf(session.get(0).charger);
            double limit = index % 4 == 1 ? 80 : index % 4 == 3 ? 95 : 100;
            Trace trace = new Trace("owner session " + index + " (" + charger + ", limit " + (int) limit + (index % 3 == 0 ? ", chosen" : ", Automatic")
                    + (index % 2 == 0 ? ", start seen" : ", start not seen") + ")");
            trace.chosen = index % 3 == 0 ? charger : null;
            trace.every = 12;
            long start = FastChargeTaperReplay.mono(session.get(0));
            if (index % 2 == 0) trace.frames.add(new Frame(start - 20_000, 0d, session.get(0).soc, null, null, 0, null, 15.3, limit));
            for (FastChargeTaperReplay.Sample s : session) {
                long now = FastChargeTaperReplay.mono(s);
                trace.frames.add(new Frame(now, 1d, s.soc, s.volts, s.amps, now, index >= 11 ? 24d : null, 15.3, limit));
            }
            traces.add(trace);
        }
    }

    /** StockVoltageReplayTrace's charges (stock and fast, with recording breaks), their parts' physical times kept. */
    private static void replayCases(List<Trace> traces) {
        int n = 0;
        for (StockVoltageReplayTrace.Case c : StockVoltageReplayTrace.ALL) {
            Trace trace = new Trace("replay " + c.name + (n % 2 == 0 ? " (chosen)" : " (Automatic)"));
            trace.chosen = n % 2 == 0 ? c.charger : null;
            trace.every = 10;
            long base = 5_000_000_000L;
            for (StockVoltageReplayTrace.Part part : c.parts) {
                for (StockVoltageReplayTrace.Point p : part.points) {
                    long now = base + part.physicalOffset + p.elapsed;
                    trace.frames.add(new Frame(now, 1d, p.soc, p.volts, p.amps, now, null, 15.3, 100d));
                }
            }
            traces.add(trace);
            n++;
        }
    }

    /** Frames of a constant-current charge with a CC-CV finish: soc counts Ah at the rated capacity until fromSoc, then holds. */
    private static void charge(Trace trace, long start, long step, int frames, double soc, double rated, double amps, double volts0, double voltsPerPercent,
            Double temp, Double limit, double fadeFrom, double fadeTau) {
        double charge = soc;
        long fadeStart = -1;
        for (int i = 0; i < frames; i++) {
            long now = start + i * step;
            double current = amps;
            if (charge >= fadeFrom) {
                if (fadeStart < 0) fadeStart = now;
                current = amps * Math.exp(-(now - fadeStart) / 60000d / fadeTau);
            }
            charge = Math.min(100, charge + current * step / 3_600_000d / rated * 100 * (charge >= fadeFrom ? 0.25 : 1));
            double shown = Math.min(100, Math.floor(charge));
            double v = Math.round((volts0 + voltsPerPercent * charge) * 1000) / 1000.0;
            trace.frames.add(new Frame(now, 1d, shown, v, -Math.round(current * 100) / 100.0, now, temp, rated, limit));
        }
    }

    private static void synthetic(List<Trace> traces) {
        long t0 = 9_000_000_000L;
        // A GT3 Max on its standard charger: the seeded finish, the percent holding at the top, the current fading.
        Trace gt3 = new Trace("GT3 Max standard charger: seeded finish (start seen)");
        gt3.reference = -1; gt3.finish = FinishAllowance.GT3_MAX; gt3.every = 8;
        gt3.frames.add(new Frame(t0 - 30_000, 0d, 84d, null, null, 0, null, 10.4, null));
        charge(gt3, t0, 10_000, 1400, 84, 10.4, 1.27, 48.0, 0.06, null, null, 96, 25);
        traces.add(gt3);
        // The same charge first seen mid-finish (a restart): no start, no peak until three frames.
        Trace gt3late = new Trace("GT3 Max standard charger: first seen in the finish");
        gt3late.reference = -1; gt3late.finish = FinishAllowance.GT3_MAX; gt3late.every = 2;
        charge(gt3late, t0, 10_000, 500, 96.2, 10.4, 0.62, 53.5, 0.01, null, 100d, 96.2, 25);
        traces.add(gt3late);
        // An unmapped model with no charge limit read: the generic finish, learned usable capacity (robust and provisional).
        for (boolean provisional : new boolean[] {false, true}) {
            Trace generic = new Trace("unmapped model, generic finish, usable capacity" + (provisional ? " (provisional)" : ""));
            generic.reference = -1; generic.finish = 0; generic.every = 8;
            generic.usable = provisional ? new UsableCapacity.Learned(11.1, 1, true) : new UsableCapacity.Learned(10.9, 3, false);
            generic.chosen = provisional ? null : STOCK;
            charge(generic, t0, 15_000, 1200, 42, 12.8, 3.1, 46.5, 0.08, null, provisional ? null : 85d, 92, 18);
            traces.add(generic);
        }
        // A UT5 MAX fast charge from cold: the BMS's cold levels as the battery warms, Charge done by's cold tail.
        Trace cold = new Trace("UT5 MAX high-speed charger, cold battery (slowed, warming)");
        cold.every = 6;
        cold.frames.add(new Frame(t0 - 10_000, 0d, 35d, null, null, 0, 9d, 15.3, 100d));
        double soc = 35, temp = 9;
        for (int i = 0; i < 900; i++) {
            long now = t0 + i * 5_000L;
            double amps = i < 6 ? 1.3 : temp < 15 ? 5.5 : temp < 20 ? 8.5 : soc < 80 ? 10.05 : 8.0;
            soc = Math.min(99, soc + amps * 5 / 3600.0 / 15.3 * 100);
            temp += 0.13 * 5 / 60;
            double volts = Math.round((48.6 + 0.055 * soc + 0.1 * amps) * 1000) / 1000.0;
            cold.frames.add(new Frame(now, 1d, Math.floor(soc), volts, -amps, now, (double) Math.round(temp), 15.3, 100d));
        }
        traces.add(cold);
        // A hot battery right after a ride: 1.5 A held low, then full current; a limit of 90.
        Trace hot = new Trace("UT5 MAX high-speed charger, hot battery held low (chosen, limit 90)");
        hot.chosen = FAST; hot.every = 2;
        soc = 52;
        for (int i = 0; i < 260; i++) {
            long now = t0 + i * 2_000L;
            double amps = i < 4 ? 1.3 : i < 150 ? 1.52 + 0.01 * (i % 3) : 10.05;
            soc = Math.min(99, soc + amps * 2 / 3600.0 / 15.3 * 100);
            double volts = Math.round((48.9 + 0.055 * soc + 0.1 * amps) * 1000) / 1000.0;
            hot.frames.add(new Frame(now, 1d, Math.floor(soc), volts, -amps, now, i < 150 ? 37d : 36d, 15.3, 90d));
        }
        traces.add(hot);
        // A UT5 MAX on Automatic: a pause and replug (start seen), a lost link and reconnect, stale and unpaired readings.
        Trace restarts = new Trace("UT5 MAX standard charger: pause, replug, lost link, stale readings");
        restarts.every = 1;
        charge(restarts, t0, 10_000, 40, 60, 15.3, 2.05, 49.3, 0.05, null, 100d, 101, 1);
        long t = t0 + 400_000;
        restarts.frames.add(new Frame(t, 0d, 61d, 50.5, 0d, t, null, 15.3, 100d));
        restarts.frames.add(new Frame(t + 30_000, null, 61d, 50.5, 0d, t + 30_000, null, 15.3, 100d));
        charge(restarts, t + 60_000, 10_000, 30, 61, 15.3, 2.2, 49.4, 0.05, null, 100d, 101, 1);
        Frame lost = new Frame(t + 400_000, 1d, null, null, null, 0, null, 15.3, 100d);
        lost.linked = false;
        restarts.frames.add(lost);
        charge(restarts, t + 460_000, 10_000, 20, 62, 15.3, 2.15, 49.4, 0.05, null, 100d, 101, 1);
        restarts.frames.add(new Frame(t + 700_000, 1d, 63d, 52.1, null, 0, null, 15.3, 100d));
        restarts.frames.add(new Frame(t + 710_000, 1d, 63d, null, null, 0, null, null, 100d));
        restarts.frames.add(new Frame(t + 720_000, 1d, 63d, 52.1, -0.03, t + 720_000, null, 15.3, 100d));
        restarts.frames.add(new Frame(t + 730_000, 1d, null, 52.1, -2.1, t + 730_000, null, 15.3, 100d));
        restarts.frames.add(new Frame(t + 740_000, 1d, 63d, 52.1, -2.1, t + 740_000, null, null, 100d));
        charge(restarts, t + 750_000, 10_000, 70, 63, 15.3, 2.1, 49.5, 0.05, null, 100d, 101, 1);
        traces.add(restarts);
        // An unmapped model with both families learned: Automatic picks by power (LearnedChargerMatch), past charges set the time.
        for (int k = 0; k < 2; k++) {
            Trace learned = new Trace("learned charger and personal history, " + (k == 0 ? "standard charger" : "fast charger, limit 95"));
            learned.reference = -1; learned.finish = 0; learned.stockCurve = 0; learned.fastCurve = 1; learned.every = 10;
            learned.frames.add(new Frame(t0 - 10_000, 0d, 30d, null, null, 0, null, 12.8, k == 0 ? 100d : 95d));
            charge(learned, t0, 10_000, 1500, 30, 12.8, k == 0 ? 2.6 : 7.5, 46.0, 0.1, null, k == 0 ? 100d : 95d, 92, 20);
            traces.add(learned);
        }
        // An unmapped model with disagreeing and gapped history (curves 2 and 3), chosen chargers.
        for (int k = 0; k < 2; k++) {
            Trace odd = new Trace("personal history that disagrees or has gaps, " + (k == 0 ? "standard" : "fast"));
            odd.reference = -1; odd.finish = 0; odd.stockCurve = 2; odd.fastCurve = 3; odd.chosen = k == 0 ? STOCK : FAST; odd.every = 10;
            charge(odd, t0, 10_000, 1200, 38, 12.8, k == 0 ? 2.6 : 7.5, 46.0, 0.1, null, 90d, 93, 15);
            traces.add(odd);
        }
    }

    /** The UT5 MAX with the owner's learned curves (curves 7 and 8, from every recording: history, not a holdout). */
    private static void withHistory(Path repo, List<Trace> traces) throws Exception {
        List<List<FastChargeTaperReplay.Sample>> sessions = FastChargeTaperReplay.read(sessionsCsv(repo));
        int[][] picks = {{9, 100}, {9, 80}, {15, 100}, {15, 90}, {3, 95}, {13, 100}};
        for (int[] pick : picks) {
            List<FastChargeTaperReplay.Sample> session = sessions.get(pick[0]);
            ChargeSessionStore.Charger charger = ChargeSessionStore.Charger.valueOf(session.get(0).charger);
            Trace trace = new Trace("owner session " + pick[0] + " with the owner's learned curves (" + charger + ", limit " + pick[1] + ")");
            trace.stockCurve = 7; trace.fastCurve = 8; trace.every = 10;
            trace.chosen = pick[0] == 13 ? null : charger;
            trace.alert = pick[1] == 100 ? 90d : null;
            long start = FastChargeTaperReplay.mono(session.get(0));
            trace.frames.add(new Frame(start - 20_000, 0d, session.get(0).soc, null, null, 0, null, 15.3, (double) pick[1]));
            for (FastChargeTaperReplay.Sample s : session) {
                long now = FastChargeTaperReplay.mono(s);
                trace.frames.add(new Frame(now, 1d, s.soc, s.volts, s.amps, now, null, 15.3, (double) pick[1]));
            }
            traces.add(trace);
        }
        // A UT5 MAX standard charge whose pack voltage the pack model finds implausible for its gauge (it declines): the stock
        // reference with the voltage match, its full-charge allowance, and the owner's history beside it (blend, guard).
        for (int k = 0; k < 3; k++) {
            Trace implausible = new Trace("UT5 MAX standard charger, pack model declines, " + (k == 0 ? "with longer" : k == 1 ? "without" : "with shorter")
                    + " history (limit " + (k == 2 ? "100" : "95") + ")");
            implausible.chosen = STOCK; implausible.every = 6;
            if (k != 1) implausible.stockCurve = k == 0 ? 5 : 6;
            charge(implausible, 9_000_000_000L, 10_000, 1300, 50, 15.3, 1.98, 48.7, 0.075, null, k == 2 ? 100d : 95d, 101, 1);
            traces.add(implausible);
        }
        // An unmapped model whose past charges stop at 92%: their time to an 85% limit, carried on to 100% beside it (limitRate).
        Trace carried = new Trace("unmapped model, past charges to a limit only (limit 85)");
        carried.reference = -1; carried.finish = 0; carried.chosen = STOCK; carried.stockCurve = 4; carried.every = 6;
        charge(carried, 9_000_000_000L, 10_000, 900, 30, 12.8, 2.6, 46.0, 0.1, null, 85d, 101, 1);
        traces.add(carried);
        // Review of #692 (F03): the stock reference admitted at 89% and 106 W, the link lost with no estimate asked, then a
        // reconnect at 95.4 W: the gate was reset with the lost link, so the reference's 20% grace no longer holds it.
        Trace regained = new Trace("UT5 MAX standard charger: reference admitted, link lost unseen, back outside its band");
        regained.chosen = STOCK; regained.skipUnlinked = true;
        long r0 = 9_000_000_000L;
        regained.frames.add(new Frame(r0 - 20_000, 0d, 89d, null, null, 0, null, 15.3, 100d));
        for (int k = 0; k < 6; k++) regained.frames.add(new Frame(r0 + k * 2_000, 1d, 89d, 53.0, -2.0, r0 + k * 2_000, null, 15.3, 100d));
        Frame gone = new Frame(r0 + 14_000, 1d, null, null, null, 0, null, 15.3, 100d);
        gone.linked = false;
        regained.frames.add(gone);
        for (int k = 0; k < 4; k++) regained.frames.add(new Frame(r0 + 16_000 + k * 2_000, 1d, 89d, 53.0, -1.8, r0 + 16_000 + k * 2_000, null, 15.3, 100d));
        traces.add(regained);
        // An unmapped model with no limit (charge alerts offered there), alert at 80: minutesToAlert beside the time to 100%.
        Trace alert = new Trace("unmapped model, no charge limit, charge alert at 80");
        alert.reference = -1; alert.finish = 0; alert.alert = 80d; alert.every = 6;
        charge(alert, 9_000_000_000L, 15_000, 900, 50, 12.8, 3.1, 46.5, 0.08, null, null, 92, 18);
        traces.add(alert);
    }

    private static void trace(ParityExport.Json out, Tables t, Trace trace, List<ChargeSessionStore.Curve> curves) {
        ChargeSessionStore.Curve stock = trace.stockCurve == null ? null : curves.get(trace.stockCurve);
        ChargeSessionStore.Curve fast = trace.fastCurve == null ? null : curves.get(trace.fastCurve);
        Pipeline p = new Pipeline(trace.reference, trace.finish, trace.chosen, stock, fast, trace.usable);
        out.open('{').key("name").str(trace.name).key("setup").open('{')
                .key("reference").num(trace.reference).key("finish").num(trace.finish)
                .key("chosen");
        if (trace.chosen == null) out.nul(); else out.str(trace.chosen.name());
        out.key("stockCurve");
        if (trace.stockCurve == null) out.nul(); else out.num(trace.stockCurve);
        out.key("fastCurve");
        if (trace.fastCurve == null) out.nul(); else out.num(trace.fastCurve);
        out.key("usable");
        if (trace.usable == null) out.nul(); else value(out, a(trace.usable.ahPer100, trace.usable.recordings, trace.usable.provisional));
        out.key("alert");
        dbl(out, trace.alert);
        out.key("skipUnlinked").bool(trace.skipUnlinked);
        out.close('}');
        // Each frame, as one comma-separated line: now less the trace's base, charging state, soc, volts, amps, frameMs (-1
        // when it is now itself), temperature, rated Ah, charge limit and 1 when linked. An empty field is a null reading.
        long base = trace.frames.get(0).now;
        out.key("base").num(base);
        out.key("frames").open('[');
        for (Frame f : trace.frames) {
            out.str((f.now - base) + "," + c(f.state) + "," + c(f.soc) + "," + c(f.volts) + "," + c(f.amps) + ","
                    + (f.frameMs == f.now ? -1 : f.frameMs) + "," + c(f.temp) + "," + c(f.rated) + "," + c(f.limit) + "," + (f.linked ? 1 : 0));
        }
        out.close(']');
        out.key("steps").open('[');
        String last = null;
        for (int i = 0; i < trace.frames.size(); i++) {
            Frame f = trace.frames.get(i);
            p.observe(f);
            if (trace.skipUnlinked && !f.linked) continue;
            ChargingEstimate.Result computed = p.computed(f, f.limit);
            boolean holding = p.hold.holding(PROFILE, f.now);
            ChargingEstimate.Result shown = holding ? ChargingEstimate.estimating(computed) : computed;
            // ScooterService.chargeAlertEstimate: the same estimate with the alert's level as its target, after the shown one,
            // on every frame (it runs the reference gate and the taper's held finish too).
            ChargingEstimate.Result alertShown = null;
            if (trace.alert != null) {
                ChargingEstimate.Result alertComputed = p.computed(f, trace.alert);
                alertShown = holding ? ChargingEstimate.estimating(alertComputed) : alertComputed;
            }
            String key = shown == null ? "null" : shown.label + "|" + shown.status + "|" + shown.learnedToFull + shown.referenceToFull + shown.learnedToLimit;
            boolean record = i % trace.every == 0 || i == trace.frames.size() - 1 || !key.equals(last);
            last = key;
            if (!record) continue;
            out.open('[').num(i);
            ChargeSessionStore.Charger charger = p.charger(f.now);
            if (charger == null) out.nul(); else out.str(charger.name());
            out.bool(holding);
            ChargeSlowdown.State slowed = p.slowdown.state(PROFILE, f.now);
            out.bool(slowed.slowed);
            if (slowed.cause == null) out.nul(); else out.str(slowed.cause.name());
            out.bool(slowed.coldTail);
            out.str(Double.toString(slowed.warmRate));
            ChargeProgressTracker.Progress progress = p.progress.progress(PROFILE, f.now);
            if (progress == null) out.nul();
            else value(out, a(progress.ageMinutes, progress.startSoc, progress.startObserved, progress.ageInferred, progress.levelMinutes,
                    progress.peakAmps, progress.lowMinutes));
            ChargingEstimate.Value steady = p.current.steady(PROFILE, Pipeline.v(f.amps, f.frameMs), f.now);
            dbl(out, steady == null ? null : steady.number);
            out.str(Double.toString(p.taper.tau()));
            result(out, t, computed);
            if (shown == computed) out.num(0); else result(out, t, shown);
            // The tile's time to 100% beside a limit, its status, and what a recording saves.
            dbl(out, ChargingEstimate.minutesToFullBesideLimit(shown, f.soc));
            out.num(t.status(ChargingEstimate.statusBesideLimit(shown, f.soc)));
            ChargeSessionStore.Estimate snap = ChargingEstimate.recordingSnapshot(computed);
            out.str(snap.fullSource == null ? "" : snap.fullSource.name()).str(snap.limitSource == null ? "" : snap.limitSource.name());
            out.num(t.status(ChargingEstimate.knownFullCutoff(shown == null ? null : shown.status)));
            if (trace.alert != null) {
                result(out, t, alertShown);
                dbl(out, ChargingEstimate.minutesToAlert(alertShown, shown));
            }
            out.close(']');
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- charge alerts

    /**
     * ChargeAlertPolicy: its pure helpers and wording, then scripted and seeded charges as operations (settings changes,
     * skip, resume, idle, steps with link states, stale and missing readings, clock jumps), each followed by what the
     * policy then says: the event, watching and its deadline, the last percent, takeDirty, and the state and settings text.
     */
    private static void alerts(ParityExport.Json out) {
        out.key("alerts").open('{');
        out.key("units").open('[');
        for (String text : new String[] {null, "", "charge=1;at=83;low=1;below=3;notify=1;alarm=0", "charge=1;at=200;notify=0;alarm=1",
                "garbage", "at=x;below=12", " charge = 1 ; at = 65 ;low=0", "charge=1;at=+70;alarm=1;notify=1"})
            unit(out, "settings.decode", a(text), ChargeAlertPolicy.Settings.decode(text).encode());
        for (String text : new String[] {null, "", "session=1;start=40;best=60;fired=80;seen=1800000000000;low=1", "session=1;start=70;best=60;seen=5",
                "session=1;start=10;best=20;fired=0;seen=x", "session=1;start=-5;best=140;fired=300;seen=-7;low=0", "session=0;low=1"})
            unit(out, "state.decode", a(text), ChargeAlertPolicy.State.decode(text).encode());
        for (int at : new int[] {-10, 0, 49, 52, 53, 57, 58, 77, 78, 99, 100, 140}) for (int below : new int[] {0, 7, 8, 22, 23, 60})
            unit(out, "settings.new", a(at, below), new ChargeAlertPolicy.Settings(true, at, true, below, true, false).encode());
        ChargeAlertPolicy.Settings[] samples = {null, ChargeAlertPolicy.Settings.OFF, new ChargeAlertPolicy.Settings(true, 70, false, 20, true, false),
            new ChargeAlertPolicy.Settings(true, 100, true, 15, false, true), new ChargeAlertPolicy.Settings(false, 80, true, 25, true, false)};
        for (int i = 0; i < samples.length; i++) {
            for (boolean offered : new boolean[] {false, true}) {
                for (Double pct : new Double[] {null, Double.NaN, -1d, 50d, 69.4, 69.5, 70d, 85d, 101d})
                    unit(out, "countdownLevel", a(i, offered, pct), ChargeAlertPolicy.countdownLevel(offered, samples[i], pct));
                unit(out, "shortcutLevel", a(i, offered), ChargeAlertPolicy.shortcutLevel(offered, samples[i]));
                unit(out, "shortcutLow", a(i, offered), ChargeAlertPolicy.shortcutLow(offered, samples[i]));
            }
            if (samples[i] != null) for (boolean canNotify : new boolean[] {false, true})
                unit(out, "delivers", a(i, canNotify), samples[i].delivers(canNotify));
        }
        for (int level : new int[] {50, 85, 100}) {
            unit(out, "levelText", a(level), ChargeAlertPolicy.levelText(level));
            unit(out, "watchTitle", a(level), ChargeAlertPolicy.watchTitle(level));
            for (Integer pct : new Integer[] {null, 0, 42, 120}) for (boolean fresh : new boolean[] {false, true}) {
                unit(out, "watchText", a(pct, fresh, level), ChargeAlertPolicy.watchText(pct, fresh, level));
                unit(out, "watchProgress", a(pct, level), ChargeAlertPolicy.watchProgress(pct, level));
            }
            for (ChargeAlertPolicy.Event event : ChargeAlertPolicy.Event.values()) {
                unit(out, "alertTitle", a(event.name(), level), ChargeAlertPolicy.alertTitle(event, level));
                unit(out, "alertText", a(event.name(), "UT5 Max", level), ChargeAlertPolicy.alertText(event, "UT5 Max", level));
            }
        }
        out.close(']');
        out.key("runs").open('[');
        // Scripted: a charge to 80% alerting once, a stop at 99% for Full, a low alert and its re-arm, a level chosen past
        // the battery, a lost link pausing the watch, the 12-hour cap, a reconnect within the session, a restart from text.
        List<List<Object[]>> runs = new ArrayList<List<Object[]>>();
        List<Object[]> r = new ArrayList<Object[]>();
        r.add(op("settings", 1, 80, 0, 20, 1, 0));
        for (int pct = 60; pct <= 84; pct++) r.add(step(60_000, "CONNECTED", 1d, (double) pct, 0, true, true));
        r.add(op("skip")); r.add(step(60_000, "CONNECTED", 1d, 85d, 0, true, true)); r.add(op("resume"));
        for (int k = 0; k < 5; k++) r.add(step(60_000, "CONNECTED", 0d, 85d, 0, true, true));
        runs.add(r);
        r = new ArrayList<Object[]>();
        r.add(op("settings", 1, 100, 1, 25, 0, 1));
        for (int pct = 90; pct <= 99; pct++) r.add(step(120_000, "CONNECTED", 1d, (double) pct, 5_000, true, false));
        r.add(step(30_000, "CONNECTED", 0d, 99d, 0, true, false));
        r.add(step(30_000, "RECONNECTING", 0d, 99d, 0, true, false));
        r.add(step(200_000, "CONNECTED", 0d, 98d, 50_000, true, false));
        for (int pct = 40; pct >= 10; pct -= 5) r.add(step(600_000, "CONNECTED", 0d, (double) pct, 0, true, false));
        for (int pct = 20; pct <= 35; pct += 3) r.add(step(600_000, "CONNECTED", 1d, (double) pct, 0, true, false));
        runs.add(r);
        r = new ArrayList<Object[]>();
        r.add(op("settings", 1, 70, 0, 20, 1, 0));
        r.add(step(1000, "CONNECTED", 1d, 50d, 0, true, true));
        r.add(step(10_000, "RECONNECTING", 1d, 51d, 0, true, true));
        r.add(step(100_000, "RECONNECTING", null, null, 0, true, true));
        r.add(step(100_000, "LOST", null, null, 0, true, true));
        r.add(op("resume"));
        r.add(step(10_000, "CONNECTED", 1d, 72d, 0, true, true));
        r.add(op("settings", 1, 75, 0, 20, 1, 0));
        r.add(step(10_000, "CONNECTED", 1d, 72d, 0, true, true));
        r.add(op("settings", 1, 60, 0, 20, 1, 0));
        r.add(step(10_000, "CONNECTED", 1d, 76d, 0, true, true));
        r.add(op("idle"));
        r.add(step(13 * 3_600_000L, "CONNECTED", 1d, 70d, 0, true, true));
        r.add(op("settings", 1, 90, 0, 20, 1, 0));
        for (int k = 0; k < 14; k++) r.add(step(3_600_000L, "CONNECTED", 1d, 72d, 0, true, true));
        r.add(op("restore"));
        r.add(step(-120_000, "CONNECTED", 1d, 73d, 0, true, true));
        r.add(step(60_000, "CONNECTED", 1d, 76d, 0, false, true));
        r.add(step(60_000, "CONNECTED", 1d, 91d, 0, true, false));
        runs.add(r);
        // Review of #692 (F01): saved state with the extreme last-seen times: Java's longs wrap, nothing traps.
        for (String seen : new String[] {"-9223372036854775808", "9223372036854775807"}) {
            r = new ArrayList<Object[]>();
            r.add(op("settings", 1, 80, 1, 20, 1, 0));
            r.add(op("load", "session=1;start=40;best=60;fired=0;seen=" + seen + ";low=0"));
            r.add(step(1000, "CONNECTED", 1d, 61d, 0, true, true));
            r.add(op("load", "session=1;start=40;best=60;fired=0;seen=" + seen + ";low=1"));
            r.add(step(1000, "CONNECTED", 0d, 10d, 0, true, true));
            r.add(step(-5_000_000L, "CONNECTED", 1d, 85d, 0, true, true));
            runs.add(r);
        }
        Random random = new Random(80261202);
        String[] links = {"CONNECTED", "CONNECTED", "CONNECTED", "RECONNECTING", "LOST"};
        for (int n = 0; n < 8; n++) {
            r = new ArrayList<Object[]>();
            double pct = 20 + random.nextInt(60);
            boolean charging = true;
            for (int k = 0; k < 120; k++) {
                int pick = random.nextInt(40);
                if (pick == 0) r.add(op("settings", random.nextInt(4) == 0 ? 0 : 1, 45 + random.nextInt(60), random.nextInt(2), random.nextInt(55),
                        random.nextInt(3) == 0 ? 0 : 1, random.nextInt(4) == 0 ? 1 : 0));
                else if (pick == 1) r.add(op("skip"));
                else if (pick == 2) r.add(op("resume"));
                else if (pick == 3) r.add(op("idle"));
                else if (pick == 4) r.add(op("restore"));
                else {
                    if (random.nextInt(25) == 0) charging = !charging;
                    pct = Math.max(0, Math.min(100, pct + (charging ? random.nextDouble() * 1.5 : -random.nextDouble())));
                    if (random.nextInt(30) == 0) pct = Math.max(0, pct - 5);
                    long after = random.nextInt(20) == 0 ? -30_000 : random.nextInt(15) == 0 ? 4 * 3_600_000L : 15_000 + random.nextInt(100_000);
                    r.add(step(after, links[random.nextInt(links.length)], random.nextInt(25) == 0 ? null : charging ? 1d : 0d,
                            random.nextInt(25) == 0 ? null : Math.round(pct * 10) / 10.0, random.nextInt(10) == 0 ? 60_000 : random.nextInt(5_000),
                            random.nextInt(10) != 0, random.nextInt(8) != 0));
                }
            }
            if (n == 0) r.add(0, op("settings", 1, 80, 1, 20, 1, 0));
            runs.add(r);
        }
        for (List<Object[]> run : runs) alertRun(out, run);
        out.close(']');
        out.close('}');
    }

    private static Object[] op(String kind, Object... args) {
        Object[] all = new Object[args.length + 1];
        all[0] = kind;
        System.arraycopy(args, 0, all, 1, args.length);
        return all;
    }

    /** A step after this many ms (both clocks move), link, charging, percent, the readings' age, offered and canNotify. */
    private static Object[] step(long after, String link, Double charging, Double percent, long age, boolean offered, boolean canNotify) {
        return op("step", after, link, charging, percent, age, offered, canNotify);
    }

    private static void alertRun(ParityExport.Json out, List<Object[]> run) {
        long mono = 5_000_000L, wall = 1_800_000_000_000L;
        ChargeAlertPolicy policy = new ChargeAlertPolicy(null, null);
        out.open('[');
        for (Object[] o : run) {
            String kind = (String) o[0];
            String event = "";
            if (kind.equals("settings")) policy.settings(new ChargeAlertPolicy.Settings((Integer) o[1] == 1, (Integer) o[2], (Integer) o[3] == 1,
                    (Integer) o[4], (Integer) o[5] == 1, (Integer) o[6] == 1));
            else if (kind.equals("skip")) policy.skip();
            else if (kind.equals("resume")) policy.resume();
            else if (kind.equals("idle")) policy.idle();
            else if (kind.equals("load")) policy = new ChargeAlertPolicy(policy.settings(), ChargeAlertPolicy.State.decode((String) o[1]));
            else if (kind.equals("restore")) policy = new ChargeAlertPolicy(ChargeAlertPolicy.Settings.decode(policy.settings().encode()),
                    ChargeAlertPolicy.State.decode(policy.state().encode()));
            else {
                long after = (Long) o[1], age = (Long) o[5];
                mono += after; wall += after;
                event = policy.step(mono, wall, (Boolean) o[6], (Boolean) o[7], ChargeAlertPolicy.Link.valueOf((String) o[2]),
                        (Double) o[3], mono - age, (Double) o[4], mono - age).name();
            }
            out.open('[');
            value(out, o);
            out.str(event).bool(policy.watching()).num(policy.watchDeadline());
            if (policy.percent() == null) out.nul(); else out.num(policy.percent());
            out.bool(policy.percentFresh()).bool(policy.takeDirty()).str(policy.state().encode()).str(policy.settings().encode());
            out.close(']');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- Charge done by's measuring window, the time tile's choice

    private static void measure(ParityExport.Json out) {
        out.key("measure").open('[');
        Random random = new Random(1212);
        String[] profiles = {"fixture", "fixture", "fixture", "other", null};
        for (int n = 0; n < 12; n++) {
            ChargeMeasureWindow window = new ChargeMeasureWindow();
            long mono = 1_000_000, wall = 1_800_000_000_000L;
            out.open('[');
            for (int k = 0; k < 40; k++) {
                int pick = random.nextInt(12);
                Object[] o;
                String result;
                if (pick == 0 || k == 0) {
                    long cautious = wall + (random.nextInt(4) == 0 ? 60_000 : 5 * 60_000 + random.nextInt(20) * 60_000);
                    int minute = random.nextInt(8) == 0 ? 1440 : random.nextInt(1440);
                    String profile = random.nextInt(8) == 0 ? "" : "fixture";
                    o = a("start", profile, minute, mono, wall, cautious);
                    try { window.start(profile, minute, mono, wall, cautious); result = "ok"; } catch (IllegalArgumentException refused) { result = "refused"; }
                } else if (pick == 1) {
                    long cautious = wall + random.nextInt(15) * 60_000;
                    int minute = random.nextInt(1440);
                    o = a("retarget", minute, mono, wall, cautious);
                    window.retarget(minute, mono, wall, cautious); result = "";
                } else if (pick == 2) { o = a("arm"); window.arm(); result = ""; }
                else if (pick == 3 && random.nextInt(3) == 0) { o = a("finish"); window.finish(); result = ""; }
                else {
                    long step = random.nextInt(15) == 0 ? -5_000 : random.nextInt(90_000);
                    mono += step; wall += step;
                    String selected = profiles[random.nextInt(profiles.length)];
                    boolean linked = random.nextInt(6) != 0, ready = linked && random.nextInt(5) != 0;
                    Integer charging = random.nextInt(8) == 0 ? null : random.nextInt(6) == 0 ? 0 : 1;
                    boolean ageKnown = random.nextInt(4) == 0;
                    o = a("evaluate", mono, selected, linked, ready, charging, ageKnown);
                    ChargeMeasureWindow.Decision d = window.evaluate(mono, selected, linked, ready, charging, ageKnown);
                    result = d.step.name() + "|" + d.measured + "|" + (d.reason == null ? "" : d.reason);
                }
                out.open('[');
                value(out, o);
                out.str(result).bool(window.active()).bool(window.arming()).str(window.profile()).num(window.minute()).num(window.remainingMs(mono));
                out.close(']');
            }
            out.close(']');
        }
        out.close(']');
        out.key("timeReadings").open('[');
        for (Double target : new Double[] {null, Double.NaN, 0d, 80d, 99.5, 100d}) for (boolean offered : new boolean[] {false, true})
            for (boolean countdown : new boolean[] {false, true}) {
                int source = ChargeTimeReadings.limitSource(target, offered, countdown);
                unit(out, "limitSource", a(target, offered, countdown), a(source, ChargeTimeReadings.limitSource(target, countdown),
                        ChargeTimeReadings.two(source), ChargeTimeReadings.oneReadingTarget(target, source), ChargeTimeReadings.namedTarget(target, offered)));
            }
        for (String stored : new String[] {null, "", "full", "limit", "FULL", "x"}) for (boolean two : new boolean[] {false, true}) {
            int preferred = ChargeTimeReadings.preferred(stored), shown = ChargeTimeReadings.shown(two, preferred);
            unit(out, "choice", a(stored, two), a(preferred, shown, ChargeTimeReadings.other(shown), ChargeTimeReadings.encode(shown)));
        }
        for (String profile : new String[] {null, "", "unconfigured", "abc-123"}) unit(out, "key", a(profile), ChargeTimeReadings.key(profile));
        out.close(']');
    }

    // ---------------------------------------------------------------- FinishingCurve.from (review of #692 r2)

    /**
     * FinishingCurve.from over finish recordings ({mono, soc, watts, volts} per reading, wall = mono, no gaps marked, no
     * temperature), a COMPLETE stop: the index its finish starts at, or null. A valid finish first, then each of from's
     * rules broken once, then seeded random damage. The Swift port uses the same rules to validate a restored finish.
     */
    private static void finishFrom(ParityExport.Json out) throws Exception {
        Class<?> pointClass = Class.forName("com.jjricks.volt.ChargeSessionStore$Point");
        Class<?> sessionClass = Class.forName("com.jjricks.volt.ChargeSessionStore$Session");
        Class<?> finishingClass = Class.forName("com.jjricks.volt.ChargeSessionStore$FinishingCurve");
        Constructor<?> pointNew = pointClass.getDeclaredConstructor(long.class, long.class, double.class, double.class, double.class, double.class,
                Double.class, boolean.class, ChargeSessionStore.Estimate.class);
        pointNew.setAccessible(true);
        Constructor<?> sessionNew = sessionClass.getDeclaredConstructor();
        sessionNew.setAccessible(true);
        java.lang.reflect.Method from = finishingClass.getDeclaredMethod("from", sessionClass);
        from.setAccessible(true);
        List<double[][]> cases = new ArrayList<double[][]>();
        double[][] base = finishPoints(1_000_000, 20_000, 88);
        cases.add(base);
        cases.add(finishPoints(5_000_000_000L, 24_000, 89));
        cases.add(finishPoints(4_000_000_000_000_000L, 20_000, 88)); // large times, still exact as doubles (below 2^53)
        cases.add(finishPoints(-1_000_000, 20_000, 88));
        cases.add(finishPoints(1_000_000, 5_000, 88)); // too short a span
        cases.add(finishPoints(1_000_000, 20_000, 92)); // under ten levels
        cases.add(Arrays.copyOf(base, 60)); // too few readings, not at 100
        int[] at = {5, 20, 40, base.length - 1};
        for (int i : at) {
            cases.add(edit(base, i, 0, base[i - 1][0])); // a reading time that doesn't move on
            cases.add(edit(base, i, 0, base[i - 1][0] - 1)); // one that goes back
            cases.add(edit(base, i, 0, base[i - 1][0] + 25_000)); // the longest gap allowed
            cases.add(edit(base, i, 0, base[i - 1][0] + 25_001)); // just over it
            cases.add(edit(base, i, 1, base[i - 1][1] - 1)); // the level drops
            cases.add(edit(base, i, 1, base[i - 1][1] + 2)); // jumps two
            cases.add(edit(base, i, 1, base[i][1] + 0.5)); // not whole
            cases.add(edit(base, i, 1, Double.NaN));
            cases.add(edit(base, i, 2, 0.5)); // power under 1 W
            cases.add(edit(base, i, 2, Double.NaN));
        }
        Random random = new Random(69202);
        for (int n = 0; n < 40; n++) {
            double[][] c = finishPoints(random.nextInt(1_000_000_000), 15_000 + random.nextInt(10_000), 85 + random.nextInt(8));
            for (int k = 0, edits = random.nextInt(3); k < edits; k++) {
                int i = 1 + random.nextInt(c.length - 1);
                switch (random.nextInt(4)) {
                    case 0: c = edit(c, i, 0, c[i][0] + 20_000 - random.nextInt(60_000)); break;
                    case 1: c = edit(c, i, 1, c[i][1] + random.nextInt(3) - 1); break;
                    case 2: c = edit(c, i, 2, random.nextDouble() * 2); break;
                    default: c = Arrays.copyOfRange(c, 0, c.length - random.nextInt(20)); break;
                }
            }
            cases.add(c);
        }
        out.key("finishFrom").open('[');
        for (double[][] c : cases) {
            Object session = sessionNew.newInstance();
            Field stop = sessionClass.getDeclaredField("stop");
            stop.setAccessible(true);
            stop.set(session, ChargeSessionStore.Stop.COMPLETE);
            @SuppressWarnings("unchecked") List<Object> points = (List<Object>) field(session, "points");
            for (double[] p : c) {
                long mono = (long) p[0];
                points.add(pointNew.newInstance(mono, mono, p[1], p[3], p[2] / p[3], p[2], null, false, null));
            }
            Object finish = from.invoke(null, session);
            Integer start = null;
            if (finish != null) {
                @SuppressWarnings("unchecked") List<Object> kept = (List<Object>) field(finish, "points");
                start = c.length - kept.size();
            }
            out.open('{').key("points").open('[');
            for (int i = 0; i < c.length; i++) {
                long mono = (long) c[i][0];
                out.open('[').str(Long.toString(mono)).str(Double.toString(c[i][1])).str(Double.toString(c[i][2])).str(Double.toString(c[i][3])).close(']');
            }
            out.close(']').key("start");
            if (start == null) out.nul(); else out.num(start);
            out.close('}');
        }
        out.close(']');
    }

    /** A finish from level `from` to 100: four readings a level below 96%, nine above, `step` ms apart (times below 2^53, exact as doubles). */
    private static double[][] finishPoints(long start, long step, int from) {
        List<double[]> points = new ArrayList<double[]>();
        long mono = start;
        for (int bin = from - 1; bin < 100; bin++) {
            int samples = bin < 96 ? 4 : 9;
            for (int k = 0; k < samples; k++) {
                double watts = 110 * Math.exp(-Math.max(0, bin - 95 + k / (double) samples) / 2.2);
                points.add(new double[] {mono, bin, Math.round(watts * 100) / 100.0, 54 + 0.02 * (bin - 88) + 0.001 * k});
                mono += step;
            }
        }
        points.add(new double[] {mono, 100, 27.5, 54.3});
        return points.toArray(new double[0][]);
    }

    /** A copy with one value changed. */
    private static double[][] edit(double[][] points, int i, int column, double value) {
        double[][] copy = new double[points.length][];
        for (int k = 0; k < points.length; k++) copy[k] = points[k].clone();
        copy[i][column] = value;
        return copy;
    }

    // ---------------------------------------------------------------- the check across JDKs

    /**
     * Whether the committed charging file still matches this JDK's output where the bytes differ: token by token, every
     * string that is a number within 1e-9 relative of the committed one, everything else the same. Values that pass
     * through Math.log, exp or pow differ in the last bit between JDKs and platforms (the committed file is written on
     * one, CI runs another), as they may on Swift's side, which compares them the same way. Prints the first differences.
     */
    static boolean matches(String name, byte[] committed, byte[] wanted) {
        List<String> a = tokens(new String(committed, java.nio.charset.StandardCharsets.UTF_8));
        List<String> b = tokens(new String(wanted, java.nio.charset.StandardCharsets.UTF_8));
        int shown = 0, close = 0;
        boolean same = a.size() == b.size();
        if (!same) System.err.println(name + ": " + a.size() + " tokens committed, " + b.size() + " now");
        for (int i = 0; i < Math.min(a.size(), b.size()); i++) {
            String x = a.get(i), y = b.get(i);
            if (x.equals(y)) continue;
            Double dx = number(x), dy = number(y);
            // Equal text, or two finite values within 1e-9 relative; a non-finite value (NaN, an infinity) only matches itself.
            if (dx != null && dy != null && Double.isFinite(dx) && Double.isFinite(dy) && Math.abs(dx - dy) <= 1e-9 * Math.max(Math.abs(dx), Math.abs(dy))) { close++; continue; }
            same = false;
            if (shown++ < 10) System.err.println(name + ": token " + i + " committed " + x + ", now " + y);
            if (!a.equals(b) && a.size() != b.size()) break;
        }
        if (same) System.out.println(name + ": " + close + " numbers differ from this JDK's in the last bits only (within 1e-9)");
        return same;
    }

    private static Double number(String token) {
        if (token.length() < 3 || token.charAt(0) != '"') return null;
        try { return Double.valueOf(token.substring(1, token.length() - 1)); } catch (NumberFormatException not) { return null; }
    }

    /** JSON tokens: quoted strings whole (a frame line's numbers apart, at its commas), and every other run of characters. */
    private static List<String> tokens(String json) {
        List<String> out = new ArrayList<String>();
        int i = 0, n = json.length();
        while (i < n) {
            char c = json.charAt(i);
            if (c == '"') {
                int j = i + 1;
                while (json.charAt(j) != '"') j += json.charAt(j) == '\\' ? 2 : 1;
                String body = json.substring(i + 1, j);
                if (body.indexOf(',') >= 0 && body.matches("[-0-9.,E]*")) for (String part : body.split(",", -1)) out.add('"' + part + '"');
                else out.add(json.substring(i, j + 1));
                i = j + 1;
            } else if (Character.isWhitespace(c)) i++;
            else if ("[]{}:,".indexOf(c) >= 0) { out.add(String.valueOf(c)); i++; }
            else { int j = i; while (j < n && "[]{}:,\"".indexOf(json.charAt(j)) < 0 && !Character.isWhitespace(json.charAt(j))) j++; out.add(json.substring(i, j)); i = j; }
        }
        return out;
    }
}
