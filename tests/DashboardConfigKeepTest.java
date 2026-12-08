package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.Collections;
import java.util.Map;

/**
 * An unreadable stored dashboard (one malformed field from a restore, or a value that isn't a dashboard at all) shows
 * the defaults, and the stored form is kept until the rider changes something: opening Widgets Home, a slot action or a
 * model learned later never saves over it, and a backup taken meanwhile still carries it.
 */
public final class DashboardConfigKeepTest {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private static final String P = "8c1f3a52-0d7e-4b8e-9a41-5b2f6c7d8e90", KEY = "dashboard_v1_" + P;
    /** A readable two-widget dashboard whose second widget has one malformed field (expandedLayouts isn't an object). */
    static final String MALFORMED = "[{\"id\":\"n1\",\"type\":\"note\",\"title\":\"Tyres\",\"note\":\"front 2.5 bar\"},"
            + "{\"id\":\"b1\",\"type\":\"battery\",\"expandedLayouts\":5}]";
    static final String UNREADABLE = "{not a dashboard";

    public static void main(String[] args) throws Exception {
        for (String stored : new String[]{MALFORMED, UNREADABLE}) {
            String what = stored == MALFORMED ? "a malformed widget field" : "a fully unreadable dashboard";
            // Opening: the defaults are shown, nothing is saved over the stored form.
            ParityExportDashboard.Prefs prefs = prefs(stored);
            Map<String, ?> before = prefs.getAll();
            DashboardConfig config = new DashboardConfig(prefs, P, false, ModelTiles.DEFAULT);
            check(DashboardConfig.parseWidgets(stored) == null, what + " is unreadable");
            check(config.keepingUnreadable() && !config.widgets.isEmpty() && types(config.widgetsJson()).equals(types(defaults())), what + ": the defaults are shown");
            check(prefs.getAll().equals(before) && stored.equals(config.storedWidgetsJson()), what + ": opening keeps the stored form and the columns");
            // Opening again (Widgets Home reopened, the expanded window class, a slot action's reader) keeps it too.
            new DashboardConfig(prefs, P, true, ModelTiles.DEFAULT);
            DashboardConfig slots = new DashboardConfig(prefs, P);
            check(prefs.getAll().equals(before), what + ": reopening keeps the stored form");
            // A slot saved from the fallback is the rider's own action on a slot, not on the stored dashboard.
            check(slots.saveSlot(0, "Mine", 3) && stored.equals(prefs.getString(KEY, null)) && slots.keepingUnreadable(), what + ": saving a slot keeps the stored dashboard");
            // The model's Setting tiles follow on screen only (DashboardScreen.reconcileModelTiles skips the save).
            DashboardConfig adapting = new DashboardConfig(prefs, P);
            adapting.adaptSettingTiles(java.util.Arrays.asList("feature:cruise_control", "feature:timed_charging"), null);
            check(adapting.keepingUnreadable() && stored.equals(prefs.getString(KEY, null)), what + ": a learned model's tiles never save over it");

            // The rider edits after a fallback: the edit is saved, replacing the unreadable form.
            DashboardConfig editing = new DashboardConfig(prefs, P);
            editing.widgets.remove(0);
            editing.save();
            check(!editing.keepingUnreadable() && editing.widgetsJson().equals(prefs.getString(KEY, null)) && DashboardConfig.parseWidgets(prefs.getString(KEY, null)) != null,
                    what + ": the rider's edit is saved");
            check(!new DashboardConfig(prefs, P).keepingUnreadable(), what + ": once saved, it opens as the rider left it");

            // Restore defaults, a restored slot or the Widgets sheet's Import replaces it too, and ends the fallback.
            ParityExportDashboard.Prefs reset = prefs(stored);
            DashboardConfig resetting = new DashboardConfig(reset, P);
            resetting.reset();
            check(!resetting.keepingUnreadable() && types(defaults()).equals(types(reset.getString(KEY, null))), what + ": Restore defaults saves the defaults");
            ParityExportDashboard.Prefs restoring = prefs(stored);
            DashboardConfig fromSlot = new DashboardConfig(restoring, P);
            check(fromSlot.saveSlot(0, "Mine", 3) && fromSlot.restoreSlot(0) && !fromSlot.keepingUnreadable() && !stored.equals(restoring.getString(KEY, null)),
                    what + ": restoring a slot replaces it");
            ParityExportDashboard.Prefs importing = prefs(stored);
            DashboardConfig imported = new DashboardConfig(importing, P);
            check(imported.importLayouts(new String(Files.readAllBytes(new File("tests/fixtures/legacy/dashboards-v1.json").toPath()), "UTF-8"))
                    && !imported.keepingUnreadable() && importing.getString(KEY, "").contains("\"Synthetic\""), what + ": the Widgets sheet's Import replaces it");

            // A backup taken after the fallback still carries the original, and restoring it brings it back.
            backupCarriesOriginal(stored, what);
        }
        // The fallback's widgets get the same IDs on every rebuild (an open picker finds its widget again after a rotation),
        // in both window classes; Restore defaults saves fresh random ones.
        ParityExportDashboard.Prefs stable = prefs(UNREADABLE);
        java.util.List<String> compact = ids(new DashboardConfig(stable, P, false, ModelTiles.DEFAULT)), wide = ids(new DashboardConfig(stable, P, true, ModelTiles.DEFAULT));
        check(compact.equals(wide) && compact.get(0).equals(DashboardConfig.FALLBACK_ID + "0") && new java.util.HashSet<>(compact).size() == compact.size()
                && compact.equals(ids(new DashboardConfig(prefs(MALFORMED), P))), "the fallback's widget IDs are stable and distinct: " + compact);
        DashboardConfig fresh0 = new DashboardConfig(stable, P);
        fresh0.reset();
        check(!ids(fresh0).get(0).startsWith(DashboardConfig.FALLBACK_ID) && !ids(fresh0).equals(compact), "Restore defaults gives new random IDs");
        // The layout export builds its fallback with the model's Setting tiles, as Home shows them (MainActivity passes the
        // active scooter's ModelTiles.settingTiles, as DashboardScreen does).
        java.util.List<String> model = java.util.Arrays.asList("feature:cruise_control", "feature:maximum_speed");
        check(!model.equals(ModelTiles.DEFAULT), "the model's tiles differ from the generic ones");
        DashboardConfig home = new DashboardConfig(prefs(UNREADABLE), P, false, model);
        ParityExportDashboard.Prefs exporting = prefs(UNREADABLE);
        String exported = new DashboardConfig(exporting, P, false, model).exportLayouts();
        check(shortcuts(home.widgetsJson()).equals(model) && shortcuts(new org.json.JSONObject(exported).getJSONArray("widgets").toString()).equals(model)
                && UNREADABLE.equals(exporting.getString(KEY, null)), "a fallback's export carries the model's Setting tiles, as Home shows them, and saves nothing");
        check(!shortcuts(new org.json.JSONObject(new DashboardConfig(prefs(UNREADABLE), P).exportLayouts()).getJSONArray("widgets").toString()).equals(model),
                "without the model's tiles the export would differ from Home");
        // A readable dashboard and a first dashboard behave as before.
        ParityExportDashboard.Prefs first = new ParityExportDashboard.Prefs();
        DashboardConfig fresh = new DashboardConfig(first, P);
        check(!fresh.keepingUnreadable() && types(defaults()).equals(types(first.getString(KEY, null))) && first.getInt("dashboard_columns", -1) == DefaultDashboard.COLUMNS,
                "a first dashboard still saves the defaults and five columns");
        ParityExportDashboard.Prefs readable = prefs("[{\"id\":\"n1\",\"type\":\"note\"}]");
        check(!new DashboardConfig(readable, P).keepingUnreadable() && "[{\"id\":\"n1\",\"type\":\"note\"}]".equals(readable.getString(KEY, null)), "a readable dashboard opens unchanged");
        System.out.println("DashboardConfigKeepTest: " + checks + " checks passed (malformed field, unreadable, rider edit, reset, slot, import, backup)");
    }

    private static java.util.List<String> ids(DashboardConfig config) {
        java.util.List<String> result = new java.util.ArrayList<>();
        for (DashboardConfig.Widget w : config.widgets) result.add(w.id);
        return result;
    }

    /** The Setting tiles card's shortcuts in a stored or exported widgets array. */
    private static java.util.List<String> shortcuts(String widgets) {
        for (DashboardConfig.Widget w : DashboardConfig.parseWidgets(widgets)) if (w.type.equals("shortcuts")) return w.quickActions;
        return null;
    }

    private static ParityExportDashboard.Prefs prefs(String stored) {
        ParityExportDashboard.Prefs prefs = new ParityExportDashboard.Prefs();
        prefs.values.put(KEY, stored);
        prefs.values.put("dashboard_columns", 3);
        prefs.values.put("dashboard_empty_example_v1_" + P, true);
        return prefs;
    }

    /** The widget types in order (the defaults' widget IDs are new each time). */
    private static java.util.List<String> types(String json) {
        java.util.List<String> result = new java.util.ArrayList<>();
        for (DashboardConfig.Widget w : DashboardConfig.parseWidgets(json)) result.add(w.type);
        return result;
    }

    private static String defaults() {
        ParityExportDashboard.Prefs other = new ParityExportDashboard.Prefs();
        other.values.put("dashboard_columns", 3);
        other.values.put("dashboard_empty_example_v1_" + P, true);
        return new DashboardConfig(other, P).storedWidgetsJson();
    }

    private static void backupCarriesOriginal(String stored, String what) throws Exception {
        File root = Files.createTempDirectory("volt-dashboard-keep-").toFile();
        try {
            final String C = BackupArchiveTest.C;
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "phone"));
            phone.put("app_settings", "dashboard_v1_" + C, stored);
            // Widgets Home opens it over the phone's settings, then the settings are written back as Android would keep them.
            ParityExportDashboard.Prefs prefs = new ParityExportDashboard.Prefs();
            Map<String, Map<String, Object>> all = phone.preferences();
            prefs.values.putAll(all.get("app_settings"));
            check(new DashboardConfig(prefs, C).keepingUnreadable(), what + ": the phone's dashboard falls back");
            all.get("app_settings").clear(); all.get("app_settings").putAll(prefs.values); phone.write(all);
            byte[] backup = phone.export(Collections.singleton(BackupRegistry.DASHBOARDS));
            BackupTestStore other = BackupArchiveTest.phone(new File(root, "other"));
            other.restore(backup, Collections.singleton(BackupRegistry.DASHBOARDS), false, BackupArchive.SKIP);
            check(stored.equals(other.preferences().get("app_settings").get("dashboard_v1_" + C)), what + ": a backup taken after the fallback carries the original");
        } finally { AppDataArchive.deleteTree(root); }
    }
}
