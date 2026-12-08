package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;

/** Catalog/normalization checks, including the boundary that keeps security approvals in their menus. */
public final class QuickAccessActionsTest {
    private static int checks;
    private static void check(boolean condition, String message) {
        checks++; if (!condition) throw new AssertionError(message);
    }
    public static void main(String[] args) {
        check(QuickAccessActions.normalize(null).equals(Arrays.asList("lights", "controls", "stats", "rides")), "legacy defaults");
        check(QuickAccessActions.normalize(Arrays.asList()).equals(Arrays.asList("lights", "controls")), "minimum size");
        check(QuickAccessActions.normalize(Arrays.asList("feature:traction_control", "feature:traction_control", "shell:reboot", "wrong"))
                .equals(Arrays.asList("feature:traction_control", "lights")), "unknown and duplicate actions never execute");
        HashSet<String> seen = new HashSet<>();
        ArrayList<String> all = new ArrayList<>();
        for (QuickAccessActions.Entry entry : QuickAccessActions.catalog()) {
            check(seen.add(entry.id), "unique action ID");
            check(QuickAccessActions.find(entry.id) == entry, "stable lookup");
            check(!entry.label.isEmpty() && !entry.icon.isEmpty() && !entry.group.isEmpty(), "complete label metadata");
            all.add(entry.id);
        }
        check(QuickAccessActions.normalize(all).size() == 8, "maximum size");
        check(QuickAccessActions.normalize(Arrays.asList("feature:maximum_speed"), 1, 4)
                .equals(Arrays.asList("feature:maximum_speed")), "setting tiles keep a single shortcut");
        check(QuickAccessActions.normalize(Arrays.asList(), 1, 4).equals(Arrays.asList("lights")), "setting tiles minimum");
        check(QuickAccessActions.normalize(all, 1, 4).equals(all.subList(0, 4)), "setting tiles maximum");
        check(QuickAccessActions.normalize(null, 1, 4).equals(QuickAccessActions.defaultIds()), "setting tiles legacy");
        check(QuickAccessActions.find(null) == null && QuickAccessActions.find("nonsense") == null, "invalid IDs");
        check(QuickAccessActions.find("feature:traction_control").directToggle(), "traction is a direct toggle");
        check(QuickAccessActions.find("charge_done_by").directToggle(), "done-by has an on/off cue");
        check(!QuickAccessActions.find("charge_done_time").directToggle(), "done-by time opens the picker");
        check(QuickAccessActions.find("charge_done_by").feature() == null, "local scheduling is not a BLE command");
        check(QuickAccessActions.normalize(Arrays.asList("charge_done_by", "charge_done_time"), 1, 4)
                .equals(Arrays.asList("charge_done_by", "charge_done_time")), "schedule shortcuts survive saved-layout normalization");
        check(!QuickAccessActions.find("feature:start_speed").directToggle(), "kick start opens its range editor");
        check(!QuickAccessActions.find("feature:energy_recovery").directToggle(), "energy recovery opens choices");
        check(!QuickAccessActions.find("feature:proximity_key").directToggle(), "proximity keeps PIN and bond approval flow");
        check(!QuickAccessActions.find("feature:pin").directToggle(), "PIN stays in security menu");
        for (ScooterCommands.Feature feature : ScooterCommands.catalog()) {
            QuickAccessActions.Entry entry = QuickAccessActions.find("feature:" + feature.key);
            check(entry != null && entry.feature() == feature, "every named feature has a shortcut");
            check(!feature.experimental || !entry.directToggle(), "experimental settings retain inspection confirmation");
            check(!feature.sensitive || !entry.directToggle(), "sensitive settings never direct-toggle");
        }
        try { QuickAccessActions.catalog().clear(); throw new AssertionError("catalog mutable"); }
        catch (UnsupportedOperationException expected) { checks++; }
        labelledValues();
        System.out.println("QuickAccessActionsTest: " + checks + " checks passed");
    }

    /**
     * Home's tiles and Clean Home's circles (QuickAccessGrid) show a choice control's value by its label, as the Controls
     * row does: a mapped choice, the variant's labelled sentinel (the charge limit's unset 0, "Default (80%)") or a shown
     * setting (kick-start 0–2 km/h beside a 3–5 km/h row). Only a value with no label is unreadable (#933 F02; before 2.0.8
     * the sentinel showed "—" and said ", unreadable value").
     */
    private static void labelledValues() {
        DeviceDescriptor groupS = ModelRegistryTest.advertised("24431");
        CapabilityResolver.Decision limit = CapabilityResolver.decide("charge_limit", groupS, StatusFields.NONE, null);
        check(limit.variant != null && limit.variant.sentinel == 0 && limit.values().length > 0, "group S maps the charge limit with its sentinel: " + limit);
        check(QuickAccessActions.labelled(limit, 0) && "Default (80%)".equals(limit.oemLabel(0)), "the charge limit's unset 0 is labelled Default (80%)");
        for (int v : limit.values()) check(QuickAccessActions.labelled(limit, v), "an offered charge limit is labelled: " + v);
        for (int v : new int[] {1, 79, 87, 101, 255}) check(!QuickAccessActions.labelled(limit, v), "a charge limit with no label stays unreadable: " + v);
        // A shown setting: kick-start held to 3–5 km/h by region shows 0–2 km/h as the current value.
        DeviceDescriptor eu = OemControlsTest.model("25462", "EU");
        CapabilityResolver.Decision start = CapabilityResolver.decide("start_speed", eu, StatusFields.NONE, null);
        check(start.variant != null && start.variant.shows(1) && !start.allows(1), "the EU GT5 Max shows kick-start below 3 km/h without offering it: " + start);
        for (int v = 0; v <= 5; v++) check(QuickAccessActions.labelled(start, v), "a shown or offered kick-start is labelled: " + v);
        check(!QuickAccessActions.labelled(start, 9), "a kick-start outside both stays unreadable");
        // A variant with no sentinel and no shown values: only its choices (a Top speed reading 0 stays unreadable).
        CapabilityResolver.Decision speed = CapabilityResolver.decide("maximum_speed", ModelRegistryTest.advertised("24431"), StatusFields.NONE, null);
        if (speed.variant != null && speed.values().length > 0) {
            check(speed.variant.sentinel < 0 && !QuickAccessActions.labelled(speed, 0), "Top speed 0 is unreadable");
            for (int v : speed.values()) check(QuickAccessActions.labelled(speed, v), "an offered Top speed is labelled: " + v);
        }
    }
}
