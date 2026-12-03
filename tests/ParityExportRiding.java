package com.jjricks.volt;

import java.lang.reflect.Constructor;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Random;
import java.util.TreeSet;

/**
 * The iPhone parity kit's golden cases for riding mode's logic (ios/Parity/riding-v1.json; ios/README.md, "Parity kit").
 *
 * - "values": scripted streams of readings on a scripted monotonic clock through a real RidingSession (a steady ride, a
 *   stop, a Bluetooth gap and reconnect, an unsigned current with inferred draw and regen, power on two interleaved
 *   commands with same-time corrections, readings older than the session, holes, a recording with counter changes). After
 *   every step, every value the session and its RidingValues expose, with staleness.
 * - "stopped": RidingFrames.StoppedGate over scripted speeds and clocks.
 * - "link": every path of RidingLink.lost, and Resume.of over saved states.
 * - "layouts": every frame's defaults and the catalog; parsing of valid, damaged, older- and newer-version saved forms;
 *   editor scripts with the bytes saved after each edit; RidingConfig's power scale both ways.
 *
 * Synthetic data only.
 */
final class ParityExportRiding {
    private ParityExportRiding() {}

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRiding.java")
                .key("covers").str("RidingValues, RidingSession, RidingSpeed, RegenInference.Live (through RidingValues), RidingLink, "
                        + "RidingFrames.StoppedGate, RidingLayout, RidingEditor, RidingConfig's power scale");
        values(out);
        stopped(out);
        link(out);
        layouts(out);
        out.close('}');
        return out.toString();
    }

    // ---------------------------------------------------------------- values

    private static Constructor<Telemetry.Metric> metricConstructor;
    static Telemetry.Metric metric(String key, Double value, int cmd, long updated) throws Exception {
        if (metricConstructor == null) {
            metricConstructor = Telemetry.Metric.class.getDeclaredConstructor(String.class, String.class, String.class, String.class, Double.class, int.class, long.class);
            metricConstructor.setAccessible(true);
        }
        return metricConstructor.newInstance("Ride", key, key, value == null ? null : String.valueOf(value), value, cmd, updated);
    }

    /** One step of a script: optional operations, then the metrics fed at `now`. */
    private static final class Step {
        final long now;
        final List<Object[]> ops = new ArrayList<>();
        final List<Object[]> metrics = new ArrayList<>();
        Step(long now) { this.now = now; }
        Step m(String key, Double value, int cmd, long updated) { metrics.add(new Object[]{key, value, cmd, updated}); return this; }
        Step op(Object... op) { ops.add(op); return this; }
    }

    private static final class Script {
        final String name;
        final long open;
        final double whPerKm;
        final List<Step> steps = new ArrayList<>();
        Script(String name, long open, double whPerKm) { this.name = name; this.open = open; this.whPerKm = whPerKm; }
        Step at(long now) { Step s = new Step(now); steps.add(s); return s; }
    }

    private static final int RIDE = 0x92, WHOLE = 0x91, BATTERY = 0x72, SIGNS = 0x79;

    private static List<Script> scripts() {
        List<Script> all = new ArrayList<>();
        Random random = new Random(23);
        // A steady ride: tenths speed every second, signed power, battery every 2 s, a trip counter, a recording part-way.
        Script steady = new Script("steady", 5_000, 18);
        for (int i = 0; i < 150; i++) {
            long t = 5_000 + i * 1000L;
            Step s = steady.at(t + 120);
            double kmh = Math.round((18 + 6 * Math.sin(i / 9.0) + random.nextInt(10) / 10.0) * 10) / 10.0;
            s.m("speed_kmh", kmh, RIDE, t).m("trip_km", 1.2 + i * 0.005, RIDE, t).m("odometer_km", 812.4 + i * 0.005, RIDE, t);
            s.m("current_sign_state", 0.0, SIGNS, t).m("power_w", i % 17 == 0 ? -180.0 - i : 300 + random.nextInt(500) * 1.0, BATTERY, t);
            if (i % 2 == 0) s.m("battery_percent", 64 - i / 10.0, BATTERY, t).m("voltage_v", 50.4 - i * 0.01, BATTERY, t);
            if (i % 5 == 0) s.m("temperature_c", 28.0 + i / 50, BATTERY, t).m("driving_mode", 2.0, RIDE, t).m("remaining_range_km", 31.0 - i / 20, RIDE, t);
            if (i == 40) s.op("recStart", t).op("recKm", 0.0);
            if (i > 40) s.op("recKm", (i - 40) * 0.0051);
            if (i == 120) s.op("recStart", (Object) null).op("recKm", (Object) null);
        }
        all.add(steady);
        // A stop: slowing to 0, standing 40 s (speed still pushed), moving again.
        Script stop = new Script("stop", 1_000, 0);
        for (int i = 0; i < 110; i++) {
            long t = 1_000 + i * 1000L;
            double kmh = i < 20 ? 20 - i : i < 60 ? 0 : Math.min(25, (i - 60) * 1.5);
            Step s = stop.at(t + 300);
            s.m("speed_kmh", kmh, RIDE, t).m("current_sign_state", 1.0, SIGNS, t).m("power_w", kmh == 0 ? 6.0 : kmh < 10 && i < 20 ? -250.0 : 420.0, BATTERY, t);
            if (i % 3 == 0) s.m("battery_percent", 31.0 - i / 20.0, BATTERY, t).m("trip_km", 4.0 + Math.max(0, i - 60) * 0.006, WHOLE, t);
        }
        all.add(stop);
        // A Bluetooth gap: readings stop for 25 s (the clock goes on), then a new connection whose readings resume.
        Script gap = new Script("gap", 0, 20);
        for (int i = 0; i < 100; i++) {
            long t = i * 1000L;
            Step s = gap.at(t + 50);
            if (i >= 40 && i < 65) continue;
            if (i == 65) s.op("link", 2, t - 400).op("reset");
            if (i == 0) s.op("link", 1, 0L);
            s.m("speed_kmh", 15.0 + (i % 7), RIDE, t).m("trip_km", 0.5 + i * 0.004, RIDE, t).m("current_sign_state", 0.0, SIGNS, t)
                    .m("power_w", 350.0 + (i % 11) * 20, BATTERY, t).m("battery_percent", 80.0 - i / 30.0, BATTERY, t);
        }
        all.add(gap);
        // An unsigned current (sign state 254): strong readings inferred as draw, slowing with a voltage rise as regen.
        Script unsigned = new Script("unsigned", 2_000, 22);
        double volts = 52.0;
        for (int i = 0; i < 120; i++) {
            long t = 2_000 + i * 1000L;
            int phase = i % 30;
            double kmh = phase < 15 ? 10 + phase * 1.5 : 32.5 - (phase - 15) * 2.0;
            double watts = phase < 10 ? 1500 + phase * 30 : phase < 15 ? 600 : phase < 28 ? 220 + phase * 3 : 0.5;
            volts = phase < 15 ? 51.2 - phase * 0.02 : phase < 28 ? 52.6 + (phase - 15) * 0.01 : 52.0;
            Step s = unsigned.at(t + 200);
            s.m("current_sign_state", 254.0, SIGNS, t).m("speed_kmh", kmh, RIDE, t).m("voltage_v", volts, BATTERY, t).m("power_w", watts, BATTERY, t);
            if (i % 4 == 0) s.m("battery_percent", 70.0 - i / 25.0, BATTERY, t);
        }
        all.add(unsigned);
        // Power on two interleaved commands: 0x72 and 0x91 alternate; some readings come again at the same time re-signed.
        Script two = new Script("two-commands", 500, 15);
        for (int i = 0; i < 80; i++) {
            long t = 500 + i * 500L;
            Step s = two.at(t + 100);
            int cmd = i % 2 == 0 ? BATTERY : WHOLE;
            double watts = i % 9 == 0 ? -300 : 250 + i * 3;
            if (i == 10) s.m("current_sign_state", 254.0, SIGNS, t);
            if (i == 14) s.m("current_sign_state", 0.0, SIGNS, t);
            s.m("power_w", watts, cmd, t).m("speed_kmh", 12.0 + (i % 5), WHOLE, t);
            if (i % 6 == 3) { Step again = two.at(t + 300); again.m("power_w", -watts, cmd, t).m("current_sign_state", 1.0, SIGNS, t); }
            if (i % 10 == 0) s.m("battery_percent", 14.0 + i / 40.0, BATTERY, t);
        }
        all.add(two);
        // Readings older than the session, holes (no number, no time) and out-of-order samples.
        Script old = new Script("old-and-holes", 60_000, 0);
        old.at(60_000).m("speed_kmh", 12.0, RIDE, 40_000).m("trip_km", 9.0, RIDE, 40_000).m("battery_percent", 50.0, BATTERY, 30_000)
                .m("power_w", 400.0, BATTERY, 40_000).m("voltage_v", null, BATTERY, 59_000).m("odometer_km", 100.0, RIDE, -1);
        for (int i = 1; i < 60; i++) {
            long t = 60_000 + i * 1000L;
            Step s = old.at(t + 10);
            if (i % 13 == 0) { s.m("speed_kmh", 3.0, RIDE, t - 5000); continue; }
            if (i % 7 == 0) s.m("speed_kmh", null, RIDE, t);
            else s.m("speed_kmh", 8.0 + i % 4, i % 3 == 0 ? WHOLE : RIDE, t);
            if (i > 10) s.m("trip_km", 9.0 + (i - 10) * 0.003, i % 3 == 0 ? WHOLE : RIDE, t);
            if (i % 11 == 0) s.m("trip_km", 2.0, RIDE, t + 1);
            if (i > 20) s.m("current_sign_state", 0.0, SIGNS, t).m("power_w", 200.0 + i, BATTERY, t);
            if (i == 30) s.op("nominal", 1000L, 5000L);
        }
        all.add(old);
        // A recording that starts before the session's trip counter changes precision (0x91 whole km then 0x92 tenths).
        Script precision = new Script("precision", 0, 16);
        for (int i = 0; i < 90; i++) {
            long t = i * 1000L;
            Step s = precision.at(t + 20);
            boolean tenths = i >= 30;
            double trip = tenths ? 3.4 + (i - 30) * 0.006 : Math.floor(2.6 + i * 0.03);
            s.m("speed_kmh", 21.0, tenths ? RIDE : WHOLE, t).m("trip_km", trip, tenths ? RIDE : WHOLE, t);
            if (i == 60) s.m("trip_km", 0.0, RIDE, t + 1);
            if (i == 70) s.op("recStart", t).op("recKm", 0.5);
            if (i > 70) s.op("recKm", 0.5 + (i - 70) * 0.006);
        }
        all.add(precision);
        return all;
    }

    private static void values(ParityExport.Json out) throws Exception {
        out.key("values").open('[');
        List<String> keys = new ArrayList<>(new TreeSet<>(RidingValues.KEYS));
        for (Script script : scripts()) {
            RidingSession session = new RidingSession("p-riding", new RidingValues.PowerScale(1250, 500), script.open);
            if (script.whPerKm > 0) session.setPrior(LiveRangeEstimator.Prior.synthetic(script.whPerKm, 700, 10));
            out.open('{').key("name").str(script.name).key("open").num(script.open).key("whPerKm").dbl(script.whPerKm).key("steps").open('[');
            int index = 0;
            for (Step step : script.steps) {
                out.open('{').key("now").num(step.now).key("ops").open('[');
                for (Object[] op : step.ops) {
                    out.open('[').str((String) op[0]);
                    String kind = (String) op[0];
                    switch (kind) {
                        case "recStart": if (op[1] == null) { out.nul(); session.values.setRecordingStart(null); } else { out.num((Long) op[1]); session.values.setRecordingStart((Long) op[1]); } break;
                        case "recKm": if (op[1] == null) { out.nul(); session.setRecordingKm(null); } else { out.dbl((Double) op[1]); session.setRecordingKm((Double) op[1]); } break;
                        case "link": out.num((Integer) op[1]).num((Long) op[2]); session.values.setLinkGeneration((Integer) op[1], (Long) op[2]); break;
                        case "reset": session.speed().connectionReset(); break;
                        case "nominal": out.num((Long) op[1]).num((Long) op[2]); session.values.setNominalIntervals((Long) op[1], (Long) op[2]); break;
                        default: throw new IllegalStateException(kind);
                    }
                    out.close(']');
                }
                out.close(']').key("metrics").open('[');
                List<Telemetry.Metric> metrics = new ArrayList<>();
                for (Object[] m : step.metrics) {
                    out.open('[').str((String) m[0]);
                    if (m[1] == null) out.nul(); else out.dbl((Double) m[1]);
                    out.num((Integer) m[2]).num((Long) m[3]).close(']');
                    metrics.add(metric((String) m[0], (Double) m[1], (Integer) m[2], (Long) m[3]));
                }
                out.close(']');
                // Riding mode's own sample feed: Telemetry hands every new speed reading to the collector too.
                for (Telemetry.Metric m : metrics)
                    if (m.key.equals(RidingValues.SPEED_KEY) && m.numericValue != null && m.updatedMs >= 0) session.speed().accept(m.numericValue, m.updatedMs);
                session.feed(metrics, step.now, false, "km", true);
                out.key("expect").open('{');
                expect(out, session, step.now, keys, index % 10 == 9 || index == script.steps.size() - 1);
                out.close('}').close('}');
                index++;
            }
            out.close(']');
            RidingSession.Resume resume = session.resume();
            out.key("resumeDistance").open('[');
            for (double d : resume.distance()) out.dbl(d);
            out.close(']').key("resumeSpeed").open('[');
            for (double d : resume.speed()) out.dbl(d);
            out.close(']').close('}');
        }
        out.close(']');
    }

    private static void opt(ParityExport.Json out, Double value) { if (value == null) out.nul(); else out.dbl(value); }

    private static void expect(ParityExport.Json out, RidingSession session, long now, List<String> keys, boolean traces) {
        RidingValues v = session.values;
        out.key("readings").open('[');
        for (String key : keys) {
            RidingValues.Reading r = v.reading(key, now);
            if (r == null) { out.nul(); continue; }
            out.open('[').dbl(r.value).num(r.updatedMs).num(r.intervalMs).num(r.ageMs).num(r.sourceCmd).bool(r.stale).close(']');
        }
        out.close(']');
        RidingValues.Speed speed = v.speed(now);
        out.key("speed").open('['); opt(out, speed.kmh); opt(out, speed.lastKmh); out.bool(speed.tenths).bool(speed.stale).close(']');
        RidingValues.Power power = v.power(now);
        out.key("power").open('['); opt(out, power.watts); opt(out, power.countedWatts);
        out.str(power.direction.name()).dbl(power.peakDrawW).dbl(power.peakRegenW).dbl(power.peakInferredRegenW).close(']');
        RidingValues.Efficiency e = v.efficiency(now);
        out.key("efficiency").open('['); opt(out, e.whPerKm); out.dbl(e.coverage).bool(e.directionConfirmed).bool(e.directionKnownOrInferred).close(']');
        RidingValues.Band band = v.batteryBand(now);
        out.key("band"); if (band == null) out.nul(); else out.str(band.name());
        out.key("energy").open('[').dbl(v.rideEnergyWh()).dbl(v.unconfirmedEnergyWh()).dbl(v.inferredDrawWh()).close(']');
        out.key("threshold").dbl(v.inferredDrawThresholdW()).key("direction").str(v.direction().name()).key("signState").str(v.signState().name());
        out.key("scale").open('[').dbl(v.scale().drawW).dbl(v.scale().regenW).bool(v.takeScaleChanged()).close(']');
        out.key("intervals").open('[').num(v.intervalMs(RidingValues.SPEED_KEY)).num(v.intervalMs(RidingValues.POWER_KEY)).num(v.intervalMs(RidingValues.BATTERY_KEY)).close(']');
        RidingSession.Trip trip = session.trip();
        out.key("trip").open('['); opt(out, trip.km); out.bool(trip.fromRecording).close(']');
        out.key("max"); opt(out, session.maxKmh());
        out.key("avg"); opt(out, session.averageKmh());
        out.key("rideTime").num(session.rideTimeMs(now));
        Long rec = v.recordingTimeMs(now);
        out.key("recTime"); if (rec == null) out.nul(); else out.num(rec);
        out.key("lastReading").num(session.lastReadingMs(now));
        RangeReadout.Value range = session.range();
        out.key("range").open('[').str(range.state.name()); opt(out, range.primary);
        out.num(range.decimals).bool(range.approx).bool(range.amber).bool(range.held).bool(range.stale).bool(range.settling).close(']');
        RidingValues.Range scooter = v.range(RidingLayout.RANGE_SCOOTER, now);
        out.key("scooterRange").open('['); opt(out, scooter.km); out.dbl(scooter.confidence).str(scooter.source).close(']');
        out.key("bandDrop").bool(session.takeBandDrop());
        if (traces) {
            out.key("speedTrace"); trace(out, v.speedTrace(now, 60_000));
            out.key("powerTrace"); trace(out, v.powerTrace(now, 60_000));
        }
    }

    private static void trace(ParityExport.Json out, List<RidingValues.TracePoint> points) {
        out.open('[');
        for (RidingValues.TracePoint p : points)
            out.open('[').num(p.t).dbl(p.value).bool(p.gapBefore).bool(p.directionUnknown).bool(p.directionUnconfirmed).close(']');
        out.close(']');
    }

    // ---------------------------------------------------------------- the stopped gate

    private static void stopped(ParityExport.Json out) {
        out.key("stopped").open('[');
        Random random = new Random(7);
        for (int run = 0; run < 12; run++) {
            RidingFrames.StoppedGate gate = new RidingFrames.StoppedGate();
            out.open('[');
            long now = 1000;
            for (int i = 0; i < 60; i++) {
                now += run == 3 && i == 30 ? -500 : 200 + random.nextInt(900);
                boolean connected = !(run % 4 == 1 && i >= 20 && i < 26);
                boolean stationary = random.nextInt(3) == 0;
                Double kmh = random.nextInt(6) == 0 ? null : random.nextInt(4) == 0 ? 1.609344 : random.nextInt(3) == 0 ? 0.4 : 1.0 + random.nextInt(30);
                boolean shown = gate.update(now, connected, stationary, kmh);
                out.open('[').num(now).bool(connected).bool(stationary); opt(out, kmh);
                out.bool(shown).num(gate.hideAtMs()).close(']');
            }
            out.close(']');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- RidingLink and Resume

    private static void link(ParityExport.Json out) {
        out.key("link").open('[');
        // Each case: a log script before the leave, the leave time, a script after, and the return's time and recording.
        boolean[][] scripts = {{}, {true}, {true, false}, {true, true}, {false}, {true, false, true}};
        boolean[][] pauses = {{}, {false}, {false, true}, {false, false}, {true}, {false, true, false}};
        for (int before = 0; before < scripts.length; before++)
            for (int after = 0; after < scripts.length; after++)
                for (long away : new long[]{-5, 0, 119_999, 120_000, 500_000})
                    for (int variant = 0; variant < 4; variant++) {
                        boolean linkSeen = variant != 1, recording = variant == 2, otherProcess = variant == 3;
                        RidingLink.Log log = new RidingLink.Log(41);
                        out.open('{').key("before").open('[');
                        for (int i = 0; i < scripts[before].length; i++) { log.observe(scripts[before][i], pauses[before][i]); out.open('[').bool(scripts[before][i]).bool(pauses[before][i]).close(']'); }
                        out.close(']');
                        RidingLink.Leave leave = new RidingLink.Leave(log.now(), 10_000);
                        if (otherProcess) log = new RidingLink.Log(42);
                        out.key("after").open('[');
                        for (int i = 0; i < scripts[after].length; i++) { log.observe(scripts[after][i], pauses[after][i]); out.open('[').bool(scripts[after][i]).bool(pauses[after][i]).close(']'); }
                        out.close(']');
                        RidingLink.Now now = log.now();
                        out.key("otherProcess").bool(otherProcess).key("linkSeen").bool(linkSeen).key("recording").bool(recording).key("away").num(away);
                        out.key("leave").open('[');
                        for (long value : leave.state()) out.num(value);
                        out.close(']');
                        out.key("expect").open('[').bool(RidingLink.lost(linkSeen, leave, now, recording, 10_000 + away)).bool(now.connected()).bool(now.paused()).close(']');
                        out.close('}');
                    }
        out.close(']');
        // Resume.of over saved states.
        out.key("resume").open('[');
        Object[][] states = {
            {"p", 10L, new double[]{0.5, 1, 2, 0, 1, 2, 0}, new long[]{41, 0, 0, 0, 5}},
            {"p", -1L, new double[]{0.5, 1, 2, 0, 1, 2, 0}, null},
            {"p", 10L, new double[]{0.5, 1, 2, 0, 1, 2}, null},
            {"p", 10L, new double[]{Double.NaN, 1, 2, 0, 1, 2, 0}, null},
            {"p", 10L, new double[]{-0.1, 1, 2, 0, 1, 2, 0}, null},
            {"p", 10L, new double[]{0.5, 1, 2, 0, 1, 2, 0}, new long[]{41, 0, 0, 3, 5}},
            {"p", 10L, new double[]{0.5, 1, 2, 0, 1, 2, 0}, new long[]{41, -1, 0, 0, 5}},
            {"p", 10L, new double[]{0.5, 1, 2, 0, 1, 2, 0}, new long[]{41, 0, 0, 0}},
            {null, 10L, new double[]{0.5, 1, 2, 0, 1, 2, 0}, null},
            {"p", 10L, null, null},
            {"p", 10L, new double[]{Double.POSITIVE_INFINITY, 1, 2, 0, 1, 2, 0}, null},
        };
        for (Object[] s : states) {
            double[] distance = (double[]) s[2];
            long[] leave = (long[]) s[3];
            out.open('{').key("profile"); if (s[0] == null) out.nul(); else out.str((String) s[0]);
            out.key("opened").num((Long) s[1]).key("distance");
            if (distance == null) out.nul(); else { out.open('['); for (double d : distance) out.dbl(d); out.close(']'); }
            out.key("leaveState");
            if (leave == null) out.nul(); else { out.open('['); for (long l : leave) out.num(l); out.close(']'); }
            out.key("expect").bool(RidingSession.Resume.of((String) s[0], (Long) s[1], distance, null, -1, true, leave) != null).close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- layouts

    private static void layouts(ParityExport.Json out) {
        out.key("catalog").open('[');
        for (RidingLayout.Content c : RidingLayout.CATALOG) {
            out.open('{').key("id").str(c.id).key("accepts").open('[');
            for (RidingLayout.Kind k : RidingLayout.Kind.values()) if (c.accepts.contains(k)) out.str(k.name());
            out.close(']').key("icon"); String icon = RidingLayout.icon(c.id); if (icon == null) out.nul(); else out.str(icon);
            out.key("namesItself").bool(RidingLayout.chipNamesItself(c.id)).key("usualRoom").bool(RidingLayout.chipHasUsualRoom(c.id)).close('}');
        }
        out.close(']');
        out.key("choices").open('{');
        for (RidingLayout.Kind k : RidingLayout.Kind.values()) { out.key(k.name()).open('['); for (String id : RidingLayout.choices(k)) out.str(id); out.close(']'); }
        out.close('}');
        out.key("frames").open('[');
        for (String id : RidingLayout.FRAMES) {
            RidingLayout.Frame f = RidingLayout.frameDef(id);
            out.open('{').key("id").str(id).key("spots").open('[');
            for (RidingLayout.Spot s : f.spots) {
                out.open('{').key("id").str(s.id).key("kind").str(s.kind.name()).key("fallback").str(s.fallback).key("options").open('[');
                for (String o : RidingEditor.options(s)) out.str(o);
                out.close(']').key("number").num(RidingEditor.number(id, s)).close('}');
            }
            out.close(']').key("switches").open('[');
            for (java.util.Map.Entry<String, Boolean> e : f.switches.entrySet()) out.open('[').str(e.getKey()).bool(e.getValue()).close(']');
            out.close(']').key("editorSwitches").open('[');
            for (String s : RidingEditor.switches(id)) out.str(s);
            out.close(']').key("besideChips").open('[');
            for (RidingLayout.Spot s : RidingEditor.besideChips(id)) out.str(s.id);
            out.close(']').close('}');
        }
        out.close(']');
        String[] saved = {
            null, "", "{}", "not json", "[1,2]", "{\"v\":1}", "{\"v\":1,\"frame\":\"halo\"}", "{\"v\":1,\"frame\":\"unknown\"}",
            "{\"v\":2,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"tile_1\":\"power\"}}}}",
            "{\"v\":0,\"frame\":\"trace\",\"frames\":{\"trace\":{\"spots\":{\"tile_1\":\"power\"}}}}",
            "{\"frame\":\"trace\",\"frames\":{\"trace\":{\"spots\":{\"tile_1\":\"voltage\",\"chip_3\":\"clock\"}}}}",
            "{\"v\":1,\"frame\":\"focus\",\"frames\":{\"focus\":{\"spots\":{\"top\":\"record\",\"chip_1\":\"average_speed\",\"chip_2\":\"none\",\"tile_1\":\"none\",\"big\":\"ring_speed\",\"highlight\":\"gps_accuracy\",\"tile_2\":\"gps_accuracy\",\"tile_9\":\"power\"},\"switches\":{\"power_bar\":false,\"chips\":false,\"tenths\":\"no\"}}}}",
            "{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"ring\":\"battery\",\"chip_1\":\"future_reading\",\"strip_1\":\"max_speed\"},\"switches\":{\"chips\":false}},\"focus\":{\"switches\":{\"tenths\":false}},\"mystery\":{\"spots\":{\"big\":\"power\"}}}}",
            "{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"ring\":\"battery\"}},\"halo\":{\"spots\":{\"ring\":\"power\"}}}}",
            "{\"v\":1,\"frames\":{\"trace\":{\"spots\":{\"trace\":\"trace_power\",\"chip_1\":\"speed\",\"chip_2\":\"efficiency\"}}},\"extra\":[1,{\"a\":[2]}]}",
            "{\"v\":1,\"frames\":{\"trace\":{\"spots\":{\"trace\":{\"deep\":{\"deeper\":{\"deepest\":1}}}}}}}",
            "{\"v\":1.5,\"frame\":\"halo\"}", "{\"v\":\"1\",\"frame\":\"halo\"}", "{\"v\":1,\"frame\":\"halo\"} trailing",
            "{\"v\":1,\"frame\":\"focus\",\"frames\":{\"focus\":{\"spots\":{\"tile_1\":\"power\",\"tile_1x\":\"\\u00e9\"},\"switches\":{\"power_bar\":true}}}}",
        };
        out.key("parse").open('[');
        for (String json : saved) {
            RidingLayout layout = RidingLayout.parse(json);
            out.open('{').key("json"); if (json == null) out.nul(); else out.str(json);
            out.key("expect").open('{');
            describe(out, layout);
            out.close('}').close('}');
        }
        out.close(']');
        // Editor scripts: each op, its answer, and the state after it.
        Object[][][] scripts = {
            {{"show", "halo"}, {"choose", "ring", "battery"}, {"choose", "ring", "speed"}, {"set", "chips", false}, {"choose", "top", "status"},
             {"set", "tenths", false}, {"set", "nonsense", true}, {"reset"}, {"choose", "chip_1", "none"}, {"choose", "chip_1", "drive_mode"}},
            {{"choose", "chip_1", "clock"}, {"choose", "chip_2", "speed"}, {"choose", "tile_1", "none"}, {"choose", "tile_1", "gps_accuracy"},
             {"show", "trace"}, {"choose", "trace", "trace_power"}, {"show", "mystery"}, {"show", "focus"}, {"set", "power_bar", false},
             {"choose", "highlight", "range_at_pace"}, {"choose", "highlight", "range_volt"}, {"reset"}},
            {{"show", "trace"}, {"choose", "chip_3", "average_speed"}, {"set", "chips", false}, {"choose", "chip_3", "max_speed"}, {"set", "chips", true},
             {"choose", "tile_2", "odometer"}, {"choose", "tile_2", "battery"}, {"set", "power_bar", true}, {"set", "power_bar", false}, {"show", "halo"}},
        };
        out.key("editor").open('[');
        String[] starts = {null, "{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"tile_1\":\"power\"}}}}", "{\"v\":1,\"frame\":\"trace\"}"};
        for (int k = 0; k < scripts.length; k++) {
            RidingEditor editor = new RidingEditor(RidingLayout.parse(starts[k]));
            out.open('{').key("start"); if (starts[k] == null) out.nul(); else out.str(starts[k]);
            out.key("ops").open('[');
            for (Object[] op : scripts[k]) {
                boolean answer;
                out.open('{').key("op").open('[');
                for (Object part : op) { if (part instanceof Boolean) out.bool((Boolean) part); else out.str((String) part); }
                out.close(']');
                switch ((String) op[0]) {
                    case "show": answer = editor.showFrame((String) op[1]); break;
                    case "choose": answer = editor.choose((String) op[1], (String) op[2]); break;
                    case "set": answer = editor.set((String) op[1], (Boolean) op[2]); break;
                    case "reset": editor.reset(); answer = true; break;
                    default: throw new IllegalStateException();
                }
                out.key("expect").open('{').key("answer").bool(answer).key("changed").bool(editor.changed()).key("canReset").bool(editor.canReset())
                        .key("spots").open('[');
                for (RidingLayout.Spot s : editor.spots(editor.frame())) out.str(s.id);
                out.close(']');
                describe(out, editor.working());
                out.close('}').close('}');
            }
            out.close(']').close('}');
        }
        out.close(']');
        // RidingConfig's power scale: what Android saves, and what it reads back from saved text.
        out.key("scaleSave").open('[');
        double[][] scales = {{1000, 500}, {1250, 750}, {1237.4, 512.5}, {9999, 9999}, {-5, Double.NaN}, {2000.5, 1000.49999}, {6000, 3000}};
        for (double[] s : scales) {
            RidingValues.PowerScale scale = new RidingValues.PowerScale(s[0], s[1]);
            out.open('[').dbl(s[0]).dbl(s[1]).str("{\"draw\":" + Math.round(scale.drawW) + ",\"regen\":" + Math.round(scale.regenW) + "}").close(']');
        }
        out.close(']');
        out.key("scaleRead").open('[');
        String[] texts = {null, "{\"draw\":1500,\"regen\":750}", "{\"draw\":1500.5}", "{}", "garbage", "{\"draw\":\"1500\",\"regen\":null}",
                "{\"draw\":99999,\"regen\":-1}", "{\"a\":{\"b\":{\"c\":1}}}", "{\"draw\":1e3,\"regen\":2.5e2}"};
        for (String text : texts) {
            RidingValues.PowerScale scale = scaleFrom(text);
            out.open('['); if (text == null) out.nul(); else out.str(text);
            out.dbl(scale.drawW).dbl(scale.regenW).close(']');
        }
        out.close(']');
    }

    /** RidingConfig.powerScale's reading, without SharedPreferences. */
    static RidingValues.PowerScale scaleFrom(String saved) {
        if (saved == null) return new RidingValues.PowerScale();
        try {
            java.util.Map<String, Object> o = BackupJson.object(BackupJson.parse(saved, 2));
            Object draw = o.get("draw"), regen = o.get("regen");
            return new RidingValues.PowerScale(draw instanceof Number ? ((Number) draw).doubleValue() : RidingValues.PowerScale.DRAW_START_W,
                    regen instanceof Number ? ((Number) regen).doubleValue() : RidingValues.PowerScale.REGEN_START_W);
        } catch (java.io.IOException | RuntimeException unreadable) {
            return new RidingValues.PowerScale();
        }
    }

    private static void describe(ParityExport.Json out, RidingLayout layout) {
        out.key("json").str(layout.toJson()).key("frame").str(layout.frame()).key("contents").open('[');
        for (String id : RidingLayout.FRAMES) for (RidingLayout.Spot s : RidingLayout.frameDef(id).spots) out.str(layout.content(id, s.id));
        out.close(']').key("switches").open('[');
        for (String id : RidingLayout.FRAMES) for (String s : RidingEditor.SWITCHES) out.bool(layout.on(id, s));
        out.close(']').key("defaults").open('[');
        for (String id : RidingLayout.FRAMES) out.bool(layout.isDefault(id));
        out.close(']');
    }
}
