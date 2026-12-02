package com.jjricks.volt;

import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TimeZone;
import java.util.TreeMap;
import java.util.function.Consumer;

/**
 * The iPhone parity kit's golden cases for scheduled charging (ios/Parity/charge-schedule-v1.json; ios/README.md,
 * "Parity kit"): ChargeScheduleController driven by scripts against a scripted scooter (the same Rig as
 * tests/ChargeScheduleControllerTest.java), and for each step the saved records, everything the driver was asked to
 * send, each completion's answer, the confirmed starts heard, the journal, test results and, where a step asks, the View
 * or another answer. Swift replays every script (ChargeScheduleParityTests) and must match every step, byte for byte in
 * the saved records. Also: plan() and nextOccurrence() over zones with daylight-saving gaps and repeats, half-hour
 * offsets, the southern hemisphere, midnight and a year's end; the saved record's decoding (every version, damaged and
 * too-new records); the enums saved by ordinal. All dates are in the past and zones are named by their tz names.
 */
final class ParityExportChargeSchedule {
    private ParityExportChargeSchedule() {}

    static long time(String iso) { return Instant.parse(iso).toEpochMilli(); }

    /** The scripted scooter: answers when a step says so, records what it was asked to send. */
    static final class Rig implements ChargeScheduleController.Store, ChargeScheduleController.Driver, ChargeScheduleController.Journal {
        final Map<String, String> saved = new HashMap<String, String>();
        final ChargeScheduleController.Context c = new ChargeScheduleController.Context();
        ChargeScheduleController controller = new ChargeScheduleController(this, this);
        Consumer<Boolean> callback;
        Runnable sent;
        final List<String> writes = new ArrayList<String>(), journal = new ArrayList<String>(), tests = new ArrayList<String>();
        final List<String> results = new ArrayList<String>();
        final List<Long> heard = new ArrayList<Long>();
        public String read(String key) { return saved.get(key); }
        public void write(String key, String value) { saved.put(key, value); }
        public ChargeScheduleController.Context context() { return c; }
        private void pending(String write, Consumer<Boolean> result) { if (callback != null) writes.add("OVERLAP"); writes.add(write); callback = result; }
        public void clock(Consumer<Boolean> result) { pending("clock", result); }
        public void time(long wall, int offset, Consumer<Boolean> result) { pending("time " + wall + " " + offset, result); }
        @Override public void time(long wall, int offset, Runnable sent, Consumer<Boolean> result) { this.sent = sent; time(wall, offset, result); }
        public void enabled(boolean enabled, Consumer<Boolean> result) { pending(enabled ? "on" : "off", result); }
        public void saved(String scope, ChargeScheduleController.Diagnostics d) { journal.add("saved " + scope + " " + diagnostics(d)); }
        public void operation(String scope, ChargeScheduleController.Op op, ChargeScheduleController.Result result, ChargeScheduleController.Interruption why,
                long durationMs, long testWallMs, ChargeScheduleTest.Outcome testOutcome) {
            journal.add("op " + scope + " " + op + " " + result + " " + why + " " + durationMs + " " + testWallMs + " " + testOutcome);
        }
    }

    static String diagnostics(ChargeScheduleController.Diagnostics d) {
        if (d == null) return "null";
        Object[] v = {d.mode, d.outcomeMode, d.alert, d.armedWallMs, d.startWallMs, d.deadlineWallMs, d.wireStart, d.outcomeWallMs, d.outcomeStartWallMs,
                d.clockOffsetSeconds, d.armedSoc, d.target, d.outcomeArmedSoc, d.outcomeSoc, d.outcomeEnabled, d.readEnabled, d.outcomeWireStart,
                d.readWireStart, d.readWallMs, d.outcome, d.testOutcome, d.testWallMs, d.testStartWallMs, d.testOffsetSeconds, d.testScheduleOff,
                d.testPaused, d.started, d.generation};
        StringBuilder out = new StringBuilder();
        for (Object o : v) { if (out.length() > 0) out.append(','); out.append(String.valueOf(o)); }
        return out.toString();
    }

    static List<String> view(ChargeScheduleController.View v) {
        ChargeScheduleController.Missed m = v.missed;
        return Arrays.asList(String.valueOf(v.manualEnabled), String.valueOf(v.doneByEnabled), String.valueOf(v.busy), String.valueOf(v.chargerConnected),
                String.valueOf(v.busySinceMs), String.valueOf(v.busyManualTarget),
                m == null ? "null" : m.doneBy + "," + m.test + "," + m.shown + "," + m.startWallMs + "," + m.soc + "," + m.armedSoc,
                String.valueOf(v.doneByMinuteOfDay), String.valueOf(v.startWallMs), String.valueOf(v.manualStartWallMs), String.valueOf(v.doneByWallMs),
                String.valueOf(v.manualBlockedReason), String.valueOf(v.manualTimeBlockedReason), String.valueOf(v.doneByBlockedReason),
                String.valueOf(v.timeBlockedReason), String.valueOf(v.testBlockedReason), v.status, String.valueOf(v.testPhase),
                String.valueOf(v.testStartWallMs), String.valueOf(v.lastTest), String.valueOf(v.lastTestOffsetSeconds));
    }

    static String testResult(ChargeScheduleController.TestResult r) {
        return r.outcome + "," + r.startWallMs + "," + r.offsetSeconds + "," + r.paused + "," + r.scheduleOff + "," + r.failure + "," + r.cleanup;
    }

    private static Integer integer(String v) { return v.equals("null") ? null : Integer.valueOf(v); }
    private static Long longer(String v) { return v.equals("null") ? null : Long.valueOf(v); }
    private static Double decimal(String v) { return v.equals("null") ? null : Double.valueOf(v); }
    private static String text(String v) { return v.equals("null") ? null : v; }

    private static void set(ChargeScheduleController.Context c, String key, String v) {
        switch (key) {
            case "scope": c.scope = v; break;
            case "ready": c.ready = Boolean.parseBoolean(v); break;
            case "linked": c.linked = Boolean.parseBoolean(v); break;
            case "settingsLive": c.settingsLive = Boolean.parseBoolean(v); break;
            case "wholeHours": c.wholeHours = Boolean.parseBoolean(v); break;
            case "statusStale": c.statusStale = Boolean.parseBoolean(v); break;
            case "generation": c.generation = Integer.parseInt(v); break;
            case "now": c.now = Long.parseLong(v); break;
            case "mono": c.mono = Long.parseLong(v); break;
            case "sampleMs": c.sampleMs = Long.parseLong(v); break;
            case "charging": c.charging = integer(v); break;
            case "enabled": c.enabled = integer(v); break;
            case "wireStart": c.wireStart = longer(v); break;
            case "soc": c.soc = decimal(v); break;
            case "target": c.target = decimal(v); break;
            case "estimateMinutes": c.estimateMinutes = decimal(v); break;
            case "timeReason": c.timeReason = text(v); break;
            case "toggleReason": c.toggleReason = text(v); break;
            case "estimateUnavailableReason": c.estimateUnavailableReason = text(v); break;
            case "zone": c.zone = TimeZone.getTimeZone(v); break;
            default: throw new IllegalArgumentException("Unknown context field " + key);
        }
    }

    /** Runs one step; returns its answer (a View, a returned reason...) or the NONE marker. */
    private static final Object NONE = new Object();
    private static Object step(Rig r, String[] s) {
        ChargeScheduleController k = r.controller;
        Consumer<String> done = new Consumer<String>() { public void accept(String x) { r.results.add(x); } };
        java.util.function.LongConsumer heard = new java.util.function.LongConsumer() { public void accept(long x) { r.heard.add(x); } };
        switch (s[0]) {
            case "set": for (int i = 1; i < s.length; i += 2) set(r.c, s[i], s[i + 1]); return NONE;
            case "advance": { long ms = Long.parseLong(s[1]); r.c.now += ms; r.c.sampleMs += ms; if (r.c.mono > 0) r.c.mono += ms; return NONE; }
            case "seed": r.saved.put(s[1], s[2]); return NONE;
            case "recreate": r.controller = new ChargeScheduleController(r, r); r.callback = null; r.sent = null; return NONE;
            case "journal": k.journal(r); return NONE;
            case "doneOn": k.setDoneEnabled(true, done, heard); return NONE;
            case "doneOff": k.setDoneEnabled(false, done, heard); return NONE;
            case "doneTime": k.setDoneTime(Integer.parseInt(s[1]), Integer.parseInt(s[2]), done, heard); return NONE;
            case "manualOn": k.setManualEnabled(true, done, heard); return NONE;
            case "manualOff": k.setManualEnabled(false, done, heard); return NONE;
            case "manualStart": k.setManualStart(Long.parseLong(s[1]), done, heard); return NONE;
            case "turnOffMissed": k.turnOffMissed(done); return NONE;
            case "missedShown": k.missedShown(); return NONE;
            case "acknowledgeMissed": k.acknowledgeMissed(); return NONE;
            case "takeUnshownMissed": { ChargeScheduleController.Missed m = k.takeUnshownMissed();
                return m == null ? "null" : m.doneBy + "," + m.test + "," + m.shown + "," + m.startWallMs + "," + m.soc + "," + m.armedSoc; }
            case "startTest": { String why = k.startTest(new Consumer<ChargeScheduleController.TestResult>() {
                    public void accept(ChargeScheduleController.TestResult x) { r.tests.add(testResult(x)); } }); return String.valueOf(why); }
            case "cancelTest": k.cancelTest(); return NONE;
            case "observe": k.observe(); return NONE;
            case "view": return view(k.view());
            case "diagnostics": return diagnostics(k.diagnostics());
            case "stillPlanned": return String.valueOf(k.startStillPlanned(s[1], Long.parseLong(s[2])));
            case "cancel": if (s.length > 1) k.cancel(ChargeScheduleController.Interruption.valueOf(s[1])); else k.cancel(); return NONE;
            case "reply": case "replySent": {
                Consumer<Boolean> cb = r.callback; Runnable sent = r.sent; r.callback = null; r.sent = null;
                if (cb == null) { r.writes.add("NO_PENDING"); return NONE; }
                boolean ok = Boolean.parseBoolean(s[1]);
                if ((ok || s[0].equals("replySent")) && sent != null) sent.run();
                cb.accept(ok); return NONE; }
            case "drop": r.callback = null; r.sent = null; return NONE;
            default: throw new IllegalArgumentException("Unknown step " + s[0]);
        }
    }

    // ---- The scripts ----

    static final String T0 = String.valueOf(time("2026-10-20T05:00:00Z"));
    static String[] base() {
        return new String[] {"set", "scope", "owner-A", "ready", "true", "generation", "1", "now", T0, "zone", "America/Boise", "charging", "1",
                "enabled", "0", "soc", "79.0", "target", "100.0", "estimateMinutes", "90.0", "sampleMs", "100000"};
    }
    static String[] a(String... s) { return s; }
    static final Map<String, List<String[]>> SCRIPTS = new java.util.LinkedHashMap<String, List<String[]>>();
    static void script(String name, String[]... steps) {
        List<String[]> list = new ArrayList<String[]>(); list.add(base()); list.addAll(Arrays.asList(steps)); SCRIPTS.put(name, list);
    }
    /** Charge done by armed with the scooter confirming each write; the scooter then reads back the start and ON. */
    static String[][] armDoneBy() { return new String[][] {a("doneOn"), a("reply", "true"), a("reply", "true"), a("set", "wireStart", "WIRE"), a("set", "enabled", "1", "charging", "0"), a("reply", "true")}; }
    static String[][] concat(String[][]... parts) { List<String[]> all = new ArrayList<String[]>(); for (String[][] p : parts) all.addAll(Arrays.asList(p)); return all.toArray(new String[0][]); }

    static void scripts() {
        SCRIPTS.clear();
        long boiseNine = time("2026-10-20T15:00:00Z"); // 09:00 MDT
        String nineWire = String.valueOf(boiseNine / 1000 - 6 * 3600);
        long boiseTen = time("2026-10-20T16:00:00Z");
        String tenWire = String.valueOf(boiseTen / 1000 - 6 * 3600);
        // Charge done by.
        script("done-by-armed", concat(armDoneBy(), new String[][] {a("view"), a("diagnostics"), a("advance", "60000"), a("observe"), a("view")}));
        script("done-by-clock-refused", a("journal"), a("doneOn"), a("reply", "false"), a("view"));
        script("done-by-time-refused", a("journal"), a("doneOn"), a("reply", "true"), a("reply", "false"), a("view"));
        script("done-by-time-sent-unconfirmed", a("doneOn"), a("reply", "true"), a("replySent", "false"), a("view"), a("set", "wireStart", "1792483200"), a("observe"), a("view"));
        script("done-by-on-refused", a("doneOn"), a("reply", "true"), a("reply", "true"), a("reply", "false"), a("view"));
        script("done-by-limit-changed-before-on", a("doneOn"), a("reply", "true"), a("set", "target", "80.0"), a("reply", "true"), a("view"));
        script("done-by-limit-changed-during-on", a("doneOn"), a("reply", "true"), a("reply", "true"), a("set", "target", "80.0"), a("reply", "true"), a("view"));
        script("done-by-charging-now", a("set", "now", String.valueOf(time("2026-10-20T13:50:00Z"))), a("doneOn"), a("reply", "true"), a("view"));
        script("done-by-no-estimate", a("set", "estimateMinutes", "null"), a("doneOn"), a("set", "soc", "100.0"), a("doneOn"), a("view"));
        script("done-by-no-charger", a("set", "charging", "0"), a("doneOn"), a("set", "charging", "null"), a("doneOn"), a("view"));
        script("done-by-estimate-unavailable", a("set", "estimateUnavailableReason", "Wait while Volt identifies the charger"), a("doneOn"));
        script("done-by-outside-range", a("set", "estimateMinutes", "3000.0"), a("doneOn"));
        script("done-by-time-offline-then-edit", a("set", "ready", "false"), a("doneTime", "7", "30"), a("view"), a("set", "ready", "true"),
                a("doneOn"), a("reply", "true"), a("reply", "true"), a("set", "enabled", "1"), a("reply", "true"), a("doneTime", "9", "15"), a("reply", "true"),
                a("reply", "true"), a("reply", "true"), a("view"), a("doneTime", "24", "0"));
        script("done-by-paused-reuse", concat(armDoneBy(), new String[][] {a("doneTime", "9", "0"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view"),
                a("set", "soc", "80.0"), a("doneTime", "10", "0"), a("view")}));
        script("done-by-paused-battery-changed", concat(armDoneBy(), new String[][] {a("doneTime", "9", "0"), a("set", "soc", "80.0"), a("reply", "true"), a("view")}));
        script("done-by-off-restores-manual", a("set", "wireStart", nineWire), a("view"), concat(armDoneBy())[0]);
        SCRIPTS.get("done-by-off-restores-manual").addAll(Arrays.asList(a("reply", "true"), a("reply", "true"), a("set", "enabled", "1", "charging", "0"), a("reply", "true"),
                a("doneOff"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view")));
        script("done-by-off-restore-refused", concat(armDoneBy(), new String[][] {a("set", "timeReason", "Not reported"), a("doneOff"), a("reply", "true"), a("view")}));
        script("done-by-limit-edited-on-scooter", concat(armDoneBy(), new String[][] {a("set", "target", "90.0"), a("observe"), a("view")}));
        script("done-by-whole-hours", a("set", "wholeHours", "true"), a("doneOn"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view"));
        script("done-by-target-reached", concat(armDoneBy(), new String[][] {a("set", "soc", "100.0"), a("observe"), a("view")}));
        // Scheduled charging (manual).
        script("manual-on-native-time", a("set", "wireStart", nineWire), a("view"), a("manualOn"), a("reply", "true"), a("reply", "true"),
                a("set", "enabled", "1"), a("reply", "true"), a("view"), a("manualStart", String.valueOf(boiseTen)), a("reply", "true"),
                a("set", "wireStart", tenWire), a("reply", "true"), a("view"), a("manualOff"), a("set", "enabled", "0"), a("reply", "true"), a("view"));
        script("manual-on-no-time", a("manualOn"), a("view"));
        script("manual-on-passed-time-rolls", a("set", "wireStart", nineWire, "now", String.valueOf(boiseNine + 3_600_000)), a("manualOn"), a("reply", "true"),
                a("reply", "true"), a("reply", "true"), a("view"));
        script("manual-start-refusals", a("manualStart", T0), a("manualStart", String.valueOf(Long.parseLong(T0) + 49 * 3_600_000L)),
                a("set", "wholeHours", "true"), a("manualStart", String.valueOf(boiseNine + 60_000)), a("manualStart", String.valueOf(boiseNine)), a("reply", "true"),
                a("reply", "true"), a("view"));
        script("manual-blocked-by-done-by", concat(armDoneBy(), new String[][] {a("manualOn"), a("manualStart", String.valueOf(boiseTen)), a("view")}));
        script("manual-toggle-unavailable", a("set", "toggleReason", "Not reported"), a("manualOn"), a("view"), a("set", "toggleReason", "null", "ready", "false"),
                a("manualOff"), a("view"));
        script("manual-start-passed-in-flight", a("set", "wireStart", nineWire), a("manualOn"), a("reply", "true"), a("set", "now", String.valueOf(boiseNine)),
                a("reply", "true"), a("view"), a("reply", "true"), a("view"));
        script("manual-start-passed-off-refused", a("set", "wireStart", nineWire), a("manualOn"), a("reply", "true"), a("set", "now", String.valueOf(boiseNine)),
                a("reply", "true"), a("reply", "false"), a("view"));
        // Two operations at once.
        script("second-tap-waits", a("journal"), a("doneOn"), a("doneOn"), a("manualOn"), a("doneTime", "9", "0"), a("view"), a("reply", "true"),
                a("manualStart", String.valueOf(boiseTen)), a("reply", "true"), a("reply", "true"), a("view"));
        // Interruptions: the link, the scooter, the generation, the zone, the offset; a reply that never comes.
        script("link-drops-mid-write", a("journal"), a("doneOn"), a("reply", "true"), a("set", "ready", "false"), a("reply", "true"), a("view"));
        script("generation-changes", a("journal"), a("doneOn"), a("reply", "true"), a("set", "generation", "2"), a("observe"), a("view"), a("reply", "true"));
        script("scooter-changes", a("doneOn"), a("set", "scope", "owner-B"), a("observe"), a("view"));
        script("zone-changes", a("journal"), a("manualStart", String.valueOf(boiseTen)), a("set", "zone", "America/Denver"), a("reply", "true"), a("view"));
        script("offset-changes-across-dst", a("journal"), a("set", "now", String.valueOf(time("2025-11-02T07:59:00Z")), "wireStart", "null"),
                a("manualStart", String.valueOf(time("2025-11-02T15:00:00Z"))), a("set", "now", String.valueOf(time("2025-11-02T08:01:00Z"))), a("reply", "true"), a("view"));
        script("reply-never-comes", a("journal"), a("doneOn"), a("reply", "true"), a("drop"), a("view"), a("cancel", "SERVICE_ENDED"), a("view"), a("doneOn"));
        script("reply-after-cancel", a("doneOn"), a("reply", "true"), a("cancel"), a("reply", "true"), a("view"));
        script("linked-not-ready", a("set", "ready", "false", "linked", "true"), a("view"), a("doneOn"), a("manualOn"), a("startTest"));
        // Reconciliation: started, missed, early, ended, changed on the scooter, passed.
        long start = time("2026-10-20T13:20:00Z"); // not used for arithmetic; the scripts read the start from the view
        script("missed-start", concat(armDoneBy(), new String[][] {a("set", "now", String.valueOf(time("2026-10-20T16:00:00Z"))), a("observe"), a("view"),
                a("takeUnshownMissed"), a("takeUnshownMissed"), a("turnOffMissed"), a("reply", "true"), a("view")}));
        script("missed-acknowledged", concat(armDoneBy(), new String[][] {a("set", "now", String.valueOf(time("2026-10-20T16:00:00Z"))), a("observe"), a("missedShown"),
                a("view"), a("acknowledgeMissed"), a("view")}));
        script("start-passed-after-charging", concat(armDoneBy(), new String[][] {a("set", "now", String.valueOf(time("2026-10-20T15:00:00Z")), "charging", "1", "soc", "85.0"),
                a("observe"), a("set", "now", String.valueOf(time("2026-10-20T15:30:00Z")), "charging", "0"), a("observe"), a("view")}));
        script("start-passed-battery-rose", concat(armDoneBy(), new String[][] {a("set", "now", String.valueOf(time("2026-10-20T16:00:00Z")), "soc", "85.0"), a("observe"), a("view")}));
        script("schedule-ended", concat(armDoneBy(), new String[][] {a("set", "now", String.valueOf(time("2026-10-21T15:00:00Z")), "charging", "1", "soc", "85.0"), a("observe"), a("view")}));
        script("started-early", concat(armDoneBy(), new String[][] {a("advance", "40000"), a("set", "charging", "1"), a("observe"), a("advance", "3000"), a("observe"),
                a("advance", "3000"), a("observe"), a("view")}));
        script("changed-on-scooter", concat(armDoneBy(), new String[][] {a("set", "wireStart", tenWire), a("observe"), a("view"), a("diagnostics")}));
        script("changed-on-scooter-manual", a("set", "wireStart", nineWire), a("manualOn"), a("reply", "true"), a("reply", "true"), a("set", "enabled", "1"),
                a("reply", "true"), a("set", "wireStart", tenWire), a("observe"), a("view"));
        script("lost-on-confirmation-tracked", a("doneOn"), a("reply", "true"), a("reply", "true"), a("drop"), a("cancel"), a("set", "wireStart", "WIRE", "enabled", "1",
                "charging", "0"), a("view"), a("observe"), a("view"));
        script("settings-not-live", concat(armDoneBy(), new String[][] {a("set", "settingsLive", "false", "now", String.valueOf(time("2026-10-20T16:00:00Z")), "charging", "1",
                "target", "80.0"), a("observe"), a("view"), a("set", "settingsLive", "true", "charging", "0", "target", "100.0"), a("observe"), a("view")}));
        script("still-planned", concat(armDoneBy(), new String[][] {a("stillPlanned", "owner-A", "START"), a("stillPlanned", "owner-B", "1"), a("set", "enabled", "0"),
                a("stillPlanned", "owner-A", "START"), a("set", "wireStart", "0"), a("stillPlanned", "owner-A", "START")}));
        // Never send on load: records restored from another phone, a passed start, another scooter, a too-new record.
        String armed = "5|1|480|" + boiseNine + "|" + nineWire + "|" + (boiseNine + 86_400_000L) + "|" + T0 + "|100.0|0.0|false|" + boiseNine + "|0|-1.0|79.0|0|0|0|-1.0|0|-1|-1|0|-1.0|false|0|0|0|0|-1|false";
        script("restored-record-armed", a("seed", "owner-A", armed), a("set", "enabled", "1", "wireStart", nineWire), a("view"), a("observe"),
                a("set", "now", String.valueOf(boiseNine + 3_600_000), "charging", "0"), a("observe"), a("view"));
        script("restored-record-passed", a("seed", "owner-A", armed), a("set", "now", String.valueOf(boiseNine + 26 * 3_600_000L), "charging", "0", "enabled", "1",
                "wireStart", nineWire), a("view"), a("observe"), a("view"));
        script("restored-record-other-scooter", a("seed", "owner-B", armed), a("view"), a("observe"), a("set", "scope", "owner-B", "enabled", "0", "wireStart", tenWire),
                a("view"), a("observe"), a("view"));
        script("restored-record-offline", a("seed", "owner-A", armed), a("set", "ready", "false", "now", String.valueOf(boiseNine + 3_600_000), "charging", "0"),
                a("view"), a("observe"), a("view"));
        script("too-new-record", a("seed", "owner-A", "6|1|480|" + boiseNine + "|" + nineWire + "|0|0|100.0|0.0|false|0|0|-1.0|-1.0|0|0|0|-1.0|0|-1|-1|0|-1.0|false|0|0|0|0|-1|false|new"),
                a("view"), a("set", "target", "80.0"), a("observe"), a("view"));
        script("damaged-record", a("seed", "owner-A", "5|1|480|abc"), a("view"), a("seed", "owner-B", armed.replace("|100.0|0.0|", "|NaN|0.0|")), a("set", "scope", "owner-B"), a("view"));
        script("two-pending-missed", a("seed", "owner-B", armed.replace("|0|0|0|-1.0|0|-1|-1|0|", "|4|1000|" + boiseNine + "|79.0|1|0|-1|1|")),
                a("seed", "owner-A", armed.replace("|0|0|0|-1.0|0|-1|-1|0|", "|4|2000|" + boiseTen + "|79.0|2|0|-1|1|")),
                a("set", "scope", "owner-B"), a("view"), a("set", "scope", "owner-A"), a("view"), a("takeUnshownMissed"), a("takeUnshownMissed"), a("takeUnshownMissed"));
        // The Scheduled charging test.
        String[][] armTest = {a("set", "wireStart", nineWire, "zone", "America/Boise", "mono", "5000000"), a("startTest"), a("reply", "true"), a("set", "wireStart", "TWIRE"),
                a("reply", "true"), a("set", "enabled", "1"), a("reply", "true")};
        script("test-passes", concat(new String[][] {a("journal")}, armTest, new String[][] {a("view"), a("advance", "20000"), a("set", "charging", "0"), a("observe"),
                a("view"), a("set", "now", "TSTART", "mono", "MONO_AT_START"), a("advance", "5000"), a("set", "charging", "1"), a("observe"), a("view"),
                a("set", "enabled", "0"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view"), a("diagnostics")}));
        script("test-no-pause", concat(armTest, new String[][] {a("advance", "65000"), a("observe"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view")}));
        script("test-cancel-while-arming", concat(new String[][] {a("set", "wireStart", nineWire), a("startTest"), a("cancelTest"), a("reply", "true"), a("reply", "true"),
                a("set", "enabled", "1"), a("reply", "true"), a("view"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view")}));
        script("test-arming-fails", a("set", "wireStart", nineWire), a("startTest"), a("reply", "true"), a("replySent", "false"), a("view"), a("reply", "true"),
                a("reply", "true"), a("reply", "true"), a("view"));
        script("test-link-lost", concat(new String[][] {a("journal")}, armTest, new String[][] {a("advance", "20000"), a("set", "charging", "0"), a("observe"),
                a("set", "generation", "2"), a("observe"), a("view"), a("diagnostics")}));
        script("test-clock-jump", concat(armTest, new String[][] {a("advance", "20000"), a("set", "charging", "0"), a("observe"), a("set", "now", "TSTART"),
                a("set", "charging", "1"), a("observe"), a("view"), a("reply", "true"), a("reply", "true"), a("reply", "true"), a("view")}));
        script("test-process-ends", concat(armTest, new String[][] {a("advance", "20000"), a("set", "charging", "0"), a("observe"), a("recreate"), a("view"), a("diagnostics")}));
        script("test-cancel-later", concat(armTest, new String[][] {a("advance", "20000"), a("set", "charging", "0"), a("observe"), a("cancelTest"), a("startTest"),
                a("reply", "false"), a("view")}));
        script("test-service-ends", concat(new String[][] {a("journal")}, armTest, new String[][] {a("cancel", "SERVICE_ENDED"), a("view")}));
        script("test-blocked", a("startTest"), a("set", "wholeHours", "true"), a("startTest"), a("set", "wholeHours", "false", "enabled", "1"), a("startTest"),
                a("set", "enabled", "0", "charging", "0"), a("startTest"), a("set", "charging", "1", "soc", "100.0"), a("startTest"), a("set", "soc", "null"), a("startTest"),
                a("set", "ready", "false"), a("startTest"));
        if (start == 0) throw new IllegalStateException();
    }

    /** Replaces the placeholders a script can't know in advance: the wire start just sent, the test's start. */
    static String[] resolve(Rig r, String[] s, ChargeScheduleController k) {
        String[] out = s.clone();
        for (int i = 1; i < out.length; i++) {
            if (out[i].equals("WIRE") || out[i].equals("TWIRE")) out[i] = String.valueOf(lastTime(r)[0] / 1000 + lastTime(r)[1]);
            else if (out[i].equals("START")) out[i] = String.valueOf(k.view().startWallMs);
            else if (out[i].equals("TSTART")) out[i] = String.valueOf(k.view().testStartWallMs);
            else if (out[i].equals("MONO_AT_START")) out[i] = String.valueOf(r.c.mono + (k.view().testStartWallMs - r.c.now));
        }
        return out;
    }
    static final List<String> ALL_WRITES = new ArrayList<String>();
    static long[] lastTime(Rig r) {
        for (int i = ALL_WRITES.size() - 1; i >= 0; i--) if (ALL_WRITES.get(i).startsWith("time ")) {
            String[] p = ALL_WRITES.get(i).split(" "); return new long[] {Long.parseLong(p[1]), Long.parseLong(p[2])}; }
        throw new IllegalStateException("No time write yet");
    }

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportChargeSchedule.java")
                .key("covers").str("ChargeScheduleController: Charge done by, Scheduled charging, the Scheduled charging test, reconciliation, interruptions, "
                        + "the saved record (encode, decode, versions 1-5), plan and nextOccurrence across zones; ChargeScheduleTest; ChargeScheduleText");
        enums(out);
        out.key("scripts").open('[');
        scripts();
        for (Map.Entry<String, List<String[]>> e : SCRIPTS.entrySet()) runScript(out, e.getKey(), e.getValue());
        out.close(']');
        out.key("plans").open('[');
        plans(out);
        out.close(']');
        out.key("records").open('[');
        records(out);
        out.close(']');
        out.key("texts").open('[');
        texts(out);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    static void enums(ParityExport.Json out) {
        out.key("enums").open('{');
        names(out, "Outcome", ChargeScheduleController.Outcome.values());
        names(out, "Op", ChargeScheduleController.Op.values());
        names(out, "Result", ChargeScheduleController.Result.values());
        names(out, "Interruption", ChargeScheduleController.Interruption.values());
        names(out, "TestOutcome", ChargeScheduleTest.Outcome.values());
        names(out, "TestPhase", ChargeScheduleTest.Phase.values());
        out.close('}');
    }
    static void names(ParityExport.Json out, String key, Enum<?>[] values) {
        out.key(key).open('[');
        for (Enum<?> v : values) out.str(v.name());
        out.close(']');
    }

    static void runScript(ParityExport.Json out, String name, List<String[]> steps) {
        Rig r = new Rig();
        ALL_WRITES.clear();
        out.open('{').key("name").str(name).key("steps").open('[');
        for (String[] raw : steps) {
            String[] s = resolve(r, raw, r.controller);
            r.writes.clear(); r.results.clear(); r.heard.clear(); r.journal.clear(); r.tests.clear();
            Object value = step(r, s);
            ALL_WRITES.addAll(r.writes);
            out.open('{').key("do").open('[');
            for (String x : s) out.str(x);
            out.close(']');
            // A placeholder resolved from the controller (its view) or the last time write: Swift resolves it the same way.
            if (!Arrays.equals(raw, s)) list(out, "raw", Arrays.asList(raw));
            list(out, "writes", r.writes);
            out.key("results").open('[');
            for (String x : r.results) { if (x == null) out.nul(); else out.str(x); }
            out.close(']');
            out.key("heard").open('[');
            for (long x : r.heard) out.num(x);
            out.close(']');
            list(out, "journal", r.journal);
            list(out, "tests", r.tests);
            if (value != NONE) {
                out.key("value");
                if (value instanceof List) { out.open('['); for (Object x : (List<?>) value) out.str(String.valueOf(x)); out.close(']'); }
                else out.str(String.valueOf(value));
            }
            out.key("busy").bool(r.controller.busy()).key("testing").bool(r.controller.testing());
            out.key("store").open('[');
            for (Map.Entry<String, String> e : new TreeMap<String, String>(r.saved).entrySet()) out.open('[').str(e.getKey()).str(e.getValue()).close(']');
            out.close(']');
            out.close('}');
        }
        out.close(']').close('}');
    }
    static void list(ParityExport.Json out, String key, List<String> values) {
        out.key(key).open('[');
        for (String x : values) out.str(x);
        out.close(']');
    }

    /** plan() and nextOccurrence() where a wrong hour would be a charge that doesn't finish when the rider was told. */
    static void plans(ParityExport.Json out) {
        String[][] cases = {
            // zone, instants around a change (ISO), minutes of the day
            {"America/Boise", "2025-03-08T08:00:00Z,2025-03-09T06:00:00Z,2025-03-09T08:59:00Z,2025-03-09T09:01:00Z,2025-11-01T07:30:00Z,2025-11-02T06:30:00Z,2025-11-02T07:30:00Z,2025-11-02T08:30:00Z,2025-11-02T09:00:00Z"},
            {"Australia/Adelaide", "2025-04-05T14:00:00Z,2025-04-05T16:00:00Z,2025-04-05T16:45:00Z,2025-10-04T14:00:00Z,2025-10-04T16:15:00Z,2025-10-04T16:45:00Z"},
            {"Australia/Lord_Howe", "2025-04-05T13:00:00Z,2025-04-05T14:45:00Z,2025-10-04T14:00:00Z,2025-10-04T15:40:00Z"},
            {"Asia/Kolkata", "2025-06-30T18:00:00Z,2025-12-31T18:00:00Z,2025-12-31T18:29:00Z"},
            {"Pacific/Chatham", "2025-04-05T13:00:00Z,2025-09-27T13:00:00Z"},
            {"America/St_Johns", "2025-03-09T04:00:00Z,2025-11-02T02:00:00Z,2025-11-02T03:00:00Z"},
            {"Europe/London", "2024-12-31T23:30:00Z,2025-03-30T00:30:00Z,2025-10-26T00:30:00Z,2025-10-26T01:30:00Z"},
            {"Pacific/Auckland", "2024-12-31T10:30:00Z,2025-04-05T13:30:00Z,2025-09-27T13:30:00Z"},
            {"UTC", "2024-12-31T23:59:00Z,2025-06-15T12:00:00Z"},
        };
        int[] minutes = {0, 30, 60, 90, 120, 135, 150, 165, 180, 210, 450, 720, 1410, 1439};
        double[] estimates = {1.0, 45.5, 90.0, 333.3, 600.0};
        for (String[] zc : cases) {
            TimeZone zone = TimeZone.getTimeZone(zc[0]);
            for (String iso : zc[1].split(",")) {
                long now = time(iso);
                for (int minute : minutes) {
                    out.open('{').key("zone").str(zc[0]).key("now").num(now).key("minute").num(minute);
                    try { out.key("next").num(ChargeScheduleController.nextOccurrence(now, minute, zone)); }
                    catch (IllegalArgumentException none) { out.key("next").nul(); }
                    out.key("offset").num(zone.getOffset(now));
                    out.key("plans").open('[');
                    for (double est : estimates) for (boolean whole : new boolean[] {false, true}) {
                        try {
                            ChargeScheduleController.Plan p = ChargeScheduleController.plan(now, minute, est, zone, whole);
                            out.str(est + " " + whole + " " + p.deadlineWallMs + " " + p.startWallMs + " " + p.offsetSeconds + " " + p.startNow);
                        } catch (IllegalArgumentException bad) { out.str(est + " " + whole + " invalid"); }
                    }
                    out.close(']').close('}');
                }
            }
        }
        // The refusals.
        TimeZone boise = TimeZone.getTimeZone("America/Boise");
        Object[][] bad = {{0L, 60, 90.0}, {time("2025-06-01T00:00:00Z"), -1, 90.0}, {time("2025-06-01T00:00:00Z"), 1440, 90.0},
                {time("2025-06-01T00:00:00Z"), 60, 0.0}, {time("2025-06-01T00:00:00Z"), 60, Double.NaN}, {time("2025-06-01T00:00:00Z"), 60, 2880.0},
                {time("2025-06-01T00:00:00Z"), 60, 2880.5}};
        for (Object[] b : bad) {
            out.open('{').key("zone").str("America/Boise").key("now").num((Long) b[0]).key("minute").num((Integer) b[1]).key("estimate").dbl((Double) b[2]);
            try { ChargeScheduleController.Plan p = ChargeScheduleController.plan((Long) b[0], (Integer) b[1], (Double) b[2], boise, false);
                out.key("plan").str(p.deadlineWallMs + " " + p.startWallMs + " " + p.offsetSeconds + " " + p.startNow); }
            catch (IllegalArgumentException x) { out.key("plan").str("invalid"); }
            out.close('}');
        }
    }

    /** Saved records: every version Java reads, damaged ones, and what each loads as (re-encoded, and its diagnostics). */
    static void records(ParityExport.Json out) {
        String v5 = "5|2|450|1792483200000|1792461600|1792488600000|1792468800000|90.0|87.33333333333333|false|1792479600000|1792461600|79.0|79.0|4|1792491000000|1792483200000|79.5|2|1|1792461600|1|79.0|false|1792400000000|1792400120000|1792400127000|2|1|true";
        String[] texts = {
            null, "", "garbage", v5,
            ParityExportChargeSchedule.legacy(v5, 24, "4"), ParityExportChargeSchedule.legacy(v5, 13, "3"), ParityExportChargeSchedule.legacy(v5, 11, "2"),
            ParityExportChargeSchedule.legacy(v5, 10, "1"), "1|1|480|1792483200000|1792461600|1792569600000|1792468800000|100.0|0.0|false",
            v5.replace("|true", "|TRUE"), v5.replace("|false|1792479600000", "|FALSE|1792479600000"), v5.replace("|false|1792400000000", "|yes|1792400000000"),
            v5.substring(0, v5.lastIndexOf('|')) + "|1", v5.replace("|90.0|", "|1e2|"), v5.replace("|90.0|", "|+90|"), v5.replace("|90.0|", "|90.0d|"),
            v5.replace("|90.0|", "| 90.0 |"), v5.replace("|90.0|", "|0.5E1|"), v5.replace("|450|", "|+450|"), v5.replace("|450|", "|1440|"),
            v5.replace("|90.0|", "|100.5|"), v5.replace("|79.5|", "|-1.5|"), v5.replace("|1|true", "|2|true"), v5.replace("|2|1|true", "|1|1|true"),
            v5.replace("|2|1|true", "|11|1|true"), v5.replace("|4|1792491000000|", "|8|1792491000000|"), v5.replace("5|2|", "6|2|"), v5 + "|extra",
            v5.replace("|87.33333333333333|", "|0.0001|"), v5.replace("|79.0|79.0|", "|1.0E-4|79.0|"), v5.replace("|1792461600|79.0|", "|4294967296|79.0|"),
            v5.replace("|1792488600000|", "|1792400000000|"), v5.replace("5|2|450|", "5|0|450|").replace("|1792488600000|", "|0|"),
        };
        for (String t : texts) {
            ChargeScheduleController.State s = ChargeScheduleController.decode(t);
            out.open('{');
            if (t == null) out.key("text").nul(); else out.key("text").str(t);
            out.key("encoded").str(ChargeScheduleController.encode(s)).key("diagnostics").str(diagnostics(ChargeScheduleController.diagnostics(t)))
                    .key("live").str(diagnostics(ChargeScheduleController.diagnostics(t, 7)));
            out.close('}');
        }
        // Doubles as Java writes them in a record (Double.toString).
        double[] doubles = {0.0, -0.0, 1.0, -1.0, 79.0, 79.5, 87.33333333333333, 0.1, 0.001, 0.0009999, 1e-4, 1.5e-7, 9999999.0, 1e7, 12345678.9, 2880.0, 1.0 / 3, 2.0 / 3,
                100.0 - 1e-13, 4.35, 0.3, 123456.789, Double.MIN_NORMAL, Double.MAX_VALUE};
        for (double d : doubles) {
            ChargeScheduleController.State s = new ChargeScheduleController.State();
            s.estimate = d;
            out.open('{').key("double").dbl(d).key("encoded").str(ChargeScheduleController.encode(s)).close('}');
        }
    }
    static String legacy(String encoded, int fields, String version) {
        String[] v = encoded.split("\\|", -1); v[0] = version; return String.join("|", Arrays.copyOf(v, fields));
    }

    /** ChargeScheduleText.shown: each id the controller keeps, the restore statuses, a capability reason, unknown text. */
    static void texts(ParityExport.Json out) {
        String[] ids = {null, "Wait for the current change to finish", "Wait for the schedule test to finish", "Disable Charge done by first",
                "Connect a charger first", "Choose a scooter first", "Connect the scooter first", "Not available on this model", "Turn off Charge done by first",
                "Turn off Scheduled charging first", "Wait for fresh charging readings", "Battery is already at its charge limit",
                "Charge done by is off; Charge start could not be restored: Not reported", "Scheduled charging is off; Charge start could not be restored: Wait for the current change to finish",
                "Charge done by is off; the scooter clock could not be confirmed", "Scheduled charging is off; restoring Charge start was not confirmed",
                "Charging time changed on the scooter", "something else", String.valueOf(CapabilityResolver.message(CapabilityResolver.Reason.STATUS_STALE)),
                String.valueOf(CapabilityResolver.message(CapabilityResolver.Reason.FIELD_ABSENT))};
        for (String id : ids) {
            out.open('{');
            if (id == null) out.key("id").nul(); else out.key("id").str(id);
            String shown = ChargeScheduleText.shown(id);
            if (shown == null) out.key("shown").nul(); else out.key("shown").str(shown);
            out.close('}');
        }
    }
}
