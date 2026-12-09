package com.jjricks.volt.tests;

import android.Manifest;
import android.app.AlertDialog;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Paint;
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
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.BleController;
import com.jjricks.volt.CapabilityResolver;
import com.jjricks.volt.DashboardConfig;
import com.jjricks.volt.DashboardLayout;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;
import com.jjricks.volt.T;

/**
 * Fresh disposable emulator only, Bluetooth off; the developer simulator, memory only (no scooter command). 2.0.8's controls
 * touch-ups, at the emulator's size in the theme given ({@code -e theme dark|light}, {@code -e size_label}):
 * <ul>
 *   <li>No "Limited controls on this model" banner on an identified model (owner, Dec 7 2026): the simulated GT3 Max's
 *       Controls page has none, and no Identify pill;</li>
 *   <li>Widgets Home's Battery card colours Power as draw or regen only where the current is signed (PowerSign): the
 *       UT5 MAX's draw is red, the GT3 Max's unsigned magnitude is plain text;</li>
 *   <li>Home's Charge limit tile on a group S model (24431) reading the unset 0 shows and says "Default (80%)", not "—"
 *       and ", unreadable value"; a value with no label (87) still reads unreadable; on a one-row card of four tiles it
 *       shows whole ("80%" where "Default (80%)" doesn't fit, at 344 dp), muted, said with the Controls row's "Unknown
 *       value · can't change safely", and its tap opens no choices (#965 F05, F06);</li>
 *   <li>the unlocked lock switch draws its words in LockThumbInk's unlocked ink (light: the deeper red, at least 4.5:1 on
 *       the pink track), never the danger red;</li>
 *   <li>energy recovery Off as an Experimental try (registry version 22, owner, Dec 4 2026): on group S (24431, Low–High in
 *       Scooter settings) Experimental controls lists it; its Try sheet offers Off with the motor-braking caution and the
 *       standard "may do nothing here" caveat (never "N other models"); a simulated try at Off sets back to Low in one tap, and
 *       Scooter settings keep Low–High; Clean Home's energy recovery circle at that Off is drawn off.</li>
 * </ul>
 * Pictures go to the app's external files (controls-touchups-validation).
 */
public final class ControlsTouchupsValidation extends ValidationPart {
    private Bundle args;
    private MainActivity activity;
    private String profileId;
    private int assertions;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            main(() -> {
                require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putBoolean("developer_options", true)
                        .putString("theme", theme()).putInt("dashboard_columns", 2)
                        .putString("home_style", "widgets").putBoolean("home_style_chosen", true).commit(), "Fixture settings failed");
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic scooter", "000000000208", 0); p.serial = "Q2538ZZ9US7777777";
                profiles.update(p); profiles.select(p.id); profileId = p.id;
                // Widgets Home with the Battery card and two Setting tiles: the charge limit and the headlight.
                DashboardConfig config = new DashboardConfig(settings(), profileId);
                DashboardConfig.Widget tiles = null; for (DashboardConfig.Widget w : config.widgets) if (w.type.equals("shortcuts")) tiles = w;
                require(tiles != null, "The default Home has no Setting tiles");
                tiles.quickActions.clear(); tiles.quickActions.addAll(Arrays.asList("feature:charge_limit", "feature:headlight"));
                boolean battery = false; for (DashboardConfig.Widget w : config.widgets) battery |= w.type.equals("battery");
                if (!battery) {
                    DashboardConfig.Widget w = new DashboardConfig.Widget("battery");
                    w.layouts.put(2, new DashboardLayout.Cell(w.id, 0, 0, 2, 6)); config.widgets.add(0, w);
                }
                config.save();
            });
            prefs("onboarding").edit().putBoolean("onboarding_done", true).commit();
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null, "App did not launch"); settle();
            main(() -> invoke(activity, "select", new Class<?>[]{String.class}, "home")); settle();
            main(() -> require(activity.service().setSimulation(true), "Simulation did not start")); settle();
            model("", null);
            lockWords();
            batteryPower();
            model("24182", "ES");
            batteryPower();
            controlsPage();
            model("24431", null);
            chargeLimitTile();
            narrowChargeLimitTile();
            energyOffTry();
            main(() -> require(field(activity.service().ble, "gatt") == null, "Fixture opened Bluetooth"));
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(error));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : error.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) { }
        } finally {
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            if (activity != null) try { main(() -> { if (activity.service() != null && activity.service().simulating()) activity.service().setSimulation(false); activity.finish();
                ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) { }
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    /** The simulated model, connected. */
    private void model(String pid, String region) throws Exception {
        main(() -> activity.service().ble.setSimulationModel(pid, region)); settle();
        await(() -> { AtomicReference<Boolean> ready = new AtomicReference<>(false); main(() -> ready.set(activity.service().ble.ready())); return ready.get(); },
                "Simulated model " + pid + " did not connect");
        main(() -> { activity.service().ble.setSimulationCharging(false); activity.service().ble.tickSimulation(); activity.redraw(); }); settle();
    }

    /** Home's lock switch, unlocked: its words in LockThumbInk's unlocked ink (light: #941216), never the danger red. */
    private void lockWords() throws Exception {
        main(() -> invoke(activity, "select", new Class<?>[]{String.class}, "home")); settle();
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> ok.set(Integer.valueOf(0).equals(activity.service().ble.featureValue("lock")))); return ok.get(); },
                "The simulated scooter is not unlocked");
        main(() -> {
            View lock = (View) field(activity, "lockControl");
            require(lock != null && lock.isShown(), "Home shows no lock switch");
            lock.invalidate();
        });
        settle();
        main(() -> {
            Paint words = (Paint) field(field(activity, "lockControl"), "words");
            int rgb = words.getColor() & 0xFFFFFF, expected = light() ? 0x941216 : activity.ui().accentText & 0xFFFFFF;
            require(rgb == expected, "Unlocked lock words drawn in #" + Integer.toHexString(rgb) + ", expected #" + Integer.toHexString(expected));
            require(rgb != (activity.ui().danger & 0xFFFFFF), "Unlocked lock words still in the danger red");
        });
        screenshot("home-unlocked");
        checks.add(theme() + ": the unlocked lock switch's words use the unlocked ink (4.5:1 on the track, LockThumbInkTest)");
    }

    /** Widgets Home's Battery card: Power red for a signed draw (UT5 MAX), plain for an unsigned one (GT3 Max). */
    @SuppressWarnings("unchecked") private void batteryPower() throws Exception {
        main(() -> invoke(activity, "select", new Class<?>[]{String.class}, "home")); settle();
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> {
            Object battery = tile("battery"); TextView watts = battery == null ? null : ((Map<String, TextView>) field(battery, "amounts")).get("power_w");
            ok.set(watts != null && watts.getText().toString().matches(".*\\d.*")); }); return ok.get(); }, "The Battery card shows no Power");
        String pid = activity.service().ble.simulationModel();
        boolean unsigned = pid.equals("24182");
        main(() -> {
            ((View) field(activity, "scroll")).scrollTo(0, 0);
            TextView watts = ((Map<String, TextView>) field(tile("battery"), "amounts")).get("power_w");
            int color = watts.getCurrentTextColor();
            if (unsigned) require(color == activity.ui().text, "GT3 Max (unsigned current): Power is tinted " + Integer.toHexString(color) + " for " + watts.getText());
            else require(color == activity.ui().danger, "UT5 MAX draw: Power is not red, " + Integer.toHexString(color) + " for " + watts.getText());
        });
        screenshot(unsigned ? "battery-gt3-unsigned" : "battery-ut5-draw");
        checks.add(theme() + ": Battery card Power " + (unsigned ? "plain on the GT3 Max (unsigned)" : "red on the UT5 MAX's draw"));
    }

    /** The GT3 Max's Controls page: no limited-model banner, no Identify. */
    private void controlsPage() throws Exception {
        HubTestPages.reach(runner(), activity, "controls"); settle();
        main(() -> { activity.service().ble.tickSimulation(); activity.redraw(); }); settle();
        main(() -> {
            BleController ble = activity.service().ble;
            Object screen = HubTestPages.part(activity, "ControlsScreen");
            require(!ble.limitedBanner() && ((View) field(screen, "readOnlyBanner")).getVisibility() != View.VISIBLE, "An identified GT3 Max shows the limited-model banner");
            require(((View) field(screen, "identifyAction")).getVisibility() != View.VISIBLE, "Identify shown for an identified model");
            require(text(root(), "Limited controls on this model") == null, "The banner's words are on screen");
        });
        screenshot("controls-gt3");
        checks.add(theme() + ": the GT3 Max's Controls page has no limited-model banner");
    }

    /** Group S's charge limit tile at the unset 0: "Default (80%)", said without "unreadable"; 87 stays unreadable. */
    @SuppressWarnings("unchecked") private void chargeLimitTile() throws Exception {
        main(() -> invoke(activity, "select", new Class<?>[]{String.class}, "home")); settle();
        setChargeLimit(0);
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> {
            View grid = root().findViewWithTag("setting-tiles");
            ok.set(grid != null && described(grid, "Charge limit, Default (80%)") && !described(grid, "Charge limit, —")); }); return ok.get(); },
                "The charge limit's unset 0 does not read Default (80%) on its tile");
        main(() -> {
            View grid = root().findViewWithTag("setting-tiles");
            require(!descriptionContains(grid, "unreadable"), "A labelled sentinel is said as unreadable");
            require(text(grid, "Default (80%)") != null, "The tile does not show Default (80%)");
        });
        screenshot("home-charge-limit-default");
        setChargeLimit(87);
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> {
            View grid = root().findViewWithTag("setting-tiles"); ok.set(grid != null && described(grid, "Charge limit, —, unreadable value")); }); return ok.get(); },
                "A charge limit with no label (87) is not unreadable");
        setChargeLimit(80);
        checks.add(theme() + ": group S's charge limit tile shows and says Default (80%) for the unset 0; 87 stays unreadable");
    }

    /** Energy recovery Off tried from Experimental controls on group S (simulator, memory only), then set back. */
    private void energyOffTry() throws Exception {
        main(() -> require(activity.service().ble.set("energy_recovery", 30), "Simulator refused energy recovery Low")); settle();
        await(() -> energy() == 30, "Energy recovery did not read Low");
        HubTestPages.reach(runner(), activity, "service.experimental"); settle();
        Object more = HubTestPages.part(activity, "MoreScreen");
        main(() -> {
            View row = root().findViewWithTag("lab-row-energy_recovery"); require(row != null && row.isShown(), "No Experimental controls row for energy recovery");
            row.requestRectangleOnScreen(new Rect(0, 0, row.getWidth(), row.getHeight()), true);
        }); settle();
        screenshot("lab-energy-row");
        main(() -> root().findViewWithTag("lab-row-energy_recovery").performClick()); settle();
        main(() -> {
            Object sheet = field(more, "labSheet"); require(sheet != null, "The energy recovery Try sheet did not open");
            View off = sheetBody(sheet).findViewWithTag("lab-option-0"); require(off != null, "The Try sheet offers no Off"); off.performClick();
        }); settle();
        main(() -> {
            Object sheet = field(more, "labSheet"); String shown = texts(sheetBody(sheet));
            require(shown.contains("Untested on "), "The Try sheet does not say untested: " + shown.replace('\n', '|'));
            // The standard caveat (council review 6251818003, F04): the official app doesn't offer Off here; never "N other models".
            require(shown.contains(T.moreLabWhyNone()) && !shown.contains("other model"), "The Try sheet lacks the standard 'may do nothing here' caveat: " + shown.replace('\n', '|'));
            TextView warn = (TextView) field(sheet, "warn");
            require(warn.isShown() && T.controlsExperimentalEnergyRecovery().contentEquals(warn.getText()), "Off without the motor-braking caution: " + warn.getText());
            require(((View) field(sheet, "go")).isEnabled(), "Try Off disabled");
            for (int value : new int[]{30, 60, 90}) require(sheetBody(sheet).findViewWithTag("lab-option-" + value) != null, "The Try sheet lacks " + value);
        });
        screenshot("lab-energy-sheet-off");
        main(() -> ((View) field(field(more, "labSheet"), "go")).performClick()); settle();
        await(() -> energy() == 0, "The simulated try did not set Off");
        main(() -> {
            View back = (View) field(field(more, "labSheet"), "back");
            require(back.isShown() && back.isEnabled() && ((TextView) back).getText().toString().contains("Low"), "Set back to Low missing: " + ((TextView) back).getText());
            // Scooter settings keep Low–High and show the Off the try left.
            CapabilityResolver.Decision usual = activity.service().ble.decision("energy_recovery");
            require(Arrays.equals(usual.values(), new int[]{30, 60, 90}) && !usual.allows(0) && "Off".equals(usual.label(0)), "Scooter settings energy recovery " + usual);
        });
        screenshot("lab-energy-sheet-tried");
        main(() -> ((View) field(field(more, "labSheet"), "back")).performClick()); settle();
        await(() -> energy() == 30, "Set back did not restore Low");
        main(() -> { Object sheet = field(more, "labSheet"); if (sheet != null) ((AlertDialog) field(sheet, "dialog")).dismiss(); }); settle();
        checks.add(theme() + ": energy recovery Off tried from Experimental controls on group S with the motor-braking caution and the standard 'may do nothing here' caveat, then set back to Low in one tap; Scooter settings keep Low–High");
        cleanEnergyCircleAtOff();
    }

    /**
     * Clean Home's energy recovery circle on group S at the Off a kept try leaves (council review 6251818003, F01): drawn
     * off and said Off, though Scooter settings never offer Off there; at Low it is drawn on again.
     */
    private void cleanEnergyCircleAtOff() throws Exception {
        main(() -> require(settings().edit().putString("home_style", "clean").putBoolean("home_whats_new_shown", true)
                .putString("home_quick_v1_" + profileId, "riding,record,feature:energy_recovery,feature:headlight").commit(), "Clean fixture settings failed"));
        // The readback a kept Off try leaves (set on the simulator itself: the ordinary row can't send Off here).
        main(() -> { invoke(field(activity.service().ble, "simulation"), "setUnoffered", new Class<?>[]{String.class, int.class}, "energy_recovery", 0);
            activity.service().ble.tickSimulation(); });
        await(() -> energy() == 0, "The simulator did not read energy recovery Off");
        main(() -> invoke(activity, "select", new Class<?>[]{String.class}, "home")); settle();
        main(() -> { activity.service().ble.tickSimulation(); activity.redraw(); }); settle();
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> { View c = root().findViewWithTag("quick-action:feature:energy_recovery");
            ok.set(c != null && c.isShown() && String.valueOf(c.getContentDescription()).contains("Off")); }); return ok.get(); },
                "Clean Home shows no energy recovery quick action saying Off");
        main(() -> {
            View circle = root().findViewWithTag("quick-action:feature:energy_recovery");
            require(!circle.isSelected(), "Clean's energy recovery circle is drawn on at a kept Off: " + circle.getContentDescription());
            circle.requestRectangleOnScreen(new Rect(0, 0, circle.getWidth(), circle.getHeight()), true);
        }); settle();
        screenshot("clean-energy-off");
        main(() -> require(activity.service().ble.set("energy_recovery", 30), "Simulator refused energy recovery Low")); settle();
        await(() -> energy() == 30, "Energy recovery did not read Low");
        main(() -> { activity.service().ble.tickSimulation(); activity.redraw(); }); settle();
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> { View c = root().findViewWithTag("quick-action:feature:energy_recovery");
            ok.set(c != null && c.isSelected()); }); return ok.get(); }, "Clean's energy recovery circle is not drawn on at Low");
        main(() -> require(settings().edit().putString("home_style", "widgets").remove("home_quick_v1_" + profileId).commit(), "Restoring Widgets Home failed"));
        checks.add(theme() + ": Clean Home's energy recovery circle on group S is drawn off and said Off at a kept Off try, on again at Low");
    }
    private int energy() { AtomicReference<Integer> v = new AtomicReference<>(-1); main(() -> { Integer n = activity.service().ble.featureValue("energy_recovery"); v.set(n == null ? -1 : n); }); return v.get(); }
    private View sheetBody(Object sheet) { return ((AlertDialog) field(sheet, "dialog")).getWindow().getDecorView(); }
    private static String texts(View view) {
        StringBuilder out = new StringBuilder();
        if (view instanceof TextView && view.isShown()) out.append(((TextView) view).getText()).append('\n');
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) out.append(texts(((ViewGroup) view).getChildAt(i)));
        return out.toString();
    }

    /**
     * #965 F05 and F06: a one-row card of four Setting tiles (the review's case: "Default (80%)" could be cut before its
     * number at 344 dp). The unset 0 shows whole: "Default (80%)" where it fits, else its short form "80%", never cut; at
     * 344 dp the short one. It keeps the Controls row's "can't change" meaning: muted (no lead-tile accent), said with the
     * row's words, and a tap says why instead of opening choices the resolver would refuse. An offered 80 reads as usual.
     */
    private void narrowChargeLimitTile() throws Exception {
        main(() -> {
            // The live Home's own config (as ModelHomeValidation changes it): a fresh DashboardConfig isn't what it renders.
            DashboardConfig config = (DashboardConfig) field(field(activity, "screen"), "config");
            DashboardConfig.Widget tiles = null; for (DashboardConfig.Widget w : config.widgets) if (w.type.equals("shortcuts")) tiles = w;
            require(tiles != null, "No Setting tiles");
            tiles.quickActions.clear(); tiles.quickActions.addAll(Arrays.asList("feature:charge_limit", "feature:headlight", "feature:auto_sensor", "feature:turn_sound"));
            // One grid row tall, so the four stay on one row (QuickAccessGrid.measureTiles wraps only into rows the height holds).
            for (DashboardLayout.Cell cell : tiles.layouts.values()) cell.h = 1;
            config.save(); invoke(field(activity, "screen"), "render", new Class<?>[0]);
        });
        settle();
        setChargeLimit(0);
        // The simulator keeps the variant's domain (CapabilityResolver.decide's simulation branch never answers VALUE_UNKNOWN),
        // so here the resolver doesn't refuse the sentinel; on a real scooter it does, and QuickAccessActionsTest holds that
        // case. Whatever the decision, the tile must match it: refused, it says the Controls row's words, muted; otherwise
        // it reads as a plain value.
        AtomicReference<Boolean> refusedHere = new AtomicReference<>(false);
        main(() -> refusedHere.set(com.jjricks.volt.QuickAccessActions.sentinelRefused(activity.service().ble.decision("charge_limit"), 0)));
        String spoken = refusedHere.get() ? "Charge limit, Default (80%), unknown value · can't change safely" : "Charge limit, Default (80%), open";
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> {
            View grid = root().findViewWithTag("setting-tiles"); ok.set(grid != null && described(grid, spoken)); }); return ok.get(); },
                "The unset charge limit's tile does not say \"" + spoken + "\" (refused here: " + refusedHere.get() + ")");
        main(() -> {
            View grid = root().findViewWithTag("setting-tiles");
            List<?> cells = (List<?>) field(grid, "cells");
            require(cells.size() == 4 && (int) field(grid, "columns") == 4, "Not a one-row card of four tiles: " + cells.size() + " in " + field(grid, "columns") + " columns");
            Object cell = null; for (Object c : cells) if (((com.jjricks.volt.QuickAccessActions.Entry) field(c, "entry")).id.equals("feature:charge_limit")) cell = c;
            require(cell != null, "No charge limit tile");
            require("Default (80%)".equals(field(cell, "fullValue")) && "80%".equals(field(cell, "shortValue")), "The tile's rungs are " + field(cell, "fullValue") + " / " + field(cell, "shortValue"));
            TextView value = (TextView) field(cell, "value");
            String shown = value.getText().toString();
            require(shown.equals("Default (80%)") || shown.equals("80%"), "The tile shows " + shown);
            float room = value.getWidth() - value.getTotalPaddingLeft() - value.getTotalPaddingRight();
            require(value.getPaint().measureText(shown) <= room + 1 && (value.getLayout() == null || value.getLayout().getEllipsisCount(0) == 0),
                    "The tile's value is cut: " + shown + " in " + room + " px");
            if (args.getString("size_label", "").equals("344")) require(shown.equals("80%"), "At 344 dp the narrow tile shows " + shown + ", not its short form");
            if (refusedHere.get())
                require(value.getCurrentTextColor() == activity.ui().muted && !(boolean) field(cell, "highlighted"), "The refused sentinel isn't muted: " + Integer.toHexString(value.getCurrentTextColor()));
            else require(!descriptionContains(grid, "can't change"), "A sentinel the resolver allows here still reads as refused");
            checks.add(theme() + " " + args.getString("size_label", "") + ": a one-row card of four shows the unset charge limit as " + shown + ", whole"
                    + (refusedHere.get() ? ", muted, with the row's words" : " (the simulator doesn't refuse it, so it reads as a plain value)"));
        });
        screenshot("home-charge-limit-narrow");
        if (refusedHere.get()) {
            main(() -> invoke(activity, "quickAction", new Class<?>[]{String.class}, "feature:charge_limit")); settle();
            main(() -> require(field(activity, "choiceSheet") == null && field(activity, "controlDialog") == null, "A tap on the refused sentinel opened choices"));
            checks.add(theme() + ": its tap opens no choices (it says why, as the row does)");
        }
        setChargeLimit(80);
        await(() -> { AtomicReference<Boolean> ok = new AtomicReference<>(false); main(() -> {
            View grid = root().findViewWithTag("setting-tiles"); ok.set(grid != null && described(grid, "Charge limit, 80%") && !descriptionContains(grid, "can't change")); }); return ok.get(); },
                "An offered charge limit still reads as refused");
        checks.add(theme() + ": an offered 80% reads as usual, not refused");
    }

    private void setChargeLimit(int value) throws Exception {
        main(() -> {
            invoke(field(activity.service().ble, "simulation"), "setUnoffered", new Class<?>[]{String.class, int.class}, "charge_limit", value);
            activity.service().ble.tickSimulation(); activity.redraw();
        });
        settle();
    }

    private Object tile(String type) {
        Object screen = field(activity, "screen");
        if (screen == null || !screen.getClass().getSimpleName().equals("DashboardScreen") || !(field(screen, "tiles") instanceof List)) return null;
        for (Object tile : (List<?>) field(screen, "tiles")) if (((DashboardConfig.Widget) field(tile, "widget")).type.equals(type)) return tile;
        return null;
    }
    private String theme() { return args.getString("theme", "dark"); }
    private boolean light() { return theme().equals("light"); }
    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing a physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter", "pending_documents", "control_evidence", "onboarding"})
            require(prefs(name).getAll().isEmpty(), "Refusing existing private preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing private data");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant Nearby permission on the emulator first");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class);
        require(manager == null || manager.getAdapter() == null || !manager.getAdapter().isEnabled(), "Emulator Bluetooth must stay off");
    }
    /** Some shown view under root has a content description starting with this text. */
    private static boolean described(View view, String prefix) {
        CharSequence d = view.getContentDescription();
        if (view.isShown() && d != null && d.toString().startsWith(prefix)) return true;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) if (described(((ViewGroup) view).getChildAt(i), prefix)) return true;
        return false;
    }
    private static boolean descriptionContains(View view, String part) {
        CharSequence d = view.getContentDescription();
        if (view.isShown() && d != null && d.toString().contains(part)) return true;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) if (descriptionContains(((ViewGroup) view).getChildAt(i), part)) return true;
        return false;
    }
    private static TextView text(View view, String text) {
        if (view instanceof TextView && view.isShown() && text.contentEquals(((TextView) view).getText())) return (TextView) view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) { TextView found = text(((ViewGroup) view).getChildAt(i), text); if (found != null) return found; }
        return null;
    }
    private void screenshot(String label) throws Exception {
        File dir = new File(getTargetContext().getExternalFilesDir(null), "controls-touchups-validation"); require(dir.isDirectory() || dir.mkdirs(), "Screenshot directory unavailable");
        File file = new File(dir, args.getString("size_label", "size") + "-" + theme() + "-" + label + ".png");
        android.graphics.Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(runner(), file);
    }
    private View root() { return (View) field(activity, "root"); }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(400); waitForIdleSync(); }
    private void main(ThrowingRunnable task) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { task.run(); } catch (Throwable t) { failure.set(t); } });
        if (failure.get() instanceof RuntimeException) throw (RuntimeException) failure.get();
        if (failure.get() instanceof Error) throw (Error) failure.get();
        if (failure.get() != null) throw new IllegalStateException(failure.get());
    }
    private interface ThrowingRunnable { void run() throws Exception; }
    private void await(BooleanSupplier condition, String message) {
        long until = SystemClock.uptimeMillis() + 10000;
        while (SystemClock.uptimeMillis() < until) { if (condition.getAsBoolean()) return; SystemClock.sleep(150); }
        require(condition.getAsBoolean(), message);
    }
    private void require(boolean condition, String message) { assertions++; if (!condition) throw new IllegalStateException(message); }
    private Object field(Object target, String name) {
        if (target == null) return null;
        for (Class<?> type = target.getClass(); type != null; type = type.getSuperclass()) {
            try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); }
            catch (NoSuchFieldException ignored) { }
            catch (IllegalAccessException e) { throw new IllegalStateException(e); }
        }
        throw new IllegalStateException("No field " + name + " on " + target.getClass().getName());
    }
    private Object invoke(Object target, String name, Class<?>[] types, Object... values) {
        for (Class<?> type = target.getClass(); type != null; type = type.getSuperclass()) {
            try { Method m = type.getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, values); }
            catch (NoSuchMethodException ignored) { }
            catch (java.lang.reflect.InvocationTargetException e) { throw new IllegalStateException(e.getCause()); }
            catch (IllegalAccessException e) { throw new IllegalStateException(e); }
        }
        throw new IllegalStateException("No method " + name);
    }
}
