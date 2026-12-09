package com.jjricks.volt.tests;

import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.ChargeSessionStore;
import com.jjricks.volt.ChargingEstimate;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.PhoneRideStore;
import com.jjricks.volt.RideChartData;
import com.jjricks.volt.RideChartView;
import com.jjricks.volt.RideStore;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * The ride and charge graphs (2.0.5, owner's Nov 23 list). Emulator only, synthetic data, a fresh install.
 *
 * -e part ride: a ten-minute ride with power, speed, battery, an odometer and a phone journal (GPS and barometer), its
 * graph showing Power, Wheel speed, Battery %, Elevation and Distance (each line the app offers of those). Checks that
 * every chosen line's value axis shows without dragging the axis strip on the unfolded Fold, inline and expanded, and at
 * least three on a phone; and that the expanded graph fills its page down to Done, with no empty band above it. -e size
 * phone (1080x2400) or fold (2074x2153), both at 420 dpi; dark and light.
 *
 * The ride's battery also reads 30 °C rising to 44 °C: after those checks the graph shows Power and Battery temperature
 * (2.0.8, off unless chosen), the temperature line in °C with data, before Distance, and the cursor reads it. Last,
 * from the saved index (whose preview keeps no temperatures, so choosing the line reads the journal off the UI thread),
 * the comparison opened over the ride's graph (the wide pane unfolded, its details page on a phone) cancels that read and
 * drops its result, and closing the comparison reads again (#969 round 3). Before it's chosen, that ride's Battery
 * temperature chip doesn't say "no data": the ride recorded temperatures, read once chosen.
 *
 * -e part live (2.0.8): a 40-minute ride still recording (-e minutes for another length), as the Ride page's live chart
 * shows it. The chart's preview thins to points 4 s apart past 20 minutes; checks that none of them stands alone as a
 * dot (the chart's own rule, read from the drawn chart), so the line is whole. Then, on the same chart and data, it puts
 * back the rule older builds drew with (a break at any 3.5 s between points; this ride has no recorded gaps, so that is
 * the whole difference) and checks that most points stand alone, with a screenshot of each ("before" and "after").
 *
 * -e part loading (2.0.8): 250 saved rides (-e rides) of 20 minutes each read cold, with no saved index. The Ride page,
 * then All rides (two panes on the unfolded Fold): under the placeholder rows, nothing for 1.5 s, then "Reading rides… N
 * of M"; the count never goes back and changes at most about four times a second on average; its room never changes height; the
 * rows still say "Loading rides…" to TalkBack, with the line as their value; and the list arrives once read.
 *
 * -e part warnings (2.0.8): Scooter warning codes in ride details. Three rides: one where the scooter sent code 36 for
 * 4 s, one with the mockup's four (14 for 2 s, 36 for 1 s, 36 again for 4 s, 22 still showing at the end) and one with
 * none. Checks the section sits right under Battery &amp; energy (before Electrical energy), one row per occurrence worded
 * "Code N" with the start time to the second in the rider's time format and the duration or "to the end", the footnote,
 * and nothing at all on the ride without a code; 12-hour in dark and light with a screenshot of each, then the 24-hour clock.
 * A fourth ride flaps code 36 130 times: 100 rows, then "30 more codes not listed" (#992 round 1, F04). Last, from the
 * saved index (which keeps no codes, so details reads them off the UI thread, each read held 8 s here): opening three
 * rides in turn (on a phone the second over the first, so a page covers it; unfolded, each replaces the pane) cancels
 * the reads of the rides left, and Expand on the last loads the full graph while that ride's own read still runs, so
 * it never waits behind a codes read; then its codes arrive, and reopening it reads nothing again (#992 round 1, F05).
 *
 * -e part charge: a charge recording whose saved estimates name the estimator's real (long) version, from a personal
 * curve learned from four charges with an 80% limit. Checks that the cursor's estimate detail, inline and expanded,
 * stays inside its row: no line wider than the row, none clipped, no word broken, and the full detail still its spoken
 * text. Phone size, dark and light, at system font scale 1.0 and 1.3.
 */
public final class RideChartsValidation extends ValidationInstrumentation {
    private static final String PKG = "com.jjricks.volt";
    private static final long WALL = 1_791_835_200_000L;
    private static final int SECONDS = 600;
    private static final String[] FIXTURE_PREFS = {"app_settings", "profiles", "scooter", OnboardingScreen.PREFS};
    private Bundle args;
    private MainActivity activity;
    private ScooterService service;
    private String profileId, size, rideId, chargeId, fontWas;
    private File evidence, indexDir, warningIndex;
    private RideStore store;
    private final List<String> notes = new ArrayList<>();
    private int assertions;
    private boolean resized, fontSet;

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }

    @Override public void onStart() {
        Bundle result = new Bundle();
        String part = args.getString("part", "ride");
        size = args.getString("size", "phone");
        boolean admitted = false;
        Map<String, Map<String, ?>> before = snapshot();
        try {
            require(part.equals("ride") || part.equals("charge") || part.equals("live") || part.equals("loading") || part.equals("warnings"),
                    "Use -e part ride, live, loading, warnings or charge");
            require(size.equals("phone") || size.equals("fold"), "Use -e size phone or fold");
            guard();
            admitted = true;
            evidence = new File(getTargetContext().getExternalFilesDir(null), "ride-charts-" + part + "-" + size);
            require(evidence.isDirectory() || evidence.mkdirs(), "evidence folder");
            resized = true;
            shell("wm density 420");
            shell(size.equals("fold") ? "wm size 2074x2153" : "wm size 1080x2400");
            require(prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putBoolean("developer_options", true).putString("units", "mi").putString("theme", "dark")
                    .putString("time_format", "24h").commit(), "settings");
            main(() -> {
                OnboardingScreen.markDone(getTargetContext());
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic chart scooter", "0F1E2D3C4B5A", 0);
                p.serial = "X2538-SYNTHETIC"; profiles.update(p);
                profileId = p.id;
            });
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && activity.getWindow().getDecorView().getWidth() > 0, "launch", 10000);
            service = activity.service();
            settle();
            if (part.equals("ride")) ride(); else if (part.equals("live")) live(); else if (part.equals("loading")) loading();
            else if (part.equals("warnings")) warnings(); else charge();
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL");
            result.putString("error", android.util.Log.getStackTraceString(error));
            try { if (evidence != null) shot("failure"); } catch (Throwable ignored) { }
        } finally {
            result.putInt("assertions", assertions);
            if (evidence != null) try { java.nio.file.Files.write(new File(evidence, "notes.txt").toPath(), notes); } catch (Exception ignored) { }
            if (admitted) cleanup(before);
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    /** Runs only on an emulator with a fresh install: no scooter, no setup state, no settings, no rides or charges. */
    private void guard() {
        String hw = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hw.contains("ranchu") || hw.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "emulator only");
        for (String name : FIXTURE_PREFS) require(prefs(name).getAll().isEmpty(), "Refusing existing " + name + "; use a fresh install");
        for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) {
            String[] found = new File(getTargetContext().getFilesDir(), folder).list();
            require(found == null || found.length == 0, "Refusing existing " + folder + "; use a fresh install");
        }
    }

    // ---- Ride graph -------------------------------------------------------------------------------------------------

    /** The lines the graph is set to show, when the app offers them: the owner's four, then distance. */
    private static final List<String> CHOSEN = Arrays.asList("power_w", "speed_kmh", "battery_percent", "elevation", RideChartData.DISTANCE_KEY);

    private void ride() throws Exception {
        store = new RideStore(new File(getTargetContext().getFilesDir(), "rides"));
        rideId = seedRide();
        main(() -> {
            setField(service, "rides", store);
            service.settings.edit().putStringSet("ride_chart_series", new LinkedHashSet<>(CHOSEN)).commit();
        });
        for (String theme : new String[]{"dark", "light"}) {
            openRide(theme);
            List<RideChartData.Series> data = data(panel());
            int offered = 0;
            for (RideChartData.Series s : data) if (CHOSEN.contains(s.key)) offered++;
            require(offered >= 4, "the graph offers " + offered + " of the chosen lines: " + keys(data));
            note(theme + ": lines offered " + keys(data));
            // The distance line (2.0.5): last, drawn by the ride's odometer, so named plainly, and read in miles.
            require(offered == 5 && data.get(data.size() - 1).key.equals(RideChartData.DISTANCE_KEY) && data.get(data.size() - 1).displayLabel().equals("Distance")
                    && data.get(data.size() - 1).unit.equals("mi") && data.get(data.size() - 1).available(), "the distance line: " + keys(data) + " " + data.get(data.size() - 1).displayLabel());
            inspect(chart(panel()), 312_000);
            require(texts(panel()).contains("Distance") && texts(panel()).contains(" mi"), "the cursor reads the ride's distance: " + texts(panel()));
            int[] inline = axesShown(chart(panel()));
            note(theme + " inline: " + inline[0] + " of " + inline[1] + " axes shown, strip " + inline[2] + " px of chart " + inline[3] + " px");
            require(inline[1] == offered, "every chosen line has its own axis: " + inline[1] + " for " + offered);
            if (size.equals("fold")) require(inline[0] == inline[1], "unfolded, the detail pane's graph shows every axis: " + inline[0] + " of " + inline[1]);
            else require(inline[0] >= 3, "a phone's graph shows at least three axes: " + inline[0] + " of " + inline[1]);
            shotChart("inline-" + theme);

            View inlinePanel = panel();
            main(() -> call(inlinePanel, "expand", new Class<?>[0]));
            await(() -> expandedDialog(inlinePanel) != null && Boolean.TRUE.equals(field(expandedPanel(inlinePanel), "fullDataLoaded")), "the expanded graph never loaded", 20000);
            settle();
            View expanded = expandedPanel(inlinePanel);
            inspect(chart(expanded), 312_000);
            int[] full = axesShown(chart(expanded));
            note(theme + " expanded: " + full[0] + " of " + full[1] + " axes shown, strip " + full[2] + " px of chart " + full[3] + " px");
            if (size.equals("fold")) require(full[0] == full[1], "unfolded, the expanded graph shows every axis: " + full[0] + " of " + full[1]);
            else require(full[0] >= 3, "a phone's expanded graph shows at least three axes: " + full[0] + " of " + full[1]);
            int band = bandAboveDone(inlinePanel);
            note(theme + " expanded: " + band + " px between the graph's card and Done");
            require(band <= dp(24), "an empty band above Done: " + band + " px (" + band / density() + " dp)");
            shot("expanded-" + theme);
            main(() -> expandedDialog(inlinePanel).dismiss());
            settle();
            temperature(theme);
        }
        covered("dark");
    }

    /**
     * #969 round 3: a graph under the comparison reads no temperatures. A second copy of the ride makes two to compare;
     * a store started from the saved index gives the ride's preview without temperatures. Choosing Battery temperature
     * starts the read; the comparison, opened before that read can land (the main thread is held), cancels it, and its
     * result is dropped; closing the comparison reads again and the line has data.
     */
    @SuppressWarnings("unchecked")
    private void covered(String theme) throws Exception {
        File folder = new File(getTargetContext().getFilesDir(), "rides");
        File journal = null;
        for (File f : folder.listFiles()) if (f.getName().startsWith(rideId)) journal = f;
        require(journal != null, "the seeded journal");
        String other = java.util.UUID.randomUUID().toString(), copy = other + journal.getName().substring(rideId.length());
        loadingIds.add(copy);
        java.nio.file.Files.copy(journal.toPath(), new File(folder, copy).toPath());
        indexDir = new File(getTargetContext().getFilesDir(), "ride-charts-index");
        call(new RideStore(folder, false, indexDir), "flushIndex", new Class<?>[0]);
        RideStore cold = new RideStore(folder, true, indexDir);
        call(cold, "flushIndex", new Class<?>[0]);
        store = cold;
        Object kept = service.settings.getStringSet("ride_chart_series", null);
        // Ride details' warning codes read (#992) replays this ride's journal, which would cache its temperatures too, so
        // the graph would need no read: here those reads fail at once, leaving the index's preview as this step needs.
        replayHook(() -> {
            for (StackTraceElement frame : Thread.currentThread().getStackTrace())
                if (frame.getClassName().contains("$WarningSection")) throw new IllegalStateException("no warning codes read in this step");
        });
        main(() -> { setField(service, "rides", cold); service.settings.edit().putStringSet("ride_chart_series", new LinkedHashSet<>(Arrays.asList("power_w"))).commit(); });
        openRide(theme);
        View inline = panel();
        require(field(inline, "temperatureLoad") == null && field(inline, "temperaturePoints") == null, "no read while the line isn't chosen");
        AtomicReference<String> during = new AtomicReference<>();
        main(() -> {
            View toggle = choice(inline, "Battery temperature");
            boolean found = toggle != null && !((TextView) toggle).getText().toString().contains("no data");
            if (found) toggle.performClick();
            boolean started = field(inline, "temperatureLoad") != null;
            Object screen = field(activity, "screen");
            java.util.Set<String> selected = (java.util.Set<String>) field(screen, "selected");
            selected.clear(); selected.add(rideId); selected.add(other);
            call(screen, "showComparison", new Class<?>[0]);
            AlertDialog comparison = (AlertDialog) field(screen, "comparisonDialog");
            during.set("chip " + found + ", read started " + started + ", comparison shown " + (comparison != null && comparison.isShowing())
                    + ", read cancelled " + (field(inline, "temperatureLoad") == null));
        });
        note(theme + " covered: " + during.get());
        require(during.get().equals("chip true, read started true, comparison shown true, read cancelled true"),
                "unread, the chip offers the line with data (no \"no data\"); choosing it starts the read, and the comparison over the graph cancels it: " + during.get());
        SystemClock.sleep(1500);
        settle();
        require(field(inline, "temperatureLoad") == null && field(inline, "temperaturePoints") == null, "under the comparison no read runs, and the cancelled one's result is dropped");
        shot("covered-" + theme);
        main(() -> ((AlertDialog) field(field(activity, "screen"), "comparisonDialog")).dismiss());
        await(() -> field(inline, "temperaturePoints") != null, "the comparison closed, but the read never started again", 15000);
        settle();
        RideChartData.Series line = null;
        for (RideChartData.Series s : data(inline)) if (s.key.equals(RideChartData.TEMPERATURE_KEY)) line = s;
        require(line != null && line.available(), "uncovered, the line has its temperatures");
        note(theme + " uncovered: the read ran again, Battery temperature " + line.min + "–" + line.max + " " + line.unit);
        java.util.Set<String> back = (java.util.Set<String>) kept;
        main(() -> service.settings.edit().putStringSet("ride_chart_series", new LinkedHashSet<>(back)).commit());
        replayHook(null);
    }
    /** Sets RideStore's test hook, run at the start of each journal replay (null: none). */
    private static void replayHook(Runnable hook) throws Exception {
        Field field = RideStore.class.getDeclaredField("replayHook");
        field.setAccessible(true);
        field.set(null, hook);
    }
    /** The series chip in panel whose text starts with label. */
    private static View choice(View panel, String label) {
        View choices = (View) field(panel, "choices");
        if (!(choices instanceof ViewGroup)) return null;
        for (int i = 0; i < ((ViewGroup) choices).getChildCount(); i++) {
            View chip = ((ViewGroup) choices).getChildAt(i);
            if (chip instanceof TextView && ((TextView) chip).getText().toString().contains(label)) return chip;
        }
        return null;
    }

    /** Battery temperature (2.0.8): offered after GPS accuracy and before Distance, off until chosen; chosen, it draws in °C. */
    private void temperature(String theme) throws Exception {
        List<RideChartData.Series> offered = data(panel());
        int at = -1;
        for (int i = 0; i < offered.size(); i++) if (offered.get(i).key.equals(RideChartData.TEMPERATURE_KEY)) at = i;
        require(at >= 0 && at == offered.size() - 2, "Battery temperature comes just before Distance: " + keys(offered));
        require(!RideChartData.defaults().contains(RideChartData.TEMPERATURE_KEY), "off unless chosen");
        RideChartData.Series line = offered.get(at);
        require(line.available() && line.unit.equals("°C") && line.displayLabel().equals("Battery temperature"), "the line: " + line.displayLabel() + " " + line.unit);
        require(line.min <= 30 && line.max >= 44, "its scale holds 30–44 °C: " + line.min + "–" + line.max);
        Object kept = service.settings.getStringSet("ride_chart_series", null);
        main(() -> service.settings.edit().putStringSet("ride_chart_series", new LinkedHashSet<>(Arrays.asList("power_w", RideChartData.TEMPERATURE_KEY))).commit());
        openRide(theme);
        inspect(chart(panel()), 312_000);
        String shown = texts(panel());
        require(shown.contains("Battery temperature") && shown.contains("°C"), "the cursor reads the battery's temperature: " + shown);
        note(theme + " temperature: " + shown);
        shotChart("temperature-" + theme);
        @SuppressWarnings("unchecked") java.util.Set<String> back = (java.util.Set<String>) kept;
        main(() -> service.settings.edit().putStringSet("ride_chart_series", new LinkedHashSet<>(back)).commit());
    }

    // ---- The live chart on a long ride (2.0.8) ----------------------------------------------------------------------

    private void live() throws Exception {
        int minutes = Integer.parseInt(args.getString("minutes", "40"));
        store = new RideStore(new File(getTargetContext().getFilesDir(), "rides"));
        // Ending now, so the card reads as a ride in progress; the readings' own clock starts at 1 s.
        long seconds = minutes * 60L, wall = System.currentTimeMillis() - seconds * 1000L;
        rideId = store.start(profileId, "Long live ride", wall, 1000);
        for (int t = 0; t < seconds; t++) {
            long mono = 1000 + t * 1000L;
            Map<String, RideStore.Sample> row = new java.util.LinkedHashMap<>();
            double kmh = t < 10 ? t * 2 : 21 + 6 * Math.sin(t / 40.0);
            row.put("voltage_v", new RideStore.Sample(52 - t * 0.001 - kmh * 0.03, "", "V", 0x72, mono));
            row.put("current_a", new RideStore.Sample(3 + kmh * 0.5 + 4 * Math.sin(t / 25.0), "", "A", 0x72, mono));
            row.put("speed_kmh", new RideStore.Sample(kmh, mono));
            row.put("battery_percent", new RideStore.Sample(Math.floor(90 - t / 60.0), mono));
            store.sample(wall + t * 1000L, mono, row);
        }
        main(() -> setField(service, "rides", store));
        for (String theme : new String[]{"dark", "light"}) {
            require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
            SystemClock.sleep(500);
            main(() -> activity.rebuild());
            settle();
            main(() -> call(activity, "select", new Class<?>[]{String.class}, "rides"));
            settle();
            await(() -> { Object c = liveChart(); return c != null && (Integer) call(c, "pointCount", new Class<?>[0]) > 0; }, "the live chart never drew", 10000);
            SystemClock.sleep(1500);
            int[] drawn = liveDots();
            note(theme + " live " + minutes + " min: " + drawn[0] + " points, " + drawn[1] + " standing alone as dots, " + drawn[2]
                    + " runs, closest points " + drawn[3] + " ms apart, gap rule " + drawn[4] + " ms");
            // 2400 samples: the preview has just halved to about 300 points, 8 s apart.
            require(drawn[0] >= 250, "the preview's points are drawn: " + drawn[0]);
            require(drawn[1] == 0, drawn[1] + " of " + drawn[0] + " points stand alone as dots");
            require(drawn[2] <= 2, "the line is whole (a service heartbeat may add one break at the end): " + drawn[2] + " runs");
            main(() -> { View c = (View) liveChart(); c.requestRectangleOnScreen(new Rect(0, -dp(220), c.getWidth(), c.getHeight()), true); });
            settle();
            shot("live-" + theme + "-after");
            // Before: the 3.5 s rule older builds drew with, on the same chart.
            main(() -> call(liveChart(), "setGapThresholdMs", new Class<?>[]{long.class}, 3500L));
            settle();
            int[] old = liveDots();
            note(theme + " live, older builds' 3.5 s rule: " + old[1] + " of " + old[0] + " points standing alone as dots, " + old[2] + " runs");
            require(old[1] > old[0] / 2, "the old rule's dots (the bug this fixes): " + old[1] + " of " + old[0]);
            shot("live-" + theme + "-before-3.5s-rule");
            main(() -> call(liveChart(), "setGapThresholdMs", new Class<?>[]{long.class}, Long.MAX_VALUE));
            settle();
        }
    }

    private Object liveChart() { return field(field(activity, "screen"), "liveChart"); }

    /** {points, points standing alone, runs, closest points' spacing, gap rule}: the drawn chart's own fields and rule. */
    private int[] liveDots() {
        AtomicReference<int[]> out = new AtomicReference<>();
        main(() -> {
            Object chart = liveChart();
            List<?> points = (List<?>) field(chart, "points");
            long rule = (Long) field(chart, "gapThresholdMs");
            int alone = 0, runs = 0; long closest = Long.MAX_VALUE;
            for (int i = 0; i < points.size(); i++) {
                long at = (Long) field(points.get(i), "millis");
                boolean before = i == 0 || (Boolean) field(points.get(i), "gapBefore") || at - (Long) field(points.get(i - 1), "millis") > rule;
                boolean after = i == points.size() - 1 || (Boolean) field(points.get(i + 1), "gapBefore") || (Long) field(points.get(i + 1), "millis") - at > rule;
                if (before) runs++;
                if (before && after && points.size() > 1) alone++;
                if (i > 0) closest = Math.min(closest, at - (Long) field(points.get(i - 1), "millis"));
            }
            out.set(new int[]{points.size(), alone, runs, (int) Math.min(Integer.MAX_VALUE, closest), (int) Math.min(Integer.MAX_VALUE, rule)});
        });
        return out.get();
    }

    // ---- "Reading rides… N of M" (2.0.8) -----------------------------------------------------------------------------

    private void loading() throws Exception {
        int rides = Integer.parseInt(args.getString("rides", "250"));
        File folder = new File(getTargetContext().getFilesDir(), "rides");
        // One 20-minute ride, then copies of its journal under new ids: each is replayed in full on a cold read.
        RideStore seeding = new RideStore(folder);
        String first = seeding.start(profileId, "Read me", WALL, 1000);
        for (int t = 0; t < 1200; t++) {
            long mono = 1000 + t * 1000L;
            Map<String, RideStore.Sample> row = new java.util.LinkedHashMap<>();
            row.put("voltage_v", new RideStore.Sample(50.0 - t * 0.002, "", "V", 0x72, mono));
            row.put("current_a", new RideStore.Sample(8 + 3 * Math.sin(t / 30.0), "", "A", 0x72, mono));
            row.put("speed_kmh", new RideStore.Sample(20 + 4 * Math.sin(t / 50.0), mono));
            row.put("battery_percent", new RideStore.Sample(Math.floor(90 - t / 60.0), mono));
            row.put("temperature_c", new RideStore.Sample(30.0, mono));
            seeding.sample(WALL + t * 1000L, mono, row);
        }
        seeding.stop(WALL + 1_200_000L, 1_201_000L);
        File journal = null;
        for (File f : folder.listFiles()) if (f.getName().startsWith(first)) journal = f;
        require(journal != null, "the seeded journal");
        byte[] bytes = java.nio.file.Files.readAllBytes(journal.toPath());
        String suffix = journal.getName().substring(first.length());
        for (int i = 1; i < rides; i++) java.nio.file.Files.write(new File(folder, java.util.UUID.randomUUID() + suffix).toPath(), bytes);
        loadingIds.addAll(Arrays.asList(folder.list()));
        note("seeded " + rides + " rides of " + bytes.length + " bytes");
        for (String theme : new String[]{"dark", "light"})
            for (String page : new String[]{"ride", ALL_RIDES}) watchLoading(theme, page, folder, rides);
    }
    private final List<String> loadingIds = new ArrayList<>();
    private static final String ALL_RIDES = "ride.rides";

    /** Opens page with a cold store (no cache, no index) and watches the placeholder rows' line until the list arrives. */
    private void watchLoading(String theme, String page, File folder, int rides) throws Exception {
        require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
        SystemClock.sleep(300);
        RideStore cold = new RideStore(folder, true, null);
        store = cold;
        main(() -> { setField(service, "rides", cold); activity.rebuild(); });
        settle();
        long opened = SystemClock.uptimeMillis();
        if (page.equals("ride")) main(() -> call(activity, "select", new Class<?>[]{String.class}, "rides"));
        else HubTestPages.reach(this, activity, page);
        List<String> seen = new ArrayList<>(); List<Long> changes = new ArrayList<>();
        String last = null, label = null, value = null; int roomHeight = -1; boolean roomSteady = true, shotTaken = false, wide = false;
        long firstShown = -1, started = -1, shownUntil = -1, polled = -1, poll = 0;
        while (SystemClock.uptimeMillis() - opened < 120_000) {
            AtomicReference<Object[]> probe = new AtomicReference<>();
            main(() -> { try {
                Object screen = HubTestPages.part(activity, "RidesScreen");
                Object line = field(screen, "loadingLine"), room = field(screen, "loadingRoom"), progress = field(screen, "listProgress");
                boolean loaded = (Boolean) field(screen, "historyLoaded");
                String text = line == null ? null : String.valueOf(((TextView) line).getText());
                int height = room == null ? -1 : ((View) room).getHeight();
                String spoken = null, state = null;
                if (line != null) {
                    View rows = (View) ((ViewGroup) ((View) room).getParent()).getChildAt(((ViewGroup) ((View) room).getParent()).indexOfChild((View) room) - 1);
                    android.view.accessibility.AccessibilityNodeInfo info = rows.createAccessibilityNodeInfo();
                    spoken = String.valueOf(info.getContentDescription());
                    state = Build.VERSION.SDK_INT >= 30 && info.getStateDescription() != null ? info.getStateDescription().toString() : "";
                }
                long since = progress == null ? -1 : (Long) field(progress, "startedMs");
                probe.set(new Object[]{loaded, text, height, spoken, state, since, field(screen, "wide")});
            } catch (RuntimeException notYetRides) { probe.set(null); } });
            Object[] p = probe.get();
            if (p == null) { SystemClock.sleep(40); continue; }
            long now = SystemClock.uptimeMillis();
            // The longest wait between two reads of the line: when it first showed or last changed is known only that closely.
            if (polled >= 0) poll = Math.max(poll, now - polled);
            polled = now;
            wide = Boolean.TRUE.equals(p[6]);
            if ((Long) p[5] > 0) started = (Long) p[5];
            if ((Boolean) p[0] && p[1] == null) break;
            String text = (String) p[1];
            if (text == null) { SystemClock.sleep(40); continue; }
            if ((Integer) p[2] > 0) { if (roomHeight < 0) roomHeight = (Integer) p[2]; else if (roomHeight != (Integer) p[2]) roomSteady = false; }
            if (!text.equals(last)) {
                last = text; seen.add(text); changes.add(now);
                if (!text.isEmpty() && firstShown < 0) firstShown = now;
            }
            label = (String) p[3]; if (!text.isEmpty()) { value = (String) p[4]; shownUntil = now; }
            if (!text.isEmpty() && !shotTaken && now - firstShown > 600) { shot("loading-" + page.replace('.', '-') + "-" + theme); shotTaken = true; }
            SystemClock.sleep(40);
        }
        note(theme + " " + page + (wide ? " (two panes)" : "") + ": shown after " + (firstShown < 0 ? "never" : (firstShown - started) + " ms") + "; " + seen.size()
                + " changes " + seen + "; room " + roomHeight + " px" + (roomSteady ? "" : " (moved)") + "; TalkBack " + label + " / " + value);
        require(started > 0, "the load started");
        require(firstShown > 0, "the line showed (the load took longer than 1.5 s)");
        require(firstShown - started >= 1500 - 50, "not before 1.5 s: " + (firstShown - started) + " ms");
        require(roomSteady && roomHeight > 0, "its room is kept from the start and never moves");
        int previous = -1, shownTexts = 0;
        for (int i = 0; i < seen.size(); i++) {
            String text = seen.get(i);
            if (text.isEmpty()) continue;
            java.util.regex.Matcher m = java.util.regex.Pattern.compile("^Reading rides… (\\d+) of (\\d+)$").matcher(text);
            require(m.matches(), "the words: " + text);
            require(Integer.parseInt(m.group(2)) == rides, "of every ride: " + text);
            int count = Integer.parseInt(m.group(1));
            require(count >= previous, "the count never goes back: " + seen);
            previous = count; shownTexts++;
        }
        // On average (the line's 250 ms tick): one short gap on a busy emulator's main thread is no fault (#969 kit run 3).
        // The span is measured from the first read that saw the line, which can come up to one poll after it showed, so
        // one poll interval is slack too (#969 round 3).
        long shownFor = shownUntil - firstShown;
        require(shownTexts * 250L <= shownFor + 250 + poll, "at most about four changes a second on average: " + shownTexts + " texts in "
                + shownFor + " ms (polled at most " + poll + " ms apart)");
        require("Loading rides…".equals(label), "TalkBack keeps Loading rides…: " + label);
        if (Build.VERSION.SDK_INT >= 30) require(value != null && value.startsWith("Reading rides… "), "with the line as its value: " + value);
        if (page.equals(ALL_RIDES) && size.equals("fold")) require(wide, "All rides on the unfolded Fold shows two panes");
        await(() -> (Boolean) field(HubTestPages.part(activity, "RidesScreen"), "historyLoaded"), "the list never arrived", 60_000);
    }

    // ---- Scooter warning codes (2.0.8) -------------------------------------------------------------------------------

    private void warnings() throws Exception {
        store = new RideStore(new File(getTargetContext().getFilesDir(), "rides"));
        // {code, first second, seconds}; seconds -1: still showing when the recording stopped.
        String one = seedWarnings("One code", WALL, new int[][]{{36, 300, 4}});
        String four = seedWarnings("Four codes", WALL + 86_400_000L, new int[][]{{14, 5, 2}, {36, 200, 1}, {36, 400, 4}, {22, 404, -1}});
        String none = seedWarnings("No codes", WALL + 2 * 86_400_000L, new int[0][]);
        main(() -> setField(service, "rides", store));
        require(prefs("app_settings").edit().putString("time_format", "12h").commit(), "12-hour clock");
        for (String theme : new String[]{"dark", "light"}) {
            checkWarnings(theme, one, new String[][]{{"Code 36", clock(WALL + 300_000) + " · 4s"}}, "one-code-" + theme);
            checkWarnings(theme, four, new String[][]{{"Code 14", clock(WALL + 86_400_000L + 5_000) + " · 2s"},
                    {"Code 36", clock(WALL + 86_400_000L + 200_000) + " · 1s"}, {"Code 36", clock(WALL + 86_400_000L + 400_000) + " · 4s"},
                    {"Code 22", clock(WALL + 86_400_000L + 404_000) + " · to the end"}}, "four-codes-" + theme);
            checkWarnings(theme, none, null, "no-codes-" + theme);
        }
        require(prefs("app_settings").edit().putString("time_format", "24h").commit(), "24-hour clock");
        String c24 = clock(WALL + 300_000);
        require(!c24.contains("M"), "a 24-hour time: " + c24);
        checkWarnings("dark", one, new String[][]{{"Code 36", c24 + " · 4s"}}, null);
        require(prefs("app_settings").edit().putString("time_format", "12h").commit(), "12-hour clock");
        // F04: 130 occurrences (1 s on, 2 s off); details lists the first 100 and says how many more.
        int[][] flaps = new int[130][];
        for (int k = 0; k < flaps.length; k++) flaps[k] = new int[]{36, 3 * k, 1};
        String flapping = seedWarnings("Flapping", WALL + 3 * 86_400_000L, flaps);
        omitted(flapping);
        fromIndex(one, none, four, new String[][]{{"Code 14", clock(WALL + 86_400_000L + 5_000) + " · 2s"},
                {"Code 36", clock(WALL + 86_400_000L + 200_000) + " · 1s"}, {"Code 36", clock(WALL + 86_400_000L + 400_000) + " · 4s"},
                {"Code 22", clock(WALL + 86_400_000L + 404_000) + " · to the end"}});
    }

    /** F04: the flapping ride's section ends its 100 rows with the count left out, before the footnote. */
    private void omitted(String id) throws Exception {
        showRides("dark");
        main(() -> call(field(activity, "screen"), "openRide", new Class<?>[]{String.class}, id));
        await(() -> warningSection(id) != null && ((ViewGroup) warningSection(id)).getChildCount() > 0, "the flapping ride's codes never showed", 15000);
        settle();
        View section = warningSection(id);
        String shown = texts(section);
        int rows = shown.split("Code 36", -1).length - 1;
        note("omitted: " + rows + " rows, ends " + shown.substring(Math.max(0, shown.length() - 140)));
        require(rows == 100, "100 rows listed: " + rows);
        require(shown.endsWith(" | 30 more codes not listed | The number the scooter sent, when it showed and for how long. Volt doesn't know what each number means. | "),
                "the line saying 30 more were left out, before the footnote: " + shown.substring(Math.max(0, shown.length() - 200)));
        main(() -> {
            View last = ((ViewGroup) section).getChildAt(((ViewGroup) section).getChildCount() - 1);
            last.requestRectangleOnScreen(new Rect(0, -dp(240), last.getWidth(), last.getHeight() + dp(40)), true);
        });
        settle();
        shot("omitted-dark");
        closePages();
    }

    /**
     * F05: rides from the saved index. Each codes read (on its own thread) is held 8 s; three rides opened in turn leave
     * the first two reads cancelled, Expand on the third loads while its read still runs, the read then lands, and
     * reopening the ride reads nothing again.
     */
    private void fromIndex(String first, String second, String third, String[][] thirdRows) throws Exception {
        File folder = new File(getTargetContext().getFilesDir(), "rides");
        File index = new File(getTargetContext().getFilesDir(), "ride-warnings-index");
        require(!index.exists(), "Refusing an existing " + index.getName());
        warningIndex = index; // made by this run from here on: cleanup removes it
        call(new RideStore(folder, false, index), "flushIndex", new Class<?>[0]);
        RideStore cold = new RideStore(folder, true, index);
        call(cold, "flushIndex", new Class<?>[0]);
        store = cold;
        main(() -> setField(service, "rides", cold));
        showRides("dark");
        Object screen = field(activity, "screen");
        // Unfolded, the pane shows a ride already: its codes read (not held) finishes before the count starts.
        await(() -> { for (Object section : (java.util.Set<?>) field(screen, "attachedWarnings")) if (field(section, "load") != null) return false; return true; },
                "a codes read already running never finished", 20000);
        java.util.concurrent.atomic.AtomicInteger started = new java.util.concurrent.atomic.AtomicInteger(), interrupted = new java.util.concurrent.atomic.AtomicInteger();
        replayHook(() -> {
            if (Thread.currentThread() != field(screen, "warningThread")) return;
            started.incrementAndGet();
            try { Thread.sleep(8000); } catch (InterruptedException cancelled) { interrupted.incrementAndGet(); Thread.currentThread().interrupt(); }
        });
        try {
            boolean wide = (Boolean) field(screen, "wide");
            open(first);
            await(() -> started.get() == 1, "the first ride's codes read never started", 15000);
            require(((ViewGroup) warningSection(first)).getChildCount() == 0, "from the index, the codes aren't known yet");
            // A phone opens the second over the first (a page covering it); unfolded, it replaces the pane.
            open(second);
            await(() -> started.get() == 2, "the second ride's codes read never started", 15000);
            await(() -> interrupted.get() == 1, "leaving the first ride never cancelled its read", 5000);
            if (!wide) closePages();
            open(third);
            await(() -> started.get() == 3, "the third ride's codes read never started", 15000);
            await(() -> interrupted.get() == 2, "leaving the second ride never cancelled its read", 5000);
            View inlinePanel = panel();
            View section = warningSection(third);
            require(field(section, "load") != null, "the third ride's read runs");
            long tapped = SystemClock.uptimeMillis();
            main(() -> call(inlinePanel, "expand", new Class<?>[0]));
            await(() -> expandedDialog(inlinePanel) != null && Boolean.TRUE.equals(field(expandedPanel(inlinePanel), "fullDataLoaded")), "the expanded graph never loaded", 20000);
            long loadedIn = SystemClock.uptimeMillis() - tapped;
            AtomicReference<Boolean> stillReading = new AtomicReference<>();
            main(() -> stillReading.set(field(section, "load") != null));
            note((wide ? "unfolded" : "phone") + " from the index: reads started " + started.get() + ", cancelled " + interrupted.get()
                    + "; Expand loaded in " + loadedIn + " ms, the ride's own codes read still running " + stillReading.get());
            require(stillReading.get() && interrupted.get() == 2, "Expand loaded without waiting for a codes read: " + loadedIn + " ms, read running " + stillReading.get());
            main(() -> expandedDialog(inlinePanel).dismiss());
            settle();
            await(() -> ((ViewGroup) section).getChildCount() > 0, "the third ride's codes never arrived", 20000);
            settle();
            require(texts(section).equalsIgnoreCase(expectedWarnings(thirdRows)), "from the index, the codes read: " + texts(section));
            require(started.get() == 3 && interrupted.get() == 2, "nothing else read: " + started.get() + " started, " + interrupted.get() + " cancelled");
            // Reopened: the replay is cached, so the codes show with no read held 8 s.
            if (wide) { open(first); await(() -> started.get() == 4, "the first ride's read never started again", 15000); }
            else closePages();
            long reopened = SystemClock.uptimeMillis();
            open(third);
            await(() -> warningSection(third) != null && ((ViewGroup) warningSection(third)).getChildCount() > 0, "reopened, the codes never showed", 5000);
            long shownIn = SystemClock.uptimeMillis() - reopened;
            note("reopened: codes shown in " + shownIn + " ms, reads started " + started.get());
            require(started.get() == (wide ? 4 : 3) && shownIn < 5000, "reopened, no codes read again: " + started.get() + " reads, " + shownIn + " ms");
            closePages();
        } finally {
            replayHook(null);
        }
    }

    private void showRides(String theme) throws Exception {
        require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
        SystemClock.sleep(500);
        main(() -> activity.rebuild());
        settle();
        main(() -> call(activity, "select", new Class<?>[]{String.class}, "rides"));
        settle();
        SystemClock.sleep(2500); // the Rides list loads off the main thread
    }

    /** Opens a ride (its details page on a phone, the pane unfolded) and waits for its graph and codes section. */
    private void open(String id) throws Exception {
        main(() -> call(field(activity, "screen"), "openRide", new Class<?>[]{String.class}, id));
        await(() -> warningSection(id) != null && panel() != null && field(panel(), "data") != null, "ride " + id.substring(0, 8) + " never opened", 20000);
        settle();
    }

    /** The shown warning codes section of the ride, or null. */
    private View warningSection(String id) {
        AtomicReference<View> out = new AtomicReference<>();
        main(() -> {
            List<View> found = new ArrayList<>();
            View top = root();
            collect(top, "ride_warning_codes", found);
            for (View v : found) if (v.isShown() && id.equals(field(v, "rideId"))) out.set(v);
        });
        return out.get();
    }

    private static void collect(View view, Object tag, List<View> out) {
        if (tag.equals(view.getTag())) out.add(view);
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) collect(((ViewGroup) view).getChildAt(i), tag, out);
    }

    private void closePages() {
        main(() -> { Object screen = field(activity, "screen"); List<?> dialogs = (List<?>) field(screen, "dialogs");
            for (Object d : new ArrayList<>(dialogs)) ((Dialog) d).dismiss(); });
        settle();
    }

    private static String expectedWarnings(String[][] rows) {
        StringBuilder expected = new StringBuilder("SCOOTER WARNING CODES | ");
        for (String[] row : rows) expected.append(row[0]).append(" | ").append(row[1]).append(" | ");
        expected.append("The number the scooter sent, when it showed and for how long. Volt doesn't know what each number means. | ");
        return expected.toString();
    }

    /** The clock to the second, as the rider's time format shows it (DisplayTime, read in the app). */
    private String clock(long wall) {
        return com.jjricks.volt.DisplayTime.clockSeconds(getTargetContext(), prefs("app_settings"), wall)[0];
    }

    /** A ten-minute scooter ride whose warning code reads each {code, first second, seconds} (seconds -1: to the end). */
    private String seedWarnings(String name, long wall, int[][] codes) throws Exception {
        String id = store.start(profileId, name, wall, 1000);
        for (int t = 0; t < SECONDS; t++) {
            long mono = 1000 + t * 1000L;
            int code = 0;
            for (int[] c : codes) if (t >= c[1] && (c[2] < 0 || t < c[1] + c[2])) code = c[0];
            Map<String, RideStore.Sample> row = new java.util.LinkedHashMap<>();
            double kmh = t < 10 ? t * 2 : 20;
            row.put("voltage_v", new RideStore.Sample(52 - t * 0.004, "", "V", 0x72, mono));
            row.put("current_a", new RideStore.Sample(3 + kmh * 0.5, "", "A", 0x72, mono));
            row.put("speed_kmh", new RideStore.Sample(kmh, mono));
            row.put("battery_percent", new RideStore.Sample(Math.floor(84 - t / 45.0), mono));
            row.put("odometer_km", new RideStore.Sample(812.3 + Math.floor(t * 20 / 360.0) / 10, mono));
            row.put("warning_code", new RideStore.Sample((double) code, code == 0 ? "None (0)" : "Code " + code, "", 0x51, mono));
            store.sample(wall + t * 1000L, mono, row);
        }
        store.stop(wall + SECONDS * 1000L, 1000 + SECONDS * 1000L);
        return id;
    }

    /** Opens a ride's details and checks its warning codes section: rows {label, value}, or null for none. */
    private void checkWarnings(String theme, String id, String[][] rows, String shotName) throws Exception {
        require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
        SystemClock.sleep(500);
        main(() -> activity.rebuild());
        settle();
        main(() -> call(activity, "select", new Class<?>[]{String.class}, "rides"));
        settle();
        SystemClock.sleep(2500); // the Rides list loads off the main thread
        main(() -> call(field(activity, "screen"), "openRide", new Class<?>[]{String.class}, id));
        settle();
        await(() -> root().findViewWithTag("ride_warning_codes") != null && panel() != null && field(panel(), "data") != null, "the details never loaded", 15000);
        settle();
        View section = root().findViewWithTag("ride_warning_codes");
        String shown = texts(section);
        note(theme + " " + id.substring(0, 8) + ": " + (shown.isEmpty() ? "(no section)" : shown));
        if (rows == null) {
            AtomicReference<Integer> children = new AtomicReference<>();
            main(() -> children.set(((ViewGroup) section).getChildCount()));
            require(children.get() == 0 && shown.isEmpty(), "a ride without codes shows nothing new: " + shown);
            require(!texts(root()).toUpperCase(Locale.ROOT).contains("SCOOTER WARNING CODES"), "no heading on a ride without codes");
        } else {
            StringBuilder expected = new StringBuilder("SCOOTER WARNING CODES | ");
            for (String[] row : rows) expected.append(row[0]).append(" | ").append(row[1]).append(" | ");
            expected.append("The number the scooter sent, when it showed and for how long. Volt doesn't know what each number means. | ");
            require(shown.equalsIgnoreCase(expected.toString()), "the section reads " + shown + "\n expected " + expected);
            // Right under Battery & energy: after its tiles, before Electrical energy.
            String all = texts(root()).toUpperCase(Locale.ROOT);
            int battery = all.indexOf("BATTERY & ENERGY"), codes = all.indexOf("SCOOTER WARNING CODES"), electrical = all.indexOf("ELECTRICAL ENERGY");
            require(battery >= 0 && battery < codes && codes < electrical, "order: Battery & energy " + battery + ", codes " + codes + ", Electrical energy " + electrical);
            require(all.indexOf("POWER COVERAGE") < codes, "after the Battery & energy tiles");
        }
        if (shotName != null) {
            main(() -> {
                View target = section;
                // The tiles above and the section, as the mockup frames it.
                target.requestRectangleOnScreen(new Rect(0, -dp(360), target.getWidth(), Math.max(target.getHeight(), 1) + dp(200)), true);
            });
            settle();
            shot(shotName);
        }
        main(() -> { Object screen = field(activity, "screen"); List<?> dialogs = (List<?>) field(screen, "dialogs");
            for (Object d : new ArrayList<>(dialogs)) ((Dialog) d).dismiss(); });
        settle();
    }

    /** A ten-minute ride: rolling hills, an odometer in tenths of a km, and a phone journal with GPS and a barometer. */
    private String seedRide() throws Exception {
        String id = store.start(profileId, "Five readings", WALL, 1000);
        double km = 812.3, odometer = km;
        for (int t = 0; t < SECONDS; t++) {
            long mono = 1000 + t * 1000L;
            Map<String, RideStore.Sample> row = new java.util.LinkedHashMap<>();
            double kmh = t < 10 ? t * 2 : 21 + 6 * Math.sin(t / 40.0);
            km += kmh / 3600;
            if (km >= odometer + 0.1) odometer = Math.floor(km * 10) / 10;
            row.put("voltage_v", new RideStore.Sample(52 - t * 0.004 - kmh * 0.03, "", "V", 0x72, mono));
            row.put("current_a", new RideStore.Sample(3 + kmh * 0.5 + 4 * Math.sin(t / 25.0), "", "A", 0x72, mono));
            row.put("speed_kmh", new RideStore.Sample(kmh, mono));
            row.put("battery_percent", new RideStore.Sample(Math.floor(84 - t / 45.0), mono));
            row.put("odometer_km", new RideStore.Sample(odometer, mono));
            row.put("temperature_c", new RideStore.Sample(30 + Math.floor(t / (SECONDS / 14.0)), mono));
            store.sample(WALL + t * 1000L, mono, row);
        }
        store.stop(WALL + SECONDS * 1000L, 1000 + SECONDS * 1000L);
        PhoneRideStore phones = service.phoneRides;
        phones.start(id, WALL, 1000);
        StringBuilder batch = new StringBuilder();
        double north = 0;
        for (int t = 1; t < SECONDS - 1; t++) {
            long w = WALL + t * 1000L, m = 1000 + t * 1000L;
            double mps = (t < 10 ? t * 2 : 21 + 6 * Math.sin(t / 40.0)) / 3.6;
            north += mps;
            batch.append(PhoneRideStore.row("PRESSURE", w, m, 1013.0 - 0.9 * Math.sin(t / 70.0) - t * 0.0006));
            batch.append(PhoneRideStore.row("GPS", w, m, 12.3456789 + north / 111_320.0, -98.7654321, 4.0, mps, 0.3, 30.0, 3.0));
        }
        phones.appendBatch(id, batch.toString(), "");
        phones.stop(id, WALL + SECONDS * 1000L, 1000 + SECONDS * 1000L);
        return id;
    }

    /** Opens the ride's details in a theme and waits for its graph with the phone journal loaded. */
    private void openRide(String theme) throws Exception {
        require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
        SystemClock.sleep(500);
        main(() -> activity.rebuild());
        settle();
        main(() -> call(activity, "select", new Class<?>[]{String.class}, "rides"));
        settle();
        SystemClock.sleep(2500); // the Rides list loads off the main thread
        main(() -> call(field(activity, "screen"), "openRide", new Class<?>[]{String.class}, rideId));
        settle();
        await(() -> { View p = panel(); return p != null && field(p, "data") != null && field(p, "phone") != null; }, "the graph never loaded", 15000);
        settle();
    }

    /** {shown without dragging, all axes, strip width, chart width}: the shown count is the whole columns in the strip. */
    private int[] axesShown(RideChartView chart) {
        AtomicReference<int[]> out = new AtomicReference<>();
        main(() -> {
            List<?> axes = (List<?>) field(chart, "axes");
            float strip = (Float) field(chart, "axesWidth"), total = 0; int shown = 0;
            for (Object axis : axes) {
                total += (Float) call(chart, "axisWidth", new Class<?>[]{RideChartData.Series.class}, axis);
                if (total <= strip + 0.5f) shown++;
            }
            out.set(new int[]{shown, axes.size(), Math.round(strip), chart.getWidth()});
        });
        return out.get();
    }

    /** Pixels between the bottom of the expanded graph's card and the top of Done. */
    private int bandAboveDone(View inlinePanel) {
        AtomicReference<Integer> out = new AtomicReference<>();
        main(() -> {
            AlertDialog dialog = expandedDialog(inlinePanel);
            View card = expandedPanel(inlinePanel), done = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
            int[] a = new int[2], b = new int[2];
            card.getLocationOnScreen(a); done.getLocationOnScreen(b);
            out.set(b[1] - (a[1] + card.getHeight()));
            note("expanded card " + a[1] + ".." + (a[1] + card.getHeight()) + ", Done at " + b[1] + ", window " + dialog.getWindow().getDecorView().getHeight());
        });
        return out.get();
    }

    private void inspect(RideChartView chart, double time) {
        main(() -> { setField(chart, "inspectedTime", time); call(chart, "notifyInspection", new Class<?>[0]); chart.invalidate(); });
        settle();
    }

    private void shotChart(String name) throws Exception {
        main(() -> {
            View p = panel();
            p.requestRectangleOnScreen(new Rect(0, 0, p.getWidth(), Math.min(p.getHeight(), activity.getWindow().getDecorView().getHeight())), true);
        });
        settle();
        shot(name);
    }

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

    private static RideChartView chart(View panel) { return (RideChartView) field(panel, "chart"); }

    @SuppressWarnings("unchecked")
    private List<RideChartData.Series> data(View panel) {
        AtomicReference<List<RideChartData.Series>> out = new AtomicReference<>();
        main(() -> out.set((List<RideChartData.Series>) field(panel, "data")));
        return out.get();
    }

    /** Every shown text under a view, joined. */
    private String texts(View view) {
        AtomicReference<StringBuilder> out = new AtomicReference<>(new StringBuilder());
        main(() -> appendTexts(view, out.get()));
        return out.get().toString();
    }

    private static void appendTexts(View view, StringBuilder out) {
        if (!view.isShown()) return;
        if (view instanceof TextView) out.append(((TextView) view).getText()).append(" | ");
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) appendTexts(((ViewGroup) view).getChildAt(i), out);
    }

    private static String keys(List<RideChartData.Series> data) {
        StringBuilder out = new StringBuilder();
        for (RideChartData.Series s : data) out.append(s.key).append(' ');
        return out.toString().trim();
    }

    // ---- Charge graph -----------------------------------------------------------------------------------------------

    private void charge() throws Exception {
        chargeId = seedCharge();
        String saved = fontWas = shell("settings get system font_scale").trim();
        fontSet = true;
        for (String scale : new String[]{"1.0", "1.3"})
            for (String theme : new String[]{"dark", "light"}) {
                // A new font scale recreates the activity: carry on with the new one.
                android.app.Instrumentation.ActivityMonitor monitor = addMonitor(MainActivity.class.getName(), null, false);
                shell("settings put system font_scale " + scale);
                MainActivity recreated = (MainActivity) waitForMonitorWithTimeout(monitor, 5000);
                removeMonitor(monitor);
                if (recreated != null) {
                    activity = recreated;
                    await(() -> activity.service() != null && activity.getWindow().getDecorView().getWidth() > 0, "relaunch", 10000);
                    service = activity.service();
                }
                require(prefs("app_settings").edit().putString("theme", theme).commit(), "theme");
                SystemClock.sleep(800);
                main(() -> activity.rebuild());
                settle();
                HubTestPages.reach(this, activity, "battery.history");
                settle();
                main(() -> { View row = activity.getWindow().getDecorView().findViewWithTag("charge-history-action"); require(row != null && row.isEnabled(), "Charge history unavailable"); row.performClick(); });
                await(() -> historyDialog() != null && historyRoot().findViewWithTag("charge-history-session:" + chargeId) != null, "history did not load", 10000);
                main(() -> historyRoot().findViewWithTag("charge-history-session:" + chargeId).performClick());
                settle();
                String label = theme + "-" + scale + "x";
                RideChartView inline = (RideChartView) historyRoot().findViewWithTag("charge-history-chart");
                main(() -> {
                    for (String key : new String[]{"limit_countdown"}) {
                        android.widget.CheckBox box = (android.widget.CheckBox) historyRoot().findViewWithTag("charge-series:" + key);
                        if (!box.isChecked()) box.performClick();
                    }
                });
                settle();
                inspect(inline, 180_000);
                main(() -> { View trace = historyRoot().findViewWithTag("charge-history-trace"); trace.requestRectangleOnScreen(new Rect(0, 0, trace.getWidth(), trace.getHeight()), true); });
                settle();
                details(historyRoot().findViewWithTag("charge-history-trace"), "inline " + label);
                shot("charge-inline-" + label);
                main(() -> historyRoot().findViewWithTag("charge-history-expand").performClick());
                settle();
                Dialog expanded = (Dialog) field(viewer(), "expanded");
                require(expanded != null && expanded.isShowing(), "the expanded charge graph didn't open");
                View decor = expanded.getWindow().getDecorView();
                RideChartView expandedChart = (RideChartView) decor.findViewWithTag("charge-history-fullscreen-chart");
                // Past the last sample the cells show no estimate detail: the plot keeps its height either way.
                inspect(expandedChart, 10_000_000);
                int plain = expandedChart.getHeight();
                inspect(expandedChart, 180_000);
                require(expandedChart.getHeight() == plain, label + ": the plot changed height with the cursor: " + plain + " then " + expandedChart.getHeight() + " px");
                details(decor.findViewWithTag("charge-history-fullscreen-trace"), "expanded " + label);
                shot("charge-expanded-" + label);
                main(expanded::dismiss);
                settle();
                main(() -> historyDialog().dismiss());
                settle();
            }
        shell("settings put system font_scale " + (saved.isEmpty() || saved.equals("null") ? "1.0" : saved));
    }

    /** Every estimate detail line in a trace row: inside the row, nothing clipped, no word broken, full detail spoken. */
    private void details(View trace, String label) {
        main(() -> {
            View row = (View) trace.getParent();
            List<TextView> lines = new ArrayList<>();
            collectDetails(trace, lines);
            require(lines.size() >= 2, label + ": the cursor shows " + lines.size() + " estimate details");
            List<String> problems = new ArrayList<>();
            for (TextView line : lines) {
                TextFit.collectNarrowTextProblems(line, label + " detail", problems);
                require(line.getWidth() <= row.getWidth(), label + ": a detail line is wider than its row: " + line.getWidth() + " > " + row.getWidth() + ": " + line.getText());
                require(line.getWidth() <= dp(261), label + ": a detail line wider than a reading's 260 dp: " + line.getWidth() + " px");
                String spoken = String.valueOf(line.getContentDescription());
                require(spoken.contains(ChargingEstimate.ESTIMATOR_VERSION), label + ": the spoken detail lost the full version: " + spoken);
                note(label + ": '" + line.getText().toString().replace("\u2060", "") + "' " + line.getWidth() + " px, " + line.getLineCount() + " lines, row " + row.getWidth() + " px");
            }
            require(problems.isEmpty(), label + ": " + problems);
            // Scroll the row to the first detail's whole cell, for the screenshot.
            View cell = (View) lines.get(0).getParent();
            cell.requestRectangleOnScreen(new Rect(0, 0, cell.getWidth(), cell.getHeight()), true);
        });
        settle();
    }

    /** The detail lines: a trace cell's fourth line (label, reading, time, detail). */
    private static void collectDetails(View view, List<TextView> out) {
        if (!(view instanceof ViewGroup)) return;
        ViewGroup group = (ViewGroup) view;
        if (group.getChildCount() == 4 && group.getChildAt(3) instanceof TextView && group.getChildAt(0) instanceof TextView) { out.add((TextView) group.getChildAt(3)); return; }
        for (int i = 0; i < group.getChildCount(); i++) collectDetails(group.getChildAt(i), out);
    }

    /** A personal-curve charge, 40% to 81%, with the estimator's real version saved on every sample. */
    private String seedCharge() throws Exception {
        ChargeSessionStore charges = (ChargeSessionStore) field(service, "chargeStore");
        long wall = WALL + 86_400_000L, mono = 5_000_000;
        charges.start(profileId, ChargeSessionStore.Charger.STOCK, wall, mono);
        for (int i = 0; i <= 40; i++) {
            long w = wall + i * 10_000L, m = mono + i * 10_000L;
            ChargeSessionStore.Estimate estimate = new ChargeSessionStore.Estimate(ChargingEstimate.ESTIMATOR_VERSION, 160d - i * 0.25, 70d - i * 0.25, 80d,
                    ChargeSessionStore.Source.PERSONAL, ChargeSessionStore.Source.PERSONAL, 4);
            ChargeSessionStore.Frame frame = new ChargeSessionStore.Frame(w, m, new ChargeSessionStore.Value(1d, m, 0x72), new ChargeSessionStore.Value(40d + i, m, 0x72),
                    new ChargeSessionStore.Value(48d + i * 0.1, m, 0x72), new ChargeSessionStore.Value(-2.2, m, 0x72), new ChargeSessionStore.Value(22d, m, 0x72));
            require(charges.sample(frame, estimate), "charge sample " + i);
        }
        charges.stop(ChargeSessionStore.Stop.STOPPED);
        for (ChargeSessionStore.HistorySession session : charges.recordings(profileId)) if (session.startedMono == mono) return session.id;
        throw new IllegalStateException("charge fixture missing");
    }

    private Object viewer() { return field(field(activity, "screen"), "chargeHistoryDialog"); }
    private Dialog historyDialog() { Object viewer = viewer(); return viewer == null ? null : (Dialog) field(viewer, "dialog"); }
    private View historyRoot() { return historyDialog().getWindow().getDecorView(); }

    // ---- Shared -----------------------------------------------------------------------------------------------------

    private Map<String, Map<String, ?>> snapshot() {
        Map<String, Map<String, ?>> out = new java.util.LinkedHashMap<>();
        for (String name : FIXTURE_PREFS) out.put(name, new java.util.HashMap<>(prefs(name).getAll()));
        return out;
    }

    /** Undoes this run: its ride and charge, the window size and font scale, and the preference files as they were. */
    @SuppressWarnings("unchecked")
    private void cleanup(Map<String, Map<String, ?>> before) {
        try { replayHook(null); } catch (Throwable ignored) { }
        try {
            if (activity != null) {
                if (rideId != null) {
                    try { store.delete(rideId); } catch (Throwable ignored) { }
                    try { service.phoneRides.delete(rideId); } catch (Throwable ignored) { }
                }
                for (String name : loadingIds) try { new File(getTargetContext().getFilesDir(), "rides/" + name).delete(); } catch (Throwable ignored) { }
                if (indexDir != null) try { java.nio.file.Files.walk(indexDir.toPath()).sorted(java.util.Comparator.reverseOrder()).forEach(path -> path.toFile().delete()); } catch (Throwable ignored) { }
                if (warningIndex != null) try { java.nio.file.Files.walk(warningIndex.toPath()).sorted(java.util.Comparator.reverseOrder()).forEach(path -> path.toFile().delete()); } catch (Throwable ignored) { }
                if (chargeId != null) try { new File(getTargetContext().getFilesDir(), "charge-recordings/" + chargeId + ".csv").delete(); } catch (Throwable ignored) { }
                main(() -> { activity.finish(); ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); });
                await(activity::isDestroyed, "the Activity did not finish", 8000);
            }
        } catch (Throwable ignored) { }
        try { if (fontSet) shell("settings put system font_scale " + (fontWas == null || fontWas.isEmpty() || fontWas.equals("null") ? "1.0" : fontWas)); } catch (Throwable ignored) { }
        try { if (resized) { shell("wm size reset"); shell("wm density reset"); } } catch (Throwable ignored) { }
        for (String name : FIXTURE_PREFS) try {
            SharedPreferences.Editor edit = prefs(name).edit().clear();
            for (Map.Entry<String, ?> entry : before.get(name).entrySet()) {
                Object v = entry.getValue(); String k = entry.getKey();
                if (v instanceof Boolean) edit.putBoolean(k, (Boolean) v);
                else if (v instanceof Float) edit.putFloat(k, (Float) v);
                else if (v instanceof Integer) edit.putInt(k, (Integer) v);
                else if (v instanceof Long) edit.putLong(k, (Long) v);
                else if (v instanceof String) edit.putString(k, (String) v);
                else if (v instanceof java.util.Set) edit.putStringSet(k, (java.util.Set<String>) v);
            }
            edit.commit();
        } catch (Throwable ignored) { }
    }

    private float density() { return getTargetContext().getResources().getDisplayMetrics().density; }
    private int dp(float value) { return Math.round(value * density()); }

    private static View find(View view, Class<?> type) {
        if (view == null) return null;
        if (type.isInstance(view) && view.isShown()) return view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) { View hit = find(((ViewGroup) view).getChildAt(i), type); if (hit != null) return hit; }
        return null;
    }

    private void shot(String name) throws Exception {
        waitForIdleSync();
        Bitmap bitmap = getUiAutomation().takeScreenshot();
        if (bitmap == null) throw new AssertionError("screenshot");
        File image = new File(evidence, name + ".png");
        try (FileOutputStream out = new FileOutputStream(image)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); }
        finally { bitmap.recycle(); }
        TextCensus.write(this, image);
    }

    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = r.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }

    private void note(String s) { notes.add(s); android.util.Log.i("VoltRideCharts", s); }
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
    private static void setField(Object target, String name, Object value) {
        try { Class<?> t = target.getClass(); while (t != null) { try { Field f = t.getDeclaredField(name); f.setAccessible(true); f.set(target, value); return; } catch (NoSuchFieldException e) { t = t.getSuperclass(); } } throw new IllegalStateException(name); }
        catch (IllegalAccessException e) { throw new IllegalStateException(e); }
    }
    private static Object call(Object target, String name, Class<?>[] types, Object... values) {
        try { Class<?> t = target.getClass(); while (t != null) { try { Method m = t.getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, values); } catch (NoSuchMethodException e) { t = t.getSuperclass(); } } throw new IllegalStateException(name); }
        catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }
}
