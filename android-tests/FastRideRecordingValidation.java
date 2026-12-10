package com.jjricks.volt.tests;

import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;

import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.RideChartData;
import com.jjricks.volt.RideChartView;
import com.jjricks.volt.RideStore;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;

/**
 * Faster readings in ride recordings (2.0.9; spec sections 5 and 6), on an emulator with a fresh install and the
 * synthetic scooter. Runs as a ValidationPart: PartsValidation -e part FastRideRecordingValidation -e size phone|fold.
 *
 * 1. Case 17: with the simulator on, a ride can't start (Rides records no simulated ride), and BleController's faster
 *    readings for a recording are empty (fastRecordingDrain), so a simulation never records a FAST row.
 * 2. A synthetic ride in the service's own RideStore (as RideAutoStopValidation and RideAutoExportValidation start theirs;
 *    the emulator has no scooter): 1 Hz frames with their pushes, and faster readings offered, judged and drained by
 *    FastRecording each frame exactly as BleController and the ride tick do. A fast reading catches a short peak between
 *    two pushes. Checked in the journal: FAST rows only right after their frame's COMMIT, numbered with it, no newer than it
 *    and at most 5 s older; voltage and current in pairs; nothing after STOP. A scooter change is refused while it records
 *    (the profile never changes mid-ride). The ride's Max is that fast peak, above every push.
 * 3. Rides lists it and a copy without its FAST rows (the same ride as 2.0.8 records it); the details show the fast Max;
 *    the expanded graph reaches all samples with more speed values than frames on the 2.0.9 ride and at most one per frame
 *    on the 2.0.8 copy. Renders of both expanded graphs, dark and light, at -e size.
 * 4. The Everything export holds every FAST row in scooter.events; a Ride backup of it restores byte for byte.
 * 5. Short-ride Undo: a short ride with FAST rows, stopped as the rider stops one, is discarded and held, and Undo brings
 *    its journal back with them.
 *
 * Refuses before touching anything: emulator only, no profiles, settings, rides or charges. Restores the window size and
 * removes what it made.
 */
public final class FastRideRecordingValidation extends ValidationPart {
    private static final String[] FIXTURE_PREFS = {"app_settings", "profiles", "scooter", OnboardingScreen.PREFS};
    /** A short peak between two 40 km/h pushes (a fast reading catches part of it, inside the next push's window), and the cruise. */
    private static final double PEAK_KMH = 42.7, CRUISE_KMH = 40;
    private static final int RIDE_SECONDS = 90, SHORT_SECONDS = 12;
    private Bundle args;
    private MainActivity activity;
    private ScooterService service;
    private String size, profileId;
    private File evidence;
    private final List<String> made = new ArrayList<>();
    private final List<String> notes = new ArrayList<>();
    private int assertions;
    private double fastMax;
    private boolean resized;

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }

    @Override public void onStart() {
        Bundle result = new Bundle();
        size = args.getString("size", "phone");
        boolean admitted = false;
        try {
            require(size.equals("phone") || size.equals("fold"), "Use -e size phone or fold");
            guard();
            admitted = true;
            evidence = new File(getTargetContext().getExternalFilesDir(null), "fast-ride-recording-" + size);
            require(evidence.isDirectory() || evidence.mkdirs(), "evidence folder");
            resized = true;
            shell("wm density 420");
            shell(size.equals("fold") ? "wm size 2074x2153" : "wm size 1080x2400");
            require(prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putBoolean("developer_options", true).putString("units", "km").putString("theme", "dark").commit(), "settings");
            main(() -> {
                OnboardingScreen.markDone(getTargetContext());
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic fast scooter", "0F1E2D3C4B5A", 0);
                p.serial = "X2538-SYNTHETIC"; profiles.update(p);
                profileId = p.id;
            });
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && activity.getWindow().getDecorView().getWidth() > 0, "launch", 10000);
            service = activity.service();
            main(() -> require(service.setSimulation(true), "Simulation on failed"));
            settle();
            run();
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL");
            result.putString("error", android.util.Log.getStackTraceString(error));
            try { if (evidence != null) shot("failure"); } catch (Throwable ignored) { }
        } finally {
            result.putInt("assertions", assertions);
            if (evidence != null) try { Files.write(new File(evidence, "notes.txt").toPath(), notes); } catch (Exception ignored) { }
            if (admitted) cleanup();
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    /** Emulator only, with a fresh install: no scooter, no setup state, no settings, no rides or charges. */
    private void guard() {
        String hw = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hw.contains("ranchu") || hw.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "emulator only");
        for (String name : FIXTURE_PREFS) require(prefs(name).getAll().isEmpty(), "Refusing existing " + name + "; use a fresh install");
        for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) {
            String[] found = new File(getTargetContext().getFilesDir(), folder).list();
            require(found == null || found.length == 0, "Refusing existing " + folder + "; use a fresh install");
        }
    }

    private void run() throws Exception {
        // 1. Case 17: a simulation records no ride and no faster reading.
        main(() -> require(service.simulating(), "simulation on"));
        main(() -> service.startRide("Simulated ride"));
        settle();
        require(!service.isRecording(), "a simulated ride never records");
        AtomicReference<List<RideStore.Fast>> drained = new AtomicReference<>();
        main(() -> drained.set(service.ble.fastRecordingDrain(SystemClock.elapsedRealtime())));
        require(drained.get().isEmpty(), "no faster readings for a recording while simulating");
        main(() -> require(service.setSimulation(false) && !service.simulating(), "simulation off"));
        settle();
        note("case 17: no simulated ride, no faster readings drained");

        // 2. A synthetic ride with faster readings through FastRecording.
        String id = record("Faster readings ride", RIDE_SECONDS, false);
        List<String[]> journal = rows(id);
        int frames = count(journal, "BEGIN"), fast = count(journal, "FAST");
        checkPlacement(journal);
        require(fast >= frames * 3, "FAST rows after the frames: " + fast + " for " + frames + " frames");
        double pushMax = 0;
        for (String[] r : journal) if (r[1].equals("SENSOR") && r[6].equals("speed_kmh") && !r[7].isEmpty()) pushMax = Math.max(pushMax, Double.parseDouble(r[7]));
        for (String[] r : journal) if (r[1].equals("FAST") && r[6].equals("speed_kmh")) fastMax = Math.max(fastMax, Double.parseDouble(r[7]));
        require(fastMax > pushMax + 0.5, "a fast reading caught the peak the pushes missed: " + fastMax + " vs " + pushMax);
        RideStore.Summary summary = service.rides.get(id);
        require(summary != null && summary.maximumSpeedKmh != null && Math.abs(summary.maximumSpeedKmh - fastMax) < 0.05,
                "the ride's Max is its fast peak: " + (summary == null ? null : summary.maximumSpeedKmh) + " (fast " + fastMax + ", pushes " + pushMax + ")");
        note("ride: " + frames + " frames, " + fast + " FAST rows, push Max " + pushMax + ", ride Max " + summary.maximumSpeedKmh);

        // 3. The same ride as 2.0.8 records it: its FAST rows taken out.
        String old = copyWithoutFast(id);
        RideStore.Summary oldSummary = service.rides.get(old);
        require(oldSummary != null && oldSummary.maximumSpeedKmh != null && Math.abs(oldSummary.maximumSpeedKmh - pushMax) < 0.05,
                "the 2.0.8 copy's Max is the pushes': " + (oldSummary == null ? null : oldSummary.maximumSpeedKmh));
        for (String theme : new String[]{"dark", "light"}) {
            showRides(theme);
            String list = texts(root());
            // The list shows each ride by its date and figures (not its label): both, the 2.0.8 copy's figures the same.
            require(list.contains("RECENT RIDES | 2 rides"), "Rides lists both rides: " + list);
            List<String> listed = new ArrayList<>();
            for (RideStore.Summary r : service.rides.list()) listed.add(r.id);
            require(listed.contains(id) && listed.contains(old), "the store lists both: " + listed);
            int fastValues = openExpanded(id, theme, "2-0-9");
            require(fastValues > frames, "the expanded graph has more speed values than frames: " + fastValues + " for " + frames);
            int oldValues = openExpanded(old, theme, "2-0-8");
            require(oldValues <= frames, "the 2.0.8 ride's graph has at most one speed value a frame: " + oldValues + " for " + frames);
            note(theme + ": expanded speed values " + fastValues + " (2.0.9) vs " + oldValues + " (2.0.8) for " + frames + " frames");
        }

        // 4. Everything export and a Ride backup round trip.
        everything(id, fast);
        backupRoundTrip(id);

        // 5. Short-ride Undo keeps the FAST rows.
        discardShortRides();
        undo();
    }

    /**
     * A synthetic ride of the given seconds in the service's own RideStore, all on the main thread (the service's tick, on
     * the same looper, can't run in between): a launch at 10 km/h/s to CRUISE_KMH, a push 100 ms before each frame, a
     * fast reading every 300 ms offered to FastRecording, judged by each push and drained into each frame, as BleController
     * and the ride tick do. The reads near 30.4 s catch part of a short peak no push sees. stopByRider: ended through the
     * service's Stop (the short-ride rule, its Undo), else RideStore's stop. Its id.
     */
    private String record(String label, int seconds, boolean stopByRider) throws Exception {
        AtomicReference<String> made = new AtomicReference<>();
        main(() -> {
            try {
                require(!service.isRecording(), "no recording before " + label);
                require(service.scooterChangeUnavailable() == null, "a scooter change allowed before it records");
                long now = SystemClock.elapsedRealtime(), wall = System.currentTimeMillis(), start = now - seconds * 1000L - 1000;
                require(start > 0, "emulator uptime covers the synthetic ride");
                String id = service.rides.start(profileId, label, wall - (now - start), start);
                this.made.add(id); made.set(id);
                require(service.scooterChangeUnavailable() != null, "a scooter change is refused while a ride records");
                Object rec = newFastRecording();
                for (int k = 1; k <= seconds; k++) {
                    long frame = start + k * 1000L, push = frame - 100;
                    for (long land = frame - 1000 + 50; land < frame; land += 300) {   // the reads landing in this second
                        double kmh = Math.round(truth(start, land - 40) * 10) / 10.0;
                        invoke(rec, "offerSpeed", new Class<?>[]{double.class, long.class, long.class}, kmh, land - 200, land);
                        invoke(rec, "offerPower", new Class<?>[]{double.class, double.class, long.class, long.class}, 52.0 - k * 0.01, 4 + kmh * 0.4, land - 190, land + 10);
                        if (land < push && land + 300 >= push) {   // the push lands between this read and the next
                            double pushKmh = Math.round(truth(start, push - 50) * 10) / 10.0;
                            invoke(rec, "speedPush", new Class<?>[]{double.class, long.class}, pushKmh, push);
                            invoke(rec, "powerPush", new Class<?>[]{double.class, double.class, long.class}, 52.0 - k * 0.01, 4 + pushKmh * 0.4, push);
                        }
                    }
                    double pushKmh = Math.round(truth(start, push - 50) * 10) / 10.0;
                    Map<String, RideStore.Sample> row = new java.util.LinkedHashMap<>();
                    row.put("speed_kmh", new RideStore.Sample(pushKmh, "", "km/h", 0x92, push));
                    row.put("voltage_v", new RideStore.Sample(52.0 - k * 0.01, "", "V", 0x90, push));
                    row.put("current_a", new RideStore.Sample(4 + pushKmh * 0.4, "", "A", 0x90, push));
                    row.put("battery_percent", new RideStore.Sample(Math.floor(84 - k / 45.0), frame));
                    row.put("odometer_km", new RideStore.Sample(812.3 + Math.floor(k * CRUISE_KMH / 360.0) / 10, frame));
                    invoke(rec, "expire", new Class<?>[]{long.class}, frame);
                    @SuppressWarnings("unchecked") List<RideStore.Fast> fast = (List<RideStore.Fast>) invoke(rec, "drain", new Class<?>[]{long.class}, frame);
                    service.rides.sample(wall - (now - frame), frame, row, fast);
                }
                if (stopByRider) service.stopRide();
                else service.rides.stop(wall - (now - start) + (seconds + 1) * 1000L, start + (seconds + 1) * 1000L);
            } catch (Exception e) { throw new IllegalStateException(e); }
        });
        require(!service.isRecording(), label + " stopped");
        return made.get();
    }

    /** The synthetic ride's true speed: a launch at 10 km/h/s to CRUISE_KMH, and one short peak to PEAK_KMH at 30.4 s. */
    private static double truth(long start, long at) {
        double s = (at - start) / 1000.0;
        double kmh = Math.min(CRUISE_KMH, Math.max(0, (s - 1) * 10));
        double peak = PEAK_KMH - CRUISE_KMH - Math.abs(s - 30.4) * 12;
        return peak > 0 && kmh >= CRUISE_KMH ? CRUISE_KMH + peak : kmh;
    }

    private static Object newFastRecording() throws Exception {
        java.lang.reflect.Constructor<?> c = Class.forName("com.jjricks.volt.FastRecording").getDeclaredConstructor();
        c.setAccessible(true);
        return c.newInstance();
    }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... values) throws Exception {
        Method m = target.getClass().getDeclaredMethod(name, types);
        m.setAccessible(true);
        return m.invoke(target, values);
    }

    /** The writer invariant on the device: every FAST row right after its frame's COMMIT, within its 5 s, never after STOP. */
    private void checkPlacement(List<String[]> journal) {
        String lastFrame = null; long frameMono = -1; boolean afterCommit = false, stopped = false;
        Map<String, Integer> pairs = new HashMap<>();
        for (String[] r : journal) {
            switch (r[1]) {
                case "BEGIN": frameMono = Long.parseLong(r[4]); afterCommit = false; break;
                case "COMMIT": lastFrame = r[5]; afterCommit = true; break;
                case "FAST": {
                    require(!stopped, "a FAST row after STOP");
                    require(afterCommit && r[5].equals(lastFrame), "a FAST row not right after its frame's COMMIT: frame " + r[5] + " after " + lastFrame);
                    long mono = Long.parseLong(r[4]);
                    require(mono <= frameMono && frameMono - mono <= 5000, "a FAST row outside its frame's 5 s: " + mono + " for " + frameMono);
                    require(r[11].equals(r[4]) && r[14].startsWith("asked="), "a FAST row's clocks: " + String.join(",", r));
                    if (!r[6].equals("speed_kmh")) pairs.merge(r[4], 1, Integer::sum);
                    break;
                }
                case "STOP": stopped = true; afterCommit = false; break;
                default: afterCommit = false;
            }
        }
        require(stopped, "the journal ends with STOP");
        for (Map.Entry<String, Integer> e : pairs.entrySet()) require(e.getValue() == 2, "voltage and current in pairs at " + e.getKey());
    }

    /** A copy of the ride without its FAST rows, labelled "(2.0.8)": the same ride as 2.0.8 records it. */
    private String copyWithoutFast(String id) throws Exception {
        String copy = UUID.randomUUID().toString();
        File from = new File(getTargetContext().getFilesDir(), "rides/" + id + ".csv"), to = new File(from.getParentFile(), copy + ".csv");
        StringBuilder out = new StringBuilder();
        for (String line : new String(Files.readAllBytes(from.toPath()), StandardCharsets.UTF_8).split("\n", -1)) {
            if (line.startsWith("1,FAST,")) continue;
            if (line.startsWith("1,START,")) line = line.replace("Faster readings ride", "Faster readings ride (2.0.8)");
            out.append(line).append('\n');
        }
        String text = out.toString();
        if (text.endsWith("\n\n")) text = text.substring(0, text.length() - 1);
        made.add(copy);
        Files.write(to.toPath(), text.getBytes(StandardCharsets.UTF_8));
        return copy;
    }

    /** Opens the ride's expanded graph, waits for all samples, renders it; the speed line's value count. */
    private int openExpanded(String id, String theme, String name) throws Exception {
        main(() -> call(field(activity, "screen"), "openRide", new Class<?>[]{String.class}, id));
        await(() -> { View p = panel(); return p != null && field(p, "data") != null; }, "ride " + name + " never opened", 20000);
        settle();
        if (name.equals("2-0-9")) {
            String details = texts(root());
            require(details.contains(String.format(Locale.US, "%.1f", fastMax)), "the details show the fast Max " + fastMax + ": " + details);
        }
        View inline = panel();
        main(() -> call(inline, "expand", new Class<?>[0]));
        await(() -> expandedDialog(inline) != null && Boolean.TRUE.equals(field(expandedPanel(inline), "fullDataLoaded")), "the expanded graph never loaded all samples", 20000);
        settle();
        // The cursor opens on the chart's end: every readout (Wheel speed and Power by default) shows a value there, never
        // "—", including the lines a FAST ride draws at reading time (RideChartData's end-of-segment hold, #1053 round 2).
        List<String> readouts = new ArrayList<>();
        main(() -> {
            ViewGroup cells = (ViewGroup) field(expandedPanel(inline), "inspection");
            for (int i = 0; i < cells.getChildCount(); i++) {
                ViewGroup cell = (ViewGroup) cells.getChildAt(i);
                readouts.add(((TextView) cell.getChildAt(0)).getText() + "=" + ((TextView) cell.getChildAt(1)).getText());
            }
        });
        require(readouts.size() >= 2, "the expanded graph opens with its readouts: " + readouts);
        for (String r : readouts) require(!r.endsWith("=\u2014"), "a readout shows a dash when the " + name + " graph opens: " + readouts);
        int values = 0;
        AtomicReference<List<?>> data = new AtomicReference<>();
        main(() -> data.set((List<?>) field(expandedPanel(inline), "data")));
        for (Object s : data.get()) if ("speed_kmh".equals(((RideChartData.Series) s).key)) for (RideChartData.Value v : ((RideChartData.Series) s).values) values++;
        shot("expanded-" + name + "-" + theme);
        main(() -> expandedDialog(inline).dismiss());
        closePages();
        return values;
    }

    /** The Everything export (RideExportEverything) carries every FAST row in scooter.events. */
    private void everything(String id, int fast) throws Exception {
        File out = new File(getTargetContext().getCacheDir(), "fast-everything.json");
        File journal = new File(getTargetContext().getFilesDir(), "rides/" + id + ".csv");
        Class<?> type = Class.forName("com.jjricks.volt.RideExportEverything");
        Class<?> track = Class.forName("com.jjricks.volt.PhoneRideStore$Track");
        Method write = type.getDeclaredMethod("write", File.class, String.class, String.class, File.class, RideStore.Summary.class, File.class, File.class, track);
        write.setAccessible(true);
        write.invoke(null, out, id, "validation", journal, service.rides.get(id), null, null, null);
        String text = new String(Files.readAllBytes(out.toPath()), StandardCharsets.UTF_8);
        int found = 0;
        for (int at = text.indexOf("\"FAST\""); at >= 0; at = text.indexOf("\"FAST\"", at + 1)) found++;
        require(found == fast, "Everything holds every FAST row: " + found + " of " + fast);
        require(out.delete(), "export cleanup");
        note("Everything: " + found + " FAST rows in scooter.events");
    }

    /** A Ride backup (RideArchive) of the ride, the ride removed, the backup restored: the journal comes back byte for byte. */
    @SuppressWarnings("unchecked")
    private void backupRoundTrip(String id) throws Exception {
        File journal = new File(getTargetContext().getFilesDir(), "rides/" + id + ".csv");
        byte[] before = Files.readAllBytes(journal.toPath());
        Class<?> archive = Class.forName("com.jjricks.volt.RideArchive"), storageType = Class.forName("com.jjricks.volt.RideArchive$Storage");
        Object storage = staticCall(Class.forName("com.jjricks.volt.RideBackup"), "storage", new Class<?>[]{Context.class}, getTargetContext());
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        Map<String, String> names = new HashMap<>(); names.put(profileId, "Synthetic fast scooter");
        staticCall(archive, "write", new Class<?>[]{storageType, java.io.OutputStream.class, Map.class}, storage, bytes, names);
        for (String other : new ArrayList<>(made)) if (!other.equals(id)) service.rides.delete(other);
        made.retainAll(Collections.singletonList(id));
        require(service.rides.delete(id) && !journal.exists(), "the ride removed before the restore");
        Object prepared = staticCall(archive, "stage", new Class<?>[]{storageType, java.io.InputStream.class}, storage, new ByteArrayInputStream(bytes.toByteArray()));
        Map<String, String> mappings = new HashMap<>(); mappings.put(profileId, profileId);
        Object plan = staticCall(archive, "plan", new Class<?>[]{storageType, prepared.getClass(), Map.class}, storage, prepared, mappings);
        staticCall(archive, "apply", new Class<?>[]{storageType, plan.getClass()}, storage, plan);
        require(journal.isFile() && Arrays.equals(before, Files.readAllBytes(journal.toPath())), "the restored journal is byte for byte the saved one");
        note("Ride backup: " + bytes.size() + " bytes, restored byte for byte");
    }

    /** A short ride with FAST rows, stopped through the service's Stop, is discarded and held; Undo brings it back whole. */
    private void undo() throws Exception {
        String id = record("Short faster ride", SHORT_SECONDS, true);
        File journal = new File(getTargetContext().getFilesDir(), "rides/" + id + ".csv");
        require(service.rides.lastStopDiscarded() && !journal.exists() && id.equals(service.undoOffer()), "the short ride is discarded with Undo offered");
        AtomicReference<Boolean> back = new AtomicReference<>();
        main(() -> back.set(service.undoShortRide(id)));
        require(Boolean.TRUE.equals(back.get()) && journal.isFile(), "Undo brings the short ride back");
        List<String[]> restored = rows(id);
        checkPlacement(restored);
        require(count(restored, "FAST") >= SHORT_SECONDS * 3 && count(restored, "BEGIN") == SHORT_SECONDS,
                "Undo keeps every frame and the FAST rows: " + count(restored, "BEGIN") + " frames, " + count(restored, "FAST") + " FAST");
        note("Undo: " + count(restored, "FAST") + " FAST rows back");
    }

    // ---- Helpers ---------------------------------------------------------------------------------------------------

    private List<String[]> rows(String id) throws Exception {
        List<String[]> out = new ArrayList<>();
        for (String line : new String(Files.readAllBytes(new File(getTargetContext().getFilesDir(), "rides/" + id + ".csv").toPath()), StandardCharsets.UTF_8).split("\n")) {
            String[] r = line.split(",", -1);
            if (r.length == 15 && r[0].equals("1")) out.add(r);
        }
        return out;
    }
    private static int count(List<String[]> rows, String event) { int n = 0; for (String[] r : rows) if (r[1].equals(event)) n++; return n; }

    private void showRides(String theme) throws Exception {
        require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
        SystemClock.sleep(500);
        main(() -> activity.rebuild());
        settle();
        main(() -> call(activity, "select", new Class<?>[]{String.class}, "rides"));
        settle();
        SystemClock.sleep(2500); // the Rides list loads off the main thread
    }

    private void closePages() {
        main(() -> { Object screen = field(activity, "screen"); List<?> dialogs = (List<?>) field(screen, "dialogs");
            for (Object d : new ArrayList<>(dialogs)) ((Dialog) d).dismiss(); });
        settle();
    }

    /** The top window's root (the newest page or dialog). Read directly: await's checks already run on the main thread. */
    private View root() {
        Object screen = field(activity, "screen");
        List<?> dialogs = (List<?>) field(screen, "dialogs");
        return dialogs.isEmpty() ? activity.getWindow().getDecorView() : ((Dialog) dialogs.get(dialogs.size() - 1)).getWindow().getDecorView();
    }
    private View panel() { return panelOf(find(root(), RideChartView.class)); }
    private static View panelOf(View chart) {
        View v = chart;
        while (v != null && !v.getClass().getName().contains("ChartPanel")) v = v.getParent() instanceof View ? (View) v.getParent() : null;
        return v;
    }
    private static AlertDialog expandedDialog(View inlinePanel) { return (AlertDialog) field(inlinePanel, "expandedDialog"); }
    private static View expandedPanel(View inlinePanel) {
        AlertDialog dialog = expandedDialog(inlinePanel);
        return dialog == null ? null : panelOf(find(dialog.getWindow().getDecorView(), RideChartView.class));
    }
    private static View find(View view, Class<?> type) {
        if (view == null) return null;
        if (type.isInstance(view) && view.isShown()) return view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) { View hit = find(((ViewGroup) view).getChildAt(i), type); if (hit != null) return hit; }
        return null;
    }
    private String texts(View view) {
        StringBuilder out = new StringBuilder();
        main(() -> appendTexts(view, out));
        return out.toString();
    }
    private static void appendTexts(View view, StringBuilder out) {
        if (!view.isShown()) return;
        if (view instanceof TextView) out.append(((TextView) view).getText()).append(" | ");
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) appendTexts(((ViewGroup) view).getChildAt(i), out);
    }

    /** Removes what this run made (its rides, the window size) and puts the preference files back as they were (empty). */
    private void cleanup() {
        try {
            if (activity != null) {
                try { if (service.isRecording()) main(() -> service.stopRide()); } catch (Throwable ignored) { }
                for (String id : made) {
                    try { service.rides.delete(id); } catch (Throwable ignored) { }
                    try { service.phoneRides.delete(id); } catch (Throwable ignored) { }
                    try { new File(getTargetContext().getFilesDir(), "rides/" + id + ".csv").delete(); } catch (Throwable ignored) { }
                }
                try { main(() -> service.setSimulation(false)); } catch (Throwable ignored) { }
                main(() -> { activity.finish(); ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); });
                await(activity::isDestroyed, "the Activity did not finish", 8000);
            }
        } catch (Throwable ignored) { }
        try { if (resized) { shell("wm size reset"); shell("wm density reset"); } } catch (Throwable ignored) { }
        // guard() admitted only empty preference files: empty again.
        for (String name : FIXTURE_PREFS) try { prefs(name).edit().clear().commit(); } catch (Throwable ignored) { }
    }

    private void shot(String name) throws Exception {
        waitForIdleSync();
        Bitmap bitmap = getUiAutomation().takeScreenshot();
        if (bitmap == null) throw new AssertionError("screenshot");
        File image = new File(evidence, name + ".png");
        try (FileOutputStream out = new FileOutputStream(image)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); }
        finally { bitmap.recycle(); }
        TextCensus.write(runner(), image);
    }
    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = r.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }
    private void note(String s) { notes.add(s); android.util.Log.i("VoltFastRideRecording", s); }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new AssertionError(message); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(300); waitForIdleSync(); }
    private void main(Runnable task) {
        Throwable[] thrown = new Throwable[1];
        runOnMainSync(() -> { try { task.run(); } catch (Throwable t) { thrown[0] = t; } });
        if (thrown[0] != null) throw new AssertionError(thrown[0].toString(), thrown[0]);
    }
    private void await(BooleanSupplier c, String m, long timeout) {
        long end = SystemClock.uptimeMillis() + timeout;
        while (SystemClock.uptimeMillis() < end) {
            AtomicReference<Boolean> done = new AtomicReference<>(false);
            runOnMainSync(() -> { try { done.set(c.getAsBoolean()); } catch (Throwable ignored) { } });
            if (done.get()) return;
            SystemClock.sleep(50);
        }
        throw new IllegalStateException(m);
    }
    private static Object field(Object target, String name) {
        try { Class<?> t = target.getClass(); while (t != null) { try { Field f = t.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException e) { t = t.getSuperclass(); } } throw new IllegalStateException(name); }
        catch (IllegalAccessException e) { throw new IllegalStateException(e); }
    }
    private static Object call(Object target, String name, Class<?>[] types, Object... values) {
        try { Class<?> t = target.getClass(); while (t != null) { try { Method m = t.getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, values); } catch (NoSuchMethodException e) { t = t.getSuperclass(); } } throw new IllegalStateException(name); }
        catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }
    private static Object staticCall(Class<?> type, String name, Class<?>[] types, Object... values) throws Exception {
        Method m = type.getDeclaredMethod(name, types);
        m.setAccessible(true);
        try { return m.invoke(null, values); }
        catch (java.lang.reflect.InvocationTargetException e) { throw e.getCause() instanceof Exception ? (Exception) e.getCause() : e; }
    }
}
