package com.jjricks.volt;

import java.time.ZoneId;
import java.util.*;

/**
 * The iPhone parity kit's golden cases for maintenance reminders (ios/Parity/maintenance-v1.json; ios/README.md, "Parity
 * kit"): scripted histories run through Volt's own MaintenanceKeeper, MaintenanceView, MaintenancePolicy and
 * MaintenanceNotify (reminders added, distance and time passing, snoozes, done marks, edits, deletes, an odometer reset
 * and wrap, a scooter switch, a backup merge onto another scooter, a document from a newer Android), with, after every
 * step, the stored document's exact text, each reminder's status, interval and what-is-left text in three unit settings,
 * the lists' order, the summary, the notices owed and the device-only bookkeeping. Then MaintenanceDefaults' whole table
 * with each row's printed spec, and MaintenanceDistance step cases.
 *
 * A step is one line of tokens; Swift parses the same lines. "-" is none, "_" in a name is a space.
 */
final class ParityExportMaintenance {
    private ParityExportMaintenance() {}

    static final long T0 = 1_772_000_000_000L; // 2026-02-25
    static final long DAY = 86_400_000L, HOUR = 3_600_000L;

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportMaintenance.java")
                .key("covers").str("MaintenanceKeeper, MaintenanceStore, MaintenancePolicy, MaintenanceDistance, MaintenanceView, MaintenanceNotify, MaintenanceDefaults");
        out.key("scripts").open('[');
        script(out, "basics in Boise", "America/Boise", basics());
        script(out, "month ends, a leap day and daylight saving", "America/Boise", calendar());
        script(out, "the same in Sydney", "Australia/Sydney", calendar());
        script(out, "odometer reset, wrap, jitter and a field change", "Europe/London", odometer());
        script(out, "two scooters and a merge onto another scooter", "America/Boise", twoScooters());
        script(out, "a document from a newer Android", "America/Boise", newer());
        script(out, "notices: cycles, snooze ends, quiet checks", "America/Boise", notices());
        script(out, "own tasks, edits, limits and backdating", "UTC", own());
        out.close(']');
        defaults(out);
        out.close('}');
        return out.toString();
    }

    // ---- Scripts --------------------------------------------------------------------------------------------------

    private static List<String> basics() {
        return Arrays.asList(
                "scope s1", "on 1 " + T0,
                "add tire_tread - 500 0 6 1 " + T0 + " NaN " + T0,
                "add brakes - 500 0 0 1 " + T0 + " NaN " + (T0 + 1),
                "add bolts_folding - - 0 3 1 " + T0 + " NaN " + (T0 + 2),
                "obs 2009.4 32 " + (T0 + HOUR),
                "obs 2109.4 32 " + (T0 + 2 * DAY),
                "obs 2420.7 32 " + (T0 + 20 * DAY),
                "check 0 " + (T0 + 20 * DAY),
                "obs 2520.7 32 " + (T0 + 30 * DAY),
                "check 0 " + (T0 + 30 * DAY + HOUR),
                "check 0 " + (T0 + 31 * DAY),
                "snooze reminder" + (T0 + 1) + " 3 " + (T0 + 31 * DAY),
                "at " + (T0 + 33 * DAY),
                "check 0 " + (T0 + 34 * DAY + 12 * HOUR),
                "done reminder" + (T0 + 1) + " " + (T0 + 35 * DAY) + " NaN " + (T0 + 35 * DAY),
                "at " + (T0 + 80 * DAY),
                "check 0 " + (T0 + 92 * DAY),
                "flush", "at " + (T0 + 200 * DAY),
                "on 0 " + (T0 + 201 * DAY), "check 0 " + (T0 + 201 * DAY), "on 1 " + (T0 + 202 * DAY));
    }

    private static List<String> calendar() {
        long jan31 = 1_769_860_800_000L; // 2026-01-31 12:00 UTC
        long feb29 = 1_709_208_000_000L; // 2024-02-29 12:00 UTC
        long mar7 = 1_772_884_800_000L;  // 2026-03-07 12:00 UTC (a day before US DST starts)
        long oct3 = 1_759_492_800_000L;  // 2025-10-03 12:00 UTC (Sydney DST starts Oct 5)
        return Arrays.asList(
                "scope cal", "on 1 " + jan31,
                "add bolts_folding - - 0 1 1 " + jan31 + " NaN " + jan31,
                "add steering - - 0 12 1 " + feb29 + " NaN " + jan31,
                "add battery_storage - - 60 0 1 " + mar7 + " NaN " + jan31,
                "add lights - - 1 0 1 " + mar7 + " NaN " + jan31,
                "add clean_dry - - 1 0 1 " + oct3 + " NaN " + jan31,
                "at " + (jan31 + 27 * DAY), "at " + (jan31 + 28 * DAY), "at " + (jan31 + 29 * DAY),
                "at " + (mar7 + DAY - HOUR), "at " + (mar7 + DAY + 6 * HOUR), "at " + (mar7 + 2 * DAY),
                "at " + (feb29 + 365 * DAY), "at " + (feb29 + 366 * DAY),
                "snooze reminder" + (jan31 + 3) + " 1 " + (mar7 + 15 * HOUR),
                "snooze reminder" + (jan31 + 1) + " 7 " + (oct3 + 15 * HOUR),
                "at " + (oct3 + 2 * DAY), "at " + (oct3 + 3 * DAY));
    }

    private static List<String> odometer() {
        return Arrays.asList(
                "scope o1", "on 1 " + T0,
                "add tire_tread - 300 0 0 1 " + T0 + " NaN " + T0,
                "obs 6500.0 16 " + (T0 + HOUR),
                "obs 6550.0 16 " + (T0 + 2 * HOUR),
                "obs 2.5 16 " + (T0 + 3 * HOUR),
                "obs 2.4 16 " + (T0 + 4 * HOUR),
                "obs 2.45 16 " + (T0 + 5 * HOUR),
                "obs 100.0 16 " + (T0 + 6 * HOUR),
                "obs 40.0 16 " + (T0 + 7 * HOUR),
                "obs 60.0 16 " + (T0 + 8 * HOUR),
                "obs 5000.0 32 " + (T0 + 9 * HOUR),
                "obs 5240.0 32 " + (T0 + 10 * HOUR),
                "obs NaN 32 " + (T0 + 11 * HOUR),
                "obs -5 32 " + (T0 + 12 * HOUR),
                "obs 5240.05 32 " + (T0 + 13 * HOUR),
                "obs 5240.15 32 " + (T0 + 14 * HOUR),
                "flush",
                "done reminder" + T0 + " " + (T0 + 15 * HOUR) + " 5100 " + (T0 + 15 * HOUR),
                "done reminder" + T0 + " " + (T0 + 15 * HOUR) + " 9999 " + (T0 + 15 * HOUR),
                "done reminder" + T0 + " " + (T0 + 15 * HOUR) + " 10 " + (T0 + 15 * HOUR),
                "obs 250 8 " + (T0 + 16 * HOUR), "obs 4 8 " + (T0 + 17 * HOUR), "obs 250 8 " + (T0 + 18 * HOUR), "obs 240 8 " + (T0 + 19 * HOUR));
    }

    private static List<String> twoScooters() {
        return Arrays.asList(
                "scope a", "on 1 " + T0,
                "add brakes - 500 0 6 1 " + T0 + " NaN " + T0,
                "obs 1000 32 " + (T0 + HOUR),
                "scope b", "on 1 " + T0,
                "add lights - - 7 0 1 " + T0 + " NaN " + T0,
                "obs 50 32 " + (T0 + HOUR),
                "scope a", "obs 1400 32 " + (T0 + 2 * HOUR), "check 0 " + (T0 + 2 * HOUR),
                "scope b", "at " + (T0 + 8 * DAY), "check 0 " + (T0 + 8 * DAY),
                "move", "obs 77 32 " + (T0 + 9 * DAY), "obs 90 32 " + (T0 + 10 * DAY),
                "scope simulationa", "on 1 " + T0, "add brakes - 10 0 0 1 " + T0 + " NaN " + T0, "obs 1 32 " + T0, "obs 20 32 " + (T0 + HOUR),
                "check 1 " + (T0 + HOUR),
                "forget a", "scope a");
    }

    private static List<String> newer() {
        String doc = "{\"v\":2,\"on\":true,\"colour\":\"red\",\"distance\":{\"lastRawKm\":2009.4,\"lastWall\":1762300000000,\"bits\":32,"
                + "\"accKm\":2009.4,\"resetWall\":0,\"floorRawKm\":0.0,\"source\":{\"kind\":\"gps\",\"n\":[1,2.5,true,null]}},"
                + "\"reminders\":[{\"id\":\"r1\",\"task\":\"brakes\",\"name\":\"\",\"km\":482.8032,\"days\":0,\"months\":0,\"notify\":true,"
                + "\"baseAccKm\":1661.8,\"baseWall\":1759400000000,\"snoozeUntil\":0,\"priority\":3,"
                + "\"events\":[{\"t\":\"done\",\"wall\":1759400000000,\"accKm\":1661.8,\"by\":\"shop\"},{\"t\":\"photo\",\"wall\":1759400000001}]},"
                + "{\"id\":\"r2\",\"task\":\"chain\",\"name\":\"Chain oil\",\"km\":null,\"days\":14,\"months\":0,\"notify\":false,\"baseWall\":1759400000000,\"snoozeUntil\":0,\"events\":[]},"
                + "{\"id\":\"r3\",\"task\":\"\",\"name\":\"\",\"km\":100,\"days\":0,\"months\":0,\"notify\":true,\"baseWall\":1759400000000},"
                + "{\"id\":\"r4\",\"task\":\"lights\",\"name\":\"\",\"km\":\"100\",\"days\":0,\"months\":0,\"notify\":true,\"baseWall\":1759400000000},"
                + "{\"id\":\"r5\",\"task\":\"lights\",\"name\":\"\",\"km\":null,\"days\":7,\"months\":1,\"notify\":true,\"baseWall\":1759400000000},"
                + "{\"id\":\"r1\",\"task\":\"steering\",\"name\":\"\",\"km\":null,\"days\":7,\"months\":0,\"notify\":true,\"baseWall\":1759400000000},"
                + "{\"id\":\"r6\",\"task\":\"tire_tread\",\"name\":\"\",\"km\":1.5e3,\"days\":30.0,\"months\":0,\"notify\":1,\"baseAccKm\":-12.25,\"baseWall\":1.7594e12,\"snoozeUntil\":0}]}";
        return Arrays.asList(
                "scope n", "raw " + doc.replace(' ', '\u0001'), "at 1762400000000",
                "obs 2100 32 1762400000000", "check 0 1762400000000",
                "snooze r1 1 1762400000000", "raw not-json", "at 1762400000000", "raw {\"on\":true,\"reminders\":7}", "at 1762400000000");
    }

    private static List<String> notices() {
        return Arrays.asList(
                "scope q", "on 1 " + T0,
                "add lights - - 1 0 1 " + T0 + " NaN " + T0,
                "add brakes - 50 0 0 1 " + T0 + " NaN " + (T0 + 1),
                "add clean_dry - - 1 0 0 " + T0 + " NaN " + (T0 + 2),
                "at " + (T0 + DAY), "check 0 " + (T0 + DAY), "check 0 " + (T0 + DAY + HOUR),
                "obs 10 32 " + (T0 + DAY + 2 * HOUR), "obs 70 32 " + (T0 + DAY + 3 * HOUR), "check 0 " + (T0 + DAY + 3 * HOUR),
                "snooze reminder" + T0 + " 1 " + (T0 + DAY + 4 * HOUR), "check 0 " + (T0 + DAY + 5 * HOUR),
                "job " + (T0 + 2 * DAY + 5 * HOUR), "check 0 " + (T0 + 2 * DAY + 5 * HOUR), "job " + (T0 + 2 * DAY + 6 * HOUR),
                "check 1 " + (T0 + 2 * DAY + 6 * HOUR), "check 0 " + (T0 + 2 * DAY + 7 * HOUR),
                "done reminder" + (T0 + 1) + " " + (T0 + 3 * DAY) + " NaN " + (T0 + 3 * DAY), "check 0 " + (T0 + 3 * DAY),
                "edit reminder" + (T0 + 2) + " clean_dry - - 1 0 1", "check 0 " + (T0 + 3 * DAY + HOUR),
                "del reminder" + T0, "check 0 " + (T0 + 4 * DAY));
    }

    private static List<String> own() {
        return Arrays.asList(
                "scope own", "on 1 " + T0,
                "add - Chain_oil - 14 0 1 " + T0 + " NaN " + T0,
                "add - ___ 100 0 0 1 " + T0 + " NaN " + (T0 + 1),
                "add - Wash_the_whole_scooter_carefully_including_the_deck_the_stem_the_wheels_the_fenders_and_the_lights_twice - 21 0 1 " + T0 + " NaN " + (T0 + 2),
                "add brakes - 482.8032 0 2 1 " + (T0 + DAY) + " NaN " + (T0 + 3),
                "add tire_tread - 0 0 0 1 " + T0 + " NaN " + (T0 + 4),
                "add tire_tread - 200000 0 0 1 " + T0 + " NaN " + (T0 + 5),
                "add tire_tread - - 3 2 1 " + T0 + " NaN " + (T0 + 6),
                "obs 1000 32 " + (T0 + HOUR),
                "add steering - 1000 0 12 1 " + (T0 - 30 * DAY) + " 800 " + (T0 + 2 * HOUR),
                "add steering - 1000 0 12 1 " + T0 + " 1200 " + (T0 + 3 * HOUR),
                "edit reminder" + T0 + " - Chain_lube 160.9344 14 0 0",
                "edit reminder" + (T0 + 3) + " brakes - 805 0 0 1",
                "obs 1100 32 " + (T0 + 10 * DAY),
                "done reminder" + (T0 + 3) + " " + (T0 + 5 * DAY) + " 1050 " + (T0 + 10 * DAY),
                "done reminder" + (T0 + 3) + " " + (T0 + 20 * DAY) + " NaN " + (T0 + 10 * DAY),
                "snooze reminder" + T0 + " 2 " + (T0 + 10 * DAY),
                "at " + (T0 + 15 * DAY));
    }

    // ---- The runner -----------------------------------------------------------------------------------------------

    private static final class Poster implements MaintenanceNotify.Poster {
        final List<String> log = new ArrayList<>();
        @Override public void post(String scope, List<MaintenancePolicy.Reminder> due) {
            StringBuilder ids = new StringBuilder();
            for (MaintenancePolicy.Reminder r : due) ids.append(ids.length() == 0 ? "" : ",").append(r.id);
            log.add("post " + scope + " " + ids);
        }
        @Override public void cancel(String scope) { log.add("cancel " + scope); }
    }

    private static void script(ParityExport.Json out, String name, String zoneId, List<String> steps) {
        ZoneId zone = ZoneId.of(zoneId);
        Map<String, String> prefs = new LinkedHashMap<>();
        MaintenanceKeeper keeper = new MaintenanceKeeper(new MaintenanceKeeper.Storage() {
            @Override public String read(String key) { return prefs.get(key); }
            @Override public void write(String key, String value) { prefs.put(key, value); }
            @Override public void remove(String key) { prefs.remove(key); }
        });
        Poster poster = new Poster();
        String scope = "";
        long clock = T0;
        out.open('{').key("name").str(name).key("zone").str(zoneId).key("steps").open('[');
        for (String step : steps) {
            String[] p = step.split(" ");
            String result = "";
            poster.log.clear();
            switch (p[0]) {
                case "scope": scope = p[1]; break;
                case "at": clock = Long.parseLong(p[1]); break;
                case "on": { boolean on = p[1].equals("1"); clock = Long.parseLong(p[2]); keeper.update(scope, s -> s.on = on); break; }
                case "add": {
                    String task = none(p[1]), nm = name(p[2]); Double km = p[3].equals("-") ? null : Double.valueOf(p[3]);
                    int days = Integer.parseInt(p[4]), months = Integer.parseInt(p[5]); boolean notify = p[6].equals("1");
                    long base = Long.parseLong(p[7]); double raw = Double.parseDouble(p[8]); long now = Long.parseLong(p[9]); clock = now;
                    String[] why = {"saved"};
                    keeper.update(scope, x -> {
                        try {
                            MaintenanceDistance.Backdate b = MaintenanceView.add(x, task == null ? "" : task, nm == null ? "" : nm, km, days, months, notify, base, raw, now);
                            if (b != null) why[0] = b.name();
                        } catch (IllegalArgumentException refused) { why[0] = "invalid"; }
                    });
                    result = why[0];
                    break;
                }
                case "obs": {
                    double raw = Double.parseDouble(p[1]); int bits = Integer.parseInt(p[2]); long wall = Long.parseLong(p[3]); clock = wall;
                    MaintenanceDistance.Outcome o = keeper.observe(scope, raw, bits, wall);
                    result = o == null ? "off" : o.kind.name() + " " + Double.toString(o.addedKm);
                    break;
                }
                case "done": {
                    String id = p[1]; long doneWall = Long.parseLong(p[2]); double raw = Double.parseDouble(p[3]); long now = Long.parseLong(p[4]); clock = now;
                    String[] why = {"missing"};
                    keeper.update(scope, x -> {
                        MaintenancePolicy.Reminder r = x.find(id); if (r == null) return;
                        MaintenanceDistance.AtRaw at = MaintenanceView.baseline(x.distance, raw);
                        if (at.kind != MaintenanceDistance.Backdate.OK) { why[0] = at.kind.name(); return; }
                        MaintenancePolicy.markDone(r, doneWall, at.accKm, now); why[0] = "done";
                    });
                    result = why[0];
                    break;
                }
                case "snooze": {
                    String id = p[1]; int days = Integer.parseInt(p[2]); long now = Long.parseLong(p[3]); clock = now;
                    String[] why = {"missing"};
                    keeper.update(scope, x -> {
                        MaintenancePolicy.Reminder r = x.find(id); if (r == null) return;
                        try {
                            MaintenancePolicy.snooze(r, days, now, x.distance.everRead() ? x.distance.accumulatedKm : Double.NaN, zone);
                            why[0] = "snoozed";
                        } catch (IllegalArgumentException refused) { why[0] = "invalid"; }
                    });
                    result = why[0];
                    break;
                }
                case "edit": {
                    String id = p[1], task = none(p[2]), nm = name(p[3]); Double km = p[4].equals("-") ? null : Double.valueOf(p[4]);
                    int days = Integer.parseInt(p[5]), months = Integer.parseInt(p[6]); boolean notify = p[7].equals("1");
                    keeper.update(scope, x -> MaintenanceView.edit(x, id, task == null ? "" : task, nm == null ? "" : nm, km, days, months, notify));
                    break;
                }
                case "del": { String id = p[1]; keeper.update(scope, x -> { MaintenancePolicy.Reminder r = x.find(id); if (r != null) x.reminders.remove(r); }); break; }
                case "check": {
                    boolean quiet = p[1].equals("1"); clock = Long.parseLong(p[2]);
                    result = String.valueOf(MaintenanceNotify.check(keeper, scope, clock, zone, quiet, () -> true, poster));
                    break;
                }
                case "job": {
                    clock = Long.parseLong(p[1]);
                    result = String.valueOf(MaintenanceNotify.replan(keeper, Collections.singletonList(scope), clock, zone, () -> true, poster));
                    break;
                }
                case "flush": keeper.flush(scope); break;
                case "forget": keeper.forget(p[1]); break;
                case "move": {
                    String key = MaintenanceStore.key(scope);
                    if (prefs.containsKey(key)) prefs.put(key, (String) MaintenanceStore.movedToAnotherScooter(key, prefs.get(key)));
                    break;
                }
                case "raw": prefs.put(MaintenanceStore.key(scope), step.substring(4).replace('\u0001', ' ')); break;
                default: throw new IllegalArgumentException(step);
            }
            snapshot(out, step, result, poster.log, keeper, prefs, scope, clock, zone);
        }
        out.close(']').close('}');
    }

    private static String none(String token) { return token.equals("-") ? null : token; }
    private static String name(String token) { return token.equals("-") ? null : token.replace('_', ' '); }

    private static void snapshot(ParityExport.Json out, String step, String result, List<String> log, MaintenanceKeeper keeper,
                                 Map<String, String> prefs, String scope, long now, ZoneId zone) {
        out.open('{').key("step").str(step).key("result").str(result).key("now").num(now);
        out.key("notices").open('[');
        for (String line : log) out.str(line);
        out.close(']');
        String stored = MaintenanceKeeper.simulation(scope) ? null : prefs.get(MaintenanceStore.key(scope));
        out.key("stored"); if (stored == null) out.nul(); else out.str(stored);
        String seen = keeper.seen(scope);
        out.key("seen"); if (seen == null) out.nul(); else out.str(seen);
        out.key("unwritten").bool(keeper.unwritten(scope));
        MaintenanceStore.Settings s = keeper.load(scope);
        out.key("encoded").str(MaintenanceStore.encode(s));
        MaintenanceView.Summary sum = MaintenanceView.summary(s, now, zone);
        out.key("summary").str(sum.on + " " + sum.total + " " + sum.due + " " + sum.soon + " " + MaintenanceView.rowValue(sum));
        out.key("dueNow").open('[');
        for (MaintenancePolicy.Reminder r : MaintenanceView.dueNow(s, now, zone)) out.str(r.id);
        out.close(']').key("comingUp").open('[');
        for (MaintenancePolicy.Reminder r : MaintenanceView.comingUp(s, now, zone)) out.str(r.id);
        out.close(']').key("needsJob").bool(MaintenanceNotify.needsJob(s, now));
        out.key("reminders").open('[');
        for (MaintenancePolicy.Reminder r : s.reminders) {
            MaintenancePolicy.Status st = MaintenanceView.status(s, r, now, zone);
            out.open('{').key("id").str(r.id).key("name").str(MaintenanceView.name(r)).key("state").str(st.state.name())
                    .key("fraction").str(Double.toString(st.fraction)).key("kmLeft").str(Double.toString(st.kmLeft))
                    .key("dueWall").num(st.dueWall).key("daysLeft").num(st.daysLeft)
                    .key("dueOdometer").str(Double.toString(MaintenanceView.dueOdometer(s, st)))
                    .key("note").str(MaintenanceView.distanceNote(s.distance, r, now).name());
            out.key("text").open('[');
            for (String units : new String[] {"mi", "km", "dual"}) {
                out.str(MaintenanceView.interval(r, units));
                out.str(MaintenanceView.left(r, st, units, now, wall -> "W" + wall));
            }
            out.close(']');
            out.key("history").open('[');
            for (MaintenanceView.Line line : MaintenanceView.history(r))
                out.str(line.type + " " + line.wall + " " + Double.toString(line.kmSincePreviousDone) + " " + MaintenanceView.eventName(line.type));
            out.close(']').close('}');
        }
        out.close(']');
        out.key("odometer").str(s.distance.hasBaseline() ? MaintenanceView.odometer(s.distance.lastRawKm, "dual") : "");
        out.close('}');
    }

    // ---- The manual table ------------------------------------------------------------------------------------------

    private static void defaults(ParityExport.Json out) {
        out.key("tasks").open('[');
        for (String task : MaintenanceDefaults.TASKS) out.str(task + " " + MaintenanceView.taskName(task));
        out.close(']');
        out.key("table").open('[');
        for (MaintenanceDefaults.Interval i : MaintenanceDefaults.table()) {
            MaintenanceDefaults.Spec spec = MaintenanceDefaults.spec(i);
            MaintenancePolicy.Reminder suggestion = MaintenanceView.suggestion(i);
            out.open('{').key("model").str(i.model).key("task").str(i.task).key("km").str(i.km == null ? "-" : Double.toString(i.km))
                    .key("days").num(i.days).key("months").num(i.months).key("source").str(MaintenanceView.source(i.source))
                    .key("interval").str(MaintenanceView.interval(suggestion, "mi") + " | " + MaintenanceView.interval(suggestion, "km"))
                    .key("spec").str(spec == null ? "-" : spec.instruction.name() + " | " + MaintenanceView.instruction(spec.instruction)
                            + " | " + MaintenanceView.specValue(spec)).close('}');
        }
        out.close(']');
        out.key("models").open('[');
        for (String model : new String[] {"UT5 MAX", "ut5 max", " GT3 Pro ", "GT5 Max", "", "N65i", "S65C", "V40i Pro II"}) {
            MaintenanceDefaults.Result r = MaintenanceDefaults.forModel(model);
            out.str(model + "|" + r.kind.name() + "|" + r.intervals.size());
        }
        out.close(']');
        out.key("sheetKeys").open('[');
        for (String key : new TreeSet<>(MaintenanceDefaults.sheetKeys())) out.str(key);
        out.close(']');
        out.key("numbers").open('[');
        for (double v : new double[] {0, 0.04, 0.05, 0.95, 1, 1.25, 12.5, 99.94, 99.96, 100.4, 160.9344, 482.8032, 999.5, 1234.5678, 1609.344, 123456.7, -3.25})
            for (String units : new String[] {"mi", "km", "dual"})
                out.str(MaintenanceView.distance(v, units) + " | " + MaintenanceView.odometer(v, units) + " | " + MaintenanceView.editNumber(v));
        out.close(']');
    }
}
