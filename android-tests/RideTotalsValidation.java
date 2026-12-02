package com.jjricks.volt;

import com.jjricks.volt.tests.HubTestPages;
import com.jjricks.volt.tests.ValidationInstrumentation;
import android.Manifest;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.Layout;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.util.*;
import java.util.concurrent.Callable;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;

/**
 * The Ride page's riding totals (2.0.7): four tiles above Recent rides, Today · 3 days · This week · This month over the
 * saved rides. Disposable empty emulator, radio off; the developer simulator, no scooter command. Clean Home, en-US
 * (weeks start Sunday), at density 420.
 *
 * <ol>
 *   <li>No saved rides: no totals.</li>
 *   <li>11 synthesized rides around a fixed day (Thursday, November 19 2026, 6:40 PM in the emulator's time zone, set
 *       through RideTotals.clock): each tile's distance, ride count, time and spoken text, and the tiles above Recent
 *       rides. Phone (1080x2400) and the unfolded Fold (2074x2153, the Ride page in the page pane), dark and light.</li>
 *   <li>The ladder: four in a row with the short labels at the phone's width and in the Fold's pane; two rows of two at
 *       the largest Text size; "both" units at the phone's width and at the largest Text size. No tile text cut, wrapped or outside its tile.</li>
 *   <li>A ride being recorded is not counted; once saved it is.</li>
 *   <li>Midnight with the page open: Today empties without anything else refreshing the page. Back from the
 *       background on a later day: the tiles follow.</li>
 * </ol>
 * Pictures (with their text census) go to the app's files, ride-totals-validation/.
 */
public final class RideTotalsValidation extends ValidationInstrumentation {
    private static final String PHONE_SIZE = "1080x2400", FOLD_SIZE = "2074x2153", DENSITY = "420";
    private static final long MIN = 60_000L;
    private MainActivity activity;
    private ScooterService service;
    private int assertions;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();
    private final AtomicLong now = new AtomicLong();
    private Calendar day;
    private long liveMonoEnd;
    /** The system font scale found before this run changed it (null: unchanged). */
    private String fontScale;

    @Override public void onCreate(Bundle arguments) { start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            shell("wm density " + DENSITY); shell("wm size " + PHONE_SIZE); SystemClock.sleep(1500);
            main(() -> {
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic UT5 MAX", "000000000001", 0); p.serial = "Q2345ZZ9ES7777777";
                profiles.update(p); profiles.select(p.id); OnboardingScreen.markDone(getTargetContext());
            });
            require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putBoolean("developer_options", true).putBoolean("auto_record_rides", false).putBoolean("riding_auto_open", false)
                    .putString("theme", "dark").putString("units", "mi").putFloat("text_scale", 1f)
                    .putString("home_style", "clean").putBoolean("home_style_chosen", true).putString("home_style_origin", "install")
                    .putBoolean("whats_new_shown", true).putBoolean("ride_auto_stop", false).commit(), "Could not seed preferences");
            day = Calendar.getInstance();
            day.set(2026, Calendar.NOVEMBER, 19, 18, 40, 0); day.set(Calendar.MILLISECOND, 0);
            now.set(day.getTimeInMillis());
            RideTotals.clock = now::get;
            launch();
            simulate();

            // 1. No saved rides: no totals.
            openRide();
            RideTotalsView empty = totals();
            require(empty.view.getVisibility() == View.GONE, "Totals show with no saved rides");
            checks.add("No saved rides: no totals");

            // 2. Seeded rides. {days before the fixed day, hour, minute, miles, minutes}
            double[][] rides = {{0, 17, 52, 3.1, 21}, {0, 8, 14, 1.6, 12}, {1, 17, 30, 4.2, 24}, {2, 7, 58, 3.6, 19},
                    {3, 18, 5, 5.3, 31}, {4, 11, 20, 8.9, 52}, {7, 16, 45, 4.0, 26}, {10, 9, 30, 6.2, 38}, {14, 17, 10, 3.3, 20},
                    {17, 10, 0, 7.5, 44}, {20, 15, 0, 5.0, 30}};
            for (int i = 0; i < rides.length; i++) {
                Calendar at = (Calendar) day.clone(); at.add(Calendar.DAY_OF_MONTH, -(int) rides[i][0]);
                at.set(Calendar.HOUR_OF_DAY, (int) rides[i][1]); at.set(Calendar.MINUTE, (int) rides[i][2]);
                seedRide(i, at.getTimeInMillis(), rides[i][3] * 1.609344, (long) (rides[i][4] * MIN), false);
            }
            String[][] expected = {{"Today", "4.7 mi", "2 rides · 33m"}, {"3 days", "12.5 mi", "4 rides · 1h 16m"},
                    {"This week", "26.7 mi", "6 rides · 2h 39m"}, {"This month", "47.7 mi", "10 rides · 4h 47m"}};
            String[] spoken = {"Today: 4.7 mi, 2 rides, 33 minutes", "3 days: 12.5 mi, 4 rides, 1 hour 16 minutes",
                    "This week: 26.7 mi, 6 rides, 2 hours 39 minutes", "This month: 47.7 mi, 10 rides, 4 hours 47 minutes"};
            for (String size : new String[]{"phone", "fold"}) {
                resize(size.equals("fold") ? FOLD_SIZE : PHONE_SIZE, size.equals("fold"));
                for (String theme : new String[]{"dark", "light"}) {
                    page(theme, "mi", 1f);
                    expectValues(expected, size + " " + theme);
                    for (int i = 0; i < 4; i++) {
                        CharSequence said = tile(i).getContentDescription();
                        require(said != null && spoken[i].contentEquals(said), size + " " + theme + ": tile " + i + " says " + said);
                    }
                    View head = onMain(() -> byText(root(), "RECENT RIDES"));
                    require(head != null && top(totals().view) < top(head), "The totals sit above Recent rides");
                    fits(size + " " + theme);
                    // The phone's page and the Fold's page pane are both about 360-375 dp wide: four in a row, short labels.
                    require(columns() == 4 && label(2).equals("Week") && label(3).equals("Month"),
                            size + ": four in a row with the short labels (got " + columns() + ", " + label(2) + ")");
                    shot(size + "-" + theme);
                }
                checks.add(size + ": the four totals, their spoken text, above Recent rides, dark and light");
            }

            // 3. The ladder at the largest Text size and with both units.
            resize(PHONE_SIZE, false);
            page("dark", "mi", 1.4f);
            require(columns() == 2 && label(2).equals("This week") && label(3).equals("This month"), "Largest text: two rows of two, full labels");
            expectValues(expected, "largest text");
            fits("largest text"); shot("phone-dark-large-text");
            page("light", "dual", 1f);
            require(columns() == 2, "Both units at the phone's width: two rows of two (got " + columns() + ")");
            fits("both units"); shot("phone-light-both-units");
            page("dark", "dual", 1.4f);
            require(columns() == 2, "Both units at the largest text: two rows of two");
            fits("both units, largest text"); shot("phone-dark-both-units-large-text");
            checks.add("Ladder: four in a row, two rows of two at the largest text and with both units; nothing cut or wrapped");

            // 4. A ride being recorded is not counted; once saved, it is. The simulator is off, so no telemetry reaches the ride,
            // and the ride's auto-end is off (ride_auto_stop, seeded above), so the service never ends it on its own clocks.
            // Start, check and stop run in one main-thread block besides: nothing of the service's runs in between, on any
            // machine, and the ride keeps the fixture's day (its wall clock) from start to stop.
            main(() -> service.setSimulation(false)); settle();
            page("dark", "mi", 1f);
            AtomicReference<String> live = new AtomicReference<>();
            main(() -> {
                live.set(seedRide(20, day.getTimeInMillis() - 10 * MIN, 1.0 * 1.609344, 5 * MIN, true));
                require(service.isRecording() && live.get().equals(service.rides.activeId()), "The synthetic ride is not recording");
                List<RideStore.Summary> listed = service.rides.list();
                boolean activeListed = false;
                for (RideStore.Summary summary : listed) activeListed |= summary.active && summary.id.equals(live.get());
                require(activeListed, "The store's list does not hold the ride being recorded");
                // What the Ride page does with the list it reads (RidesScreen.refreshHistory), with the ride recording in it.
                totals().update(listed);
                tiles().measure(View.MeasureSpec.makeMeasureSpec(tiles().getWidth(), View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
                expectValues(expected, "while recording");
                service.rides.stop(day.getTimeInMillis() - 5 * MIN, liveMonoEnd);
                require(!service.isRecording(), "The synthetic ride did not stop");
            });
            main(() -> activity.redraw());
            await(() -> "3 rides · 38m".equals(together(0)), 8000, "The saved ride is not counted: " + together(0));
            require("5.7 mi".contentEquals(value(0).getText()), "Today with the saved ride: " + value(0).getText());
            checks.add("The ride being recorded is not counted; once saved it is (" + live.get() + ")");

            // 5. Midnight with the page open: one second before, then the clock passes it and the tiles follow by themselves.
            Calendar late = (Calendar) day.clone(); late.set(Calendar.HOUR_OF_DAY, 23); late.set(Calendar.MINUTE, 59); late.set(Calendar.SECOND, 58);
            now.set(late.getTimeInMillis());
            page("dark", "mi", 1f);
            require(together(0).startsWith("3 rides · "), "Before midnight: today's rides");
            now.set(late.getTimeInMillis() + 4_000L);
            // No redraw from here: only the totals' own midnight refresh can change Today.
            await(() -> "No rides".equals(together(0)), 10_000, "Midnight did not empty Today: " + together(0));
            require("0.0 mi".contentEquals(value(0).getText()) && together(1).startsWith("3 rides · ") == false,
                    "After midnight: Today empty, 3 days moved (" + together(1) + ")");
            shot("phone-dark-after-midnight");
            checks.add("Midnight with the page open: Today empties by itself");
            // Back from the background two days later (Saturday the 21st): the week still holds the rides; 3 days holds only Thursday's.
            sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_HOME); SystemClock.sleep(1500);
            now.set(late.getTimeInMillis() + 2 * 24 * 3600_000L - 23 * 3600_000L);
            getTargetContext().startActivity(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT));
            await(() -> together(1).startsWith("3 rides · "), 10_000, "Back on Saturday: 3 days should hold Thursday's three rides, has " + together(1));
            checks.add("Back from the background on a later day: the tiles follow");

            // 6. A period whose rides have no measured distance reads "—"; one where only some do is marked (#662 review F03).
            //    Saturday the 21st, 12:59 AM now: a ride at 12:20 AM with no odometer readings.
            Calendar saturday = (Calendar) day.clone(); saturday.add(Calendar.DAY_OF_MONTH, 2);
            saturday.set(Calendar.HOUR_OF_DAY, 0); saturday.set(Calendar.MINUTE, 20);
            seedRide(21, saturday.getTimeInMillis(), Double.NaN, 20 * MIN, false);
            page("dark", "mi", 1f);
            require("—".contentEquals(value(0).getText()) && "1 ride · 20m".equals(together(0)), "Today with an unmeasured ride: " + value(0).getText() + ", " + together(0));
            require("Today: distance not measured, 1 ride, 20 minutes".contentEquals(tile(0).getContentDescription()), "Today says " + tile(0).getContentDescription());
            require("≥5.7 mi".contentEquals(value(1).getText()) && together(1).startsWith("4 rides · "), "3 days, partly measured: " + value(1).getText() + ", " + together(1));
            require(String.valueOf(tile(1).getContentDescription()).startsWith("3 days: at least 5.7 mi, 4 rides, "), "3 days says " + tile(1).getContentDescription());
            fits("unmeasured", false);
            shot("phone-dark-unmeasured");
            page("light", "dual", 1.4f);
            require("—".contentEquals(value(0).getText()) && onMain(() -> part(0, 2).getVisibility()) != View.VISIBLE, "Both units, unmeasured: one dash");
            fits("unmeasured, both units", false);
            shot("phone-light-unmeasured-both-units-large-text");
            checks.add("A period with no measured distance reads a dash, a partly measured one at least its sum");

            // 7. Nothing cut where no rung fits, and a one-unit rider never sees both units (#662 review F05, F06): a 1,000 km
            //    ride this month, then the Fold's 344 dp cover screen in km at the largest Text size and a large system font,
            //    and a split window 220 dp wide with both units.
            Calendar second = (Calendar) day.clone(); second.set(Calendar.DAY_OF_MONTH, 2); second.set(Calendar.HOUR_OF_DAY, 7);
            seedRide(22, second.getTimeInMillis(), 1000.0, 10 * 60 * MIN, false);
            fontScale = shell("settings get system font_scale").trim();
            systemFont("1.3");
            resize("903x2316", false);
            page("dark", "km", 1.4f);
            for (int i = 0; i < 4; i++) for (int c = 0; c < 5; c++) {
                int n = i, k = c;
                String text = onMain(() -> part(n, k).getVisibility() == View.VISIBLE ? part(n, k).getText().toString() : "");
                require(!text.contains("mi"), "km rider at the cover screen: tile " + i + " shows miles: " + text);
            }
            fits("cover 344 dp, km, largest text", true);
            shot("cover-344-km-largest-text");
            systemFont("1.0");
            resize("578x2400", false);
            page("dark", "dual", 1.4f);
            fits("220 dp, both units, largest text", true);
            shot("split-220-both-units-large-text");
            page("light", "mi", 1.4f);
            fits("220 dp, miles, largest text", true);
            shot("split-220-mi-large-text");
            checks.add("Narrow windows: nothing cut or broken mid-word, one unit never stacked");

            result.putString("result", "PASS");
        } catch (Throwable failure) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(failure));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : failure.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) {}
        } finally {
            RideTotals.clock = System::currentTimeMillis;
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            if (activity != null) try { main(() -> { if (service != null && service.simulating()) service.setSimulation(false); activity.finish(); ScooterService.setUiVisible(false);
                getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) {}
            try { shell("wm size reset"); shell("wm density reset"); } catch (Throwable ignored) {}
            if (fontScale != null) try { shell(fontScale.isEmpty() || "null".equals(fontScale) ? "settings delete system font_scale" : "settings put system font_scale " + fontScale); } catch (Throwable ignored) {}
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    // ---- The page ---------------------------------------------------------------------------------------------------

    /** The Ride page in this theme, units and Text size, reached from Home by touch. */
    private void page(String theme, String units, float textScale) throws Exception {
        require(settings().edit().putString("theme", theme).putString("units", units).putFloat("text_scale", textScale).commit(), "prefs");
        main(() -> activity.rebuild());
        settle(); SystemClock.sleep(800); settle();
        openRide();
        await(() -> totals().view.isShown(), 8000, "The totals did not show");
        settle(); SystemClock.sleep(500); settle();
    }
    /** A new system font scale recreates the activity (as RideChartsValidation): carry on with the new one. */
    private void systemFont(String scale) throws Exception {
        android.app.Instrumentation.ActivityMonitor monitor = addMonitor(MainActivity.class.getName(), null, false);
        shell("settings put system font_scale " + scale);
        MainActivity recreated = (MainActivity) waitForMonitorWithTimeout(monitor, 5000);
        removeMonitor(monitor);
        if (recreated != null) {
            activity = recreated;
            await(() -> activity.service() != null && root().getWidth() > 0, 10000, "Volt did not come back after the font change");
            service = activity.service();
        }
        settle(); SystemClock.sleep(800); settle();
    }
    private void openRide() throws Exception {
        main(() -> invoke(activity, "select", new Class<?>[]{String.class}, HubPages.HOME));
        settle();
        HubTestPages.reach(this, activity, HubPages.RIDE);
        settle(); SystemClock.sleep(600); settle();
    }
    private RidesScreen rides() {
        return onMain(() -> {
            Object screen = field(activity, "screen");
            if (screen instanceof RidesScreen) return (RidesScreen) screen;
            // The wide Clean Home shows the Ride page in its page pane.
            for (Class<?> type = screen.getClass(); type != null; type = type.getSuperclass())
                for (Field f : type.getDeclaredFields()) {
                    if (!AppScreen.class.isAssignableFrom(f.getType())) continue;
                    f.setAccessible(true); Object v = f.get(screen); if (v instanceof RidesScreen) return (RidesScreen) v;
                }
            throw new IllegalStateException("The Ride page is not showing (" + screen + ")");
        });
    }
    private RideTotalsView totals() {
        RideTotalsView totals = (RideTotalsView) field(rides(), "totals");
        require(totals != null, "The Ride page has no totals");
        return totals;
    }
    private ViewGroup tiles() { return (ViewGroup) totals().view.getChildAt(1); }
    private ViewGroup tile(int i) { return (ViewGroup) tiles().getChildAt(i); }
    private TextView part(int tile, int part) { return (TextView) tile(tile).getChildAt(part); }
    private String label(int i) { return onMain(() -> part(i, 0).getText().toString()); }
    private TextView value(int i) { return part(i, 1); }
    private TextView detail(int i) { return part(i, 3); }
    private int columns() { return onMain(() -> (Integer) field(tiles(), "columns")); }
    private int top(View view) { int[] at = new int[2]; onMain(() -> { view.getLocationOnScreen(at); return null; }); return at[1]; }

    /** A tile's count and time as one line reads them, whether the tile shows them on one line or two. */
    private String together(int i) {
        return onMain(() -> {
            String time = part(i, 4).getVisibility() == View.VISIBLE ? part(i, 4).getText().toString() : "";
            return time.isEmpty() ? detail(i).getText().toString() : detail(i).getText() + " · " + time;
        });
    }
    private void expectValues(String[][] expected, String where) {
        for (int i = 0; i < 4; i++) {
            int n = i;
            String shownValue = onMain(() -> value(n).getText().toString()), shownDetail = onMain(() -> detail(n).getText().toString()),
                    shownTime = onMain(() -> part(n, 4).getVisibility() == View.VISIBLE ? part(n, 4).getText().toString() : "");
            require(expected[i][1].equals(shownValue), where + ": tile " + i + " distance " + shownValue);
            String together = shownTime.isEmpty() ? shownDetail : shownDetail + " · " + shownTime;
            require(expected[i][2].equals(together), where + ": tile " + i + " detail " + together);
        }
    }
    /** Every shown line in the tiles fits on one line inside its tile, and the tiles inside the page. */
    private void fits(String where) { fits(where, false); }
    /**
     * Every shown line in the tiles inside its tile, nothing cut, and the tiles inside the page. wrapped: lines may wrap,
     * but only between words (the ladder's last resort); otherwise each is one line.
     */
    private void fits(String where, boolean wrapped) {
        main(() -> {
            View tilesView = tiles();
            int pageWidth = ((View) totals().view.getParent()).getWidth();
            require(tilesView.getWidth() <= pageWidth, where + ": the tiles are wider than the page");
            for (int i = 0; i < 4; i++) {
                ViewGroup t = tile(i);
                require(t.getRight() <= tilesView.getWidth() && t.getLeft() >= 0, where + ": tile " + i + " outside the row");
                for (int c = 0; c < t.getChildCount(); c++) {
                    TextView text = (TextView) t.getChildAt(c);
                    if (text.getVisibility() != View.VISIBLE) continue;
                    Layout layout = text.getLayout();
                    require(layout != null, where + ": tile " + i + " line " + c + " has no layout");
                    if (!wrapped) require(layout.getLineCount() == 1, where + ": tile " + i + " line " + c + " wraps: " + text.getText());
                    float room = text.getWidth() - text.getTotalPaddingLeft() - text.getTotalPaddingRight();
                    CharSequence shown = layout.getText();
                    for (int line = 0; line < layout.getLineCount(); line++) {
                        require(layout.getEllipsisCount(line) == 0, where + ": tile " + i + " line " + c + " is cut: " + text.getText());
                        require(layout.getLineWidth(line) <= room + 1, where + ": tile " + i + " line " + c + " overflows (" + layout.getLineWidth(line) + " > " + room + "): " + text.getText());
                        if (line < layout.getLineCount() - 1) {
                            int end = layout.getLineEnd(line);
                            require(end > 0 && Character.isWhitespace(shown.charAt(end - 1)), where + ": tile " + i + " line " + c + " breaks mid-word: " + text.getText());
                        }
                    }
                    require(text.getBottom() <= t.getHeight(), where + ": tile " + i + " line " + c + " below its tile");
                }
            }
        });
    }

    // ---- Fixtures ---------------------------------------------------------------------------------------------------

    /** One synthesized ride; keepRecording leaves it recording. Nothing reaches the scooter. */
    private String seedRide(int n, long start, double km, long elapsed, boolean keepRecording) {
        return onMain(() -> {
            long end = start + elapsed;
            // A ride left recording runs on the real monotonic clock, as the service's own rows for it do; saved ones on made-up clocks.
            long mono = keepRecording ? Math.max(1_000L, SystemClock.elapsedRealtime() - elapsed) : 1_000_000L + n * 50_000_000L, monoEnd = mono + elapsed;
            if (keepRecording) liveMonoEnd = monoEnd;
            int steps = 40; long step = elapsed / steps;
            RideStore rides = service.rides;
            String id = rides.start(service.profiles.active().id, "", start, mono);
            rides.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            double odo = 1200 + n * 20;
            for (int i = 0; i <= steps; i++) {
                long at = mono + i * step;
                Map<String, RideStore.Sample> s = new LinkedHashMap<>();
                s.put("battery_percent", new RideStore.Sample(Math.max(5d, 86d - 2.2 * (Double.isNaN(km) ? 1 : Math.min(km, 30)) * i / steps), at));
                s.put("voltage_v", new RideStore.Sample(52d - 3d * i / steps, at));
                s.put("current_a", new RideStore.Sample(i == 0 || i == steps ? 0.5 : 9d + (i % 7), at));
                s.put("speed_kmh", new RideStore.Sample(i == 0 || i == steps ? 0d : 22d + (i % 5), at));
                // NaN: a ride with no odometer readings, whose distance is not measured.
                if (!Double.isNaN(km)) s.put("odometer_km", new RideStore.Sample(odo + km * i / steps, at));
                rides.sample(start + i * step, at, s);
            }
            if (keepRecording) return id;
            rides.stop(end, monoEnd);
            require(!service.isRecording(), "The synthetic ride is still recording");
            return id;
        });
    }

    // ---- Plumbing (as FoldPlaceValidation) ---------------------------------------------------------------------------

    private View root() { return (View) field(activity, "root"); }
    private static View byText(View in, String text) {
        ArrayDeque<View> queue = new ArrayDeque<>(); queue.add(in);
        while (!queue.isEmpty()) {
            View v = queue.poll();
            if (v instanceof TextView && v.isShown() && text.contentEquals(((TextView) v).getText())) return v;
            if (v instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) v).getChildCount(); i++) queue.add(((ViewGroup) v).getChildAt(i));
        }
        return null;
    }
    private void resize(String size, boolean wide) throws Exception {
        shell("wm size " + size);
        await(() -> activity.getResources().getConfiguration().screenWidthDp >= 650 == wide && !(Boolean) field(activity, "rebuilding"), 10000,
                "The window did not change to " + size);
        settle(); SystemClock.sleep(1200); settle();
    }
    private void launch() {
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && root().getWidth() > 0, 10000, "App did not launch");
        service = activity.service();
        SystemClock.sleep(1200); settle();
    }
    private void simulate() {
        main(() -> require(service.setSimulation(true), "Simulation did not start"));
        await(() -> service.ble.ready(), 10000, "The simulated scooter did not connect");
        main(() -> { service.ble.tickSimulation(); activity.redraw(); });
        settle();
    }
    private void admit() {
        String hw = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hw.contains("ranchu") || hw.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter", "pending_documents", "control_evidence"}) require(prefs(name).getAll().isEmpty(), "Refusing existing preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing app data");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant emulator Nearby permission");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class); BluetoothAdapter adapter = manager == null ? null : manager.getAdapter();
        require(adapter == null || !adapter.isEnabled(), "Disable emulator Bluetooth first");
        require(Locale.getDefault().getLanguage().equals("en"), "Run in English (the checks read English)");
    }
    private String shell(String command) throws Exception {
        android.os.ParcelFileDescriptor out = getUiAutomation().executeShellCommand(command);
        StringBuilder text = new StringBuilder();
        try (java.io.InputStream in = new android.os.ParcelFileDescriptor.AutoCloseInputStream(out)) {
            byte[] buffer = new byte[4096]; int n; while ((n = in.read(buffer)) > 0) text.append(new String(buffer, 0, n, "UTF-8"));
        }
        return text.toString();
    }
    private File dir() { File d = new File(getTargetContext().getExternalFilesDir(null), "ride-totals-validation"); d.mkdirs(); return d; }
    private void shot(String name) throws Exception { settle(); SystemClock.sleep(500); waitForIdleSync(); screenshot(name); }
    private void screenshot(String name) throws Exception {
        File file = new File(dir(), name + ".png"); Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); com.jjricks.volt.tests.TextCensus.write(this, file);
    }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(160); waitForIdleSync(); }
    private void await(BooleanSupplier condition, long ms, String message) {
        long end = SystemClock.uptimeMillis() + ms;
        while (SystemClock.uptimeMillis() < end) {
            AtomicReference<Boolean> ready = new AtomicReference<>();
            main(() -> ready.set(condition.getAsBoolean()));
            if (Boolean.TRUE.equals(ready.get())) return;
            SystemClock.sleep(100);
        }
        throw new IllegalStateException(message);
    }
    private void main(ThrowingRunnable action) {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) {
            try { action.run(); } catch (Exception error) { throw new IllegalStateException(error.getMessage(), error); }
            return;
        }
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable error) { failure.set(error); } });
        if (failure.get() != null) throw new IllegalStateException(failure.get().getMessage(), failure.get());
    }
    private <V> V onMain(Callable<V> action) {
        AtomicReference<V> value = new AtomicReference<>(); main(() -> value.set(action.call())); return value.get();
    }
    private interface ThrowingRunnable { void run() throws Exception; }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new IllegalStateException(message); }
    private Object field(Object target, String name) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException missing) { type = type.getSuperclass(); } } throw new NoSuchFieldException(name); }
        catch (Exception error) { throw new IllegalStateException("Field " + name, error); }
    }
    private Object invoke(Object target, String name, Class<?>[] types, Object... values) {
        try { Class<?> type = target.getClass(); java.lang.reflect.Method method = null;
            while (type != null && method == null) { try { method = type.getDeclaredMethod(name, types); } catch (NoSuchMethodException missing) { type = type.getSuperclass(); } }
            if (method == null) throw new NoSuchMethodException(name);
            method.setAccessible(true); return method.invoke(target, values); }
        catch (java.lang.reflect.InvocationTargetException thrown) { throw new IllegalStateException("Method " + name + ": " + thrown.getCause(), thrown.getCause()); }
        catch (Exception error) { throw new IllegalStateException("Method " + name, error); }
    }
}
