package com.jjricks.volt;

import java.nio.file.Files;

/**
 * plug-v1 (ChargeSessionStore.CATCH_UP_MS): percents a gauge races through just after plug-in teach nothing, so two
 * recordings never read as disagreeing there (the What Volt has learned card said "Recordings disagree" for a GT3 Max's
 * 38–40%). Synthesized recordings only (ChargeJumpRecordings' format: each percent held for a set time at a set current).
 */
public final class PlugInCatchUpTest {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }

    private static ChargeSessionStore store() throws Exception {
        return new ChargeSessionStore(Files.createTempDirectory("plug-catch-up-test-").toFile());
    }
    private static ChargeSessionStore.Summary summary(ChargeSessionStore store) throws Exception {
        return store.snapshot().curves.get(ChargeSessionStore.key("synthetic", ChargeSessionStore.Charger.STOCK)).summary();
    }

    public static void main(String[] args) throws Exception {
        // A charge from 32% at a steady 5.5 minutes a percent, and one plugged in at 37% whose gauge catches up: 37% and 38%
        // and 39% go by in about half a minute each (37% the first, partly before the recording), then 5.5 minutes a percent.
        ChargeSessionStore store = store();
        ChargeJumpRecordings.record(store, ChargeSessionStore.Charger.STOCK, 0, new ChargeJumpRecordings.Plan().range(32, 70, 330, 1.27), false);
        ChargeJumpRecordings.record(store, ChargeSessionStore.Charger.STOCK, 1, new ChargeJumpRecordings.Plan()
                .hold(37, 40, 1.27).hold(38, 30, 1.27).hold(39, 30, 1.27).range(40, 70, 330, 1.27), false);
        ChargeSessionStore.Summary s = summary(store);
        for (int bin = 38; bin <= 39; bin++) {
            ChargeSessionStore.Summary.Bin b = s.bins.get(bin);
            check(b.coverage == ChargeSessionStore.Summary.Coverage.PROVISIONAL && b.sessions == 1 && Math.abs(b.minutes - 5.5) < .01,
                    bin + "%: the catch-up teaches nothing, the other charge's time stands (was DISAGREEING): " + b.coverage + " " + b.minutes);
        }
        check(s.bins.get(40).coverage == ChargeSessionStore.Summary.Coverage.ROBUST, "40%, held normally by both, agrees");

        // A genuinely fast charge (every percent about a minute) loses nothing: the percent after is no slower.
        ChargeSessionStore fast = store();
        ChargeJumpRecordings.record(fast, ChargeSessionStore.Charger.STOCK, 0, new ChargeJumpRecordings.Plan().range(30, 60, 60, 9), false);
        ChargeSessionStore.Summary f = summary(fast);
        for (int bin = 31; bin < 59; bin++) check(f.bins.get(bin).minutes != null, "Fast charge kept " + bin + "%");

        // A short first percent that is not three times shorter than the next is kept.
        ChargeSessionStore near = store();
        ChargeJumpRecordings.record(near, ChargeSessionStore.Charger.STOCK, 0, new ChargeJumpRecordings.Plan()
                .hold(43, 20, 1.27).hold(44, 150, 1.27).range(45, 70, 330, 1.27), false);
        check(summary(near).bins.get(44).minutes != null, "A 2.5-minute percent before 5.5-minute ones is kept");

        // Past the first five minutes nothing is dropped, however fast: the gauge's own jump stays its own rule.
        ChargeSessionStore later = store();
        ChargeJumpRecordings.record(later, ChargeSessionStore.Charger.STOCK, 0, new ChargeJumpRecordings.Plan()
                .range(40, 43, 330, 1.27).hold(43, 35, 1.27).hold(44, 35, 1.27).range(45, 70, 330, 1.27), false);
        ChargeSessionStore.Summary l = summary(later);
        check(l.bins.get(43).minutes != null && l.bins.get(44).minutes != null, "Fast percents after the first five minutes are kept");
        System.out.println("PlugInCatchUp: " + checks + " checks passed");
    }
}
