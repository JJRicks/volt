package com.jjricks.volt;

import java.math.BigDecimal;
import java.util.*;

/**
 * 2.0.7 (N2): what each manual prints for a maintenance task, shown on its "From the {model} manual" row. The shipped
 * table, row by row, against the research table (work notes SPECS.md, read from NAVEE's PDFs on 2026-12-01): which
 * model and task has a printed number, which instruction line, which page. Then the psi to bar rounding, the printed
 * decimals, the English and German text, the app's units (which these numbers don't follow), and the models with no
 * data (the S65C, whose PDF could not be fetched again, and the UT5 Max, until the owner's printed pages are read).
 * Static data only: nothing new is stored, so there is no backup round trip to test.
 */
public final class MaintenanceSpecsTest {
    private static int checks;
    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }
    private static void same(String expected, String actual, String message) {
        String shown = actual.replace(' ', ' ').replace(' ', ' ');
        check(expected.equals(shown), message + ": expected <" + expected + "> but was <" + shown + ">");
    }

    public static void main(String[] args) {
        Locale phone = Locale.getDefault();
        try {
            Locale.setDefault(Locale.US);
            T.install(null);
            everyModelAsResearched();
            noOrphanSheets();
            noData();
            rounding();
            printedValues();
            englishText();
            unitsDontMatter();
            germanDigits();
        } finally {
            T.install(null);
            Locale.setDefault(phone);
        }
        System.out.println("MaintenanceSpecsTest: " + checks + " checks passed (every model as researched, no data for the S65C and UT5 Max, psi to bar, printed decimals, English and German text, units)");
    }

    // ---- The research table (SPECS.md), written out row by row -----------------------------------

    private static final String NONE = "-";
    private static final String PSI = "psi 45-50", TORQUE_30 = "torque 3.0 0.5", TORQUE_48 = "torque 4.8 0.2";

    /** "model|task|value|instruction|page" for every row SPECS.md gives a value or an instruction. */
    private static Set<String> expected() {
        Set<String> rows = new TreeSet<>();
        // Stem screw 3.0 ± 0.5 N·m, no tire pressure, battery storage every 60 days, pages 09 and 10.
        for (String m : new String[]{"GT3", "GT3 Pro", "GT3 Max", "V25i Pro II", "V40i Pro II", "V50i Pro II"})
            withBattery(rows, m, null, TORQUE_30, "BRAKE_NUT", "09", "10");
        for (String m : new String[]{"ST3", "ST3 Pro"}) withBattery(rows, m, null, TORQUE_30, "BRAKE_BOTH", "09", "10");
        for (String m : new String[]{"K100", "K100 Pro", "K100 Max"}) withBattery(rows, m, null, TORQUE_30, "BRAKE_NUT", "08", "09");
        // 45-50 psi, stem screw 4.8 ± 0.2 N·m, no battery row.
        for (String m : new String[]{"S40", "S60"}) common(rows, m, PSI, TORQUE_48, "BRAKE_NUT", "07", "08");
        for (String m : new String[]{"V40i Pro", "V50i Pro", "V40i"}) common(rows, m, PSI, TORQUE_48, "BRAKE_DISC", "07", "08");
        common(rows, "V40 Pro", PSI, TORQUE_48, "BRAKE_DISC", "05", "06");
        for (String m : new String[]{"V25", "V25i Pro"}) common(rows, m, PSI, TORQUE_48, "BRAKE_NUT", "06", "07");
        return rows;
    }

    private static void common(Set<String> rows, String model, String pressure, String torque, String brake, String first, String second) {
        if (pressure != null) rows.add(row(model, MaintenanceDefaults.TIRE_PRESSURE, pressure, "INFLATE", first));
        rows.add(row(model, MaintenanceDefaults.TIRE_TREAD, NONE, "TREAD", first));
        rows.add(row(model, MaintenanceDefaults.BOLTS_FOLDING, torque, "STEM_SCREW", first));
        rows.add(row(model, MaintenanceDefaults.BRAKES, NONE, brake, second));
        rows.add(row(model, MaintenanceDefaults.STEERING, NONE, "STEERING", second));
    }

    private static void withBattery(Set<String> rows, String model, String pressure, String torque, String brake, String first, String second) {
        common(rows, model, pressure, torque, brake, first, second);
        rows.add(row(model, MaintenanceDefaults.BATTERY_STORAGE, NONE, "BATTERY", second));
    }

    private static String row(String model, String task, String value, String instruction, String page) {
        return model + "|" + task + "|" + value + "|" + instruction + "|" + page;
    }

    private static String describe(MaintenanceDefaults.Value value) {
        if (value == null) return NONE;
        return value.kind == MaintenanceDefaults.Value.Kind.PSI_RANGE ? "psi " + value.first + "-" + value.second : "torque " + value.first + " " + value.second;
    }

    /** Every interval in the shipped table: a spec exactly where the research table has one, with its value, line and page. */
    private static void everyModelAsResearched() {
        Set<String> shipped = new TreeSet<>();
        for (MaintenanceDefaults.Interval interval : MaintenanceDefaults.table()) {
            MaintenanceDefaults.Spec spec = MaintenanceDefaults.spec(interval);
            if (spec == null) continue;
            check(spec.source == interval.source, interval.model + " " + interval.task + ": cites its interval's own page");
            check(!shipped.contains(row(interval.model, interval.task, describe(spec.value), spec.instruction.name(), spec.source.page)), "one row each");
            shipped.add(row(interval.model, interval.task, describe(spec.value), spec.instruction.name(), spec.source.page));
        }
        Set<String> expected = expected();
        Set<String> missing = new TreeSet<>(expected); missing.removeAll(shipped);
        Set<String> extra = new TreeSet<>(shipped); extra.removeAll(expected);
        check(missing.isEmpty(), "rows in the research table but not shown: " + missing);
        check(extra.isEmpty(), "rows shown but not in the research table: " + extra);
        check(shipped.size() == 95, "95 rows (19 models; the S65C and UT5 Max have none), not " + shipped.size());
        // The battery line says "every 60 days": only on a 60-day interval.
        for (MaintenanceDefaults.Interval interval : MaintenanceDefaults.table()) {
            MaintenanceDefaults.Spec spec = MaintenanceDefaults.spec(interval);
            if (spec != null && spec.instruction == MaintenanceDefaults.Instruction.BATTERY) check(interval.days == 60, interval.model + ": battery line on a 60-day interval");
        }
    }

    /** Every sheet names a model in the table, once; a sheet with a pressure belongs to a model with a tire pressure row. */
    private static void noOrphanSheets() {
        Set<String> models = new TreeSet<>();
        for (MaintenanceDefaults.Interval interval : MaintenanceDefaults.table()) models.add(MaintenanceDefaults.sheetKey(interval.model));
        for (String key : MaintenanceDefaults.sheetKeys()) check(models.contains(key), "sheet " + key + " names a model in the table");
        Set<String> without = new TreeSet<>(models); without.removeAll(MaintenanceDefaults.sheetKeys());
        check(without.equals(new TreeSet<>(Arrays.asList("s65c", "ut5max"))), "only the S65C and the UT5 Max have no sheet: " + without);
        same("ut5max", MaintenanceDefaults.sheetKey(" UT5  MAX "), "a sheet key ignores case and spaces");
    }

    /** The S65C and the UT5 Max (any case) show their intervals and nothing new; an unknown model has no rows at all. */
    private static void noData() {
        for (String model : new String[]{"S65C", "UT5 Max", "UT5 MAX", "ut5 max"}) {
            MaintenanceDefaults.Result result = MaintenanceDefaults.forModel(model);
            check(result.kind == MaintenanceDefaults.Kind.LISTED && !result.intervals.isEmpty(), model + " still lists its intervals");
            for (MaintenanceDefaults.Interval interval : result.intervals) {
                MaintenanceDefaults.Spec spec = MaintenanceDefaults.spec(interval);
                check(spec == null, model + " " + interval.task + ": nothing new");
                same("", MaintenanceView.specValue(spec), model + " " + interval.task + ": no number");
            }
        }
        check(MaintenanceDefaults.forModel("N65").intervals.isEmpty(), "a model with no manual has no rows");
        check(MaintenanceDefaults.spec(null) == null, "no interval, no spec");
        // An interval outside the table (a fixture) for a model with a sheet: its own page is cited.
        MaintenanceDefaults.Source fixture = new MaintenanceDefaults.Source("Fixture", "2026-03", "99");
        MaintenanceDefaults.Spec s40 = MaintenanceDefaults.spec(new MaintenanceDefaults.Interval("S40", MaintenanceDefaults.TIRE_PRESSURE, null, 0, 1, fixture));
        check(s40 != null && s40.source == fixture, "a spec cites the interval it is shown with");
        check(MaintenanceDefaults.spec(new MaintenanceDefaults.Interval("S40", MaintenanceDefaults.LIGHTS, null, 0, 1, fixture)) == null, "no manual line for a task the schedule doesn't have");
        check(MaintenanceDefaults.spec(new MaintenanceDefaults.Interval("GT3", MaintenanceDefaults.TIRE_PRESSURE, null, 0, 1, fixture)) == null, "no pressure where the manual prints none");
        check(MaintenanceDefaults.spec(new MaintenanceDefaults.Interval("GT3", MaintenanceDefaults.BATTERY_STORAGE, null, 30, 0, fixture)) == null, "the 60-day line never on another interval");
    }

    /** psi to bar, half up to one decimal (1 psi = 0.0689475729 bar). */
    private static void rounding() {
        String[][] cases = {{"45", "3.1"}, {"50", "3.4"}, {"30", "2.1"}, {"36", "2.5"}, {"29", "2.0"}, {"65", "4.5"}, {"100", "6.9"}, {"50.0", "3.4"},
                {"1", "0.1"}, {"0.7", "0.0"}, {"0.73", "0.1"}};
        for (String[] c : cases) same(c[1], MaintenanceDefaults.psiToBar(new BigDecimal(c[0])).toPlainString(), c[0] + " psi");
        same("3.1", MaintenanceDefaults.psiToBar(MaintenanceDefaults.whole(45)).toPlainString(), "the shipped 45");
        // Half up at the boundary: 0.725187... psi is 0.05 bar.
        check(new BigDecimal("0.7252").multiply(new BigDecimal("0.0689475729")).compareTo(new BigDecimal("0.05")) > 0, "fixture above 0.05 bar");
        same("0.1", MaintenanceDefaults.psiToBar(new BigDecimal("0.7252")).toPlainString(), "0.050001 bar rounds up");
        same("0.0", MaintenanceDefaults.psiToBar(new BigDecimal("0.7251")).toPlainString(), "0.049994 bar rounds down");
    }

    /** Values keep the decimals they are printed with, and refuse what no manual prints. */
    private static void printedValues() {
        same("3.0", MaintenanceDefaults.tenths(30).toPlainString(), "3.0 keeps its decimal");
        same("4.8", MaintenanceDefaults.tenths(48).toPlainString(), "tenths");
        same("45", MaintenanceDefaults.whole(45).toPlainString(), "whole");
        same("5 ± 0.2 N·m", MaintenanceView.specValue(spec("S40", "torque", MaintenanceDefaults.torque(MaintenanceDefaults.whole(5), MaintenanceDefaults.tenths(2)))), "a whole torque stays whole");
        same("45–50 psi (≈ 3.1–3.4 bar)", MaintenanceView.specValue(spec("S40", "pressure", MaintenanceDefaults.psi(MaintenanceDefaults.whole(45), MaintenanceDefaults.whole(50)))), "a range");
        long[][] badPsi = {{50, 45}, {0, 50}, {-1, 50}, {45, 0}};
        for (long[] bad : badPsi) refused(() -> MaintenanceDefaults.psi(MaintenanceDefaults.whole(bad[0]), MaintenanceDefaults.whole(bad[1])), "psi " + Arrays.toString(bad));
        long[][] badTorque = {{5, 30}, {30, 30}, {0, 1}, {30, -5}};
        for (long[] bad : badTorque) refused(() -> MaintenanceDefaults.torque(MaintenanceDefaults.tenths(bad[0]), MaintenanceDefaults.tenths(bad[1])), "torque " + Arrays.toString(bad));
        refused(() -> MaintenanceDefaults.torque(MaintenanceDefaults.tenths(30), null), "torque without tolerance");
    }

    private static void refused(Runnable make, String what) {
        try { make.run(); check(false, what + " is refused"); } catch (IllegalArgumentException expected) { checks++; }
    }

    /** A spec for a fixture interval, through the shipped sheet of a model, with another value. */
    private static MaintenanceDefaults.Spec spec(String model, String what, MaintenanceDefaults.Value value) {
        MaintenanceDefaults.Spec shipped = MaintenanceDefaults.spec(new MaintenanceDefaults.Interval(model, MaintenanceDefaults.BOLTS_FOLDING, null, 0, 3,
                new MaintenanceDefaults.Source("Fixture", "2026-03", "01")));
        check(shipped != null && shipped.value != null, model + " has a " + what);
        try {
            java.lang.reflect.Constructor<MaintenanceDefaults.Spec> make = MaintenanceDefaults.Spec.class.getDeclaredConstructor(
                    MaintenanceDefaults.Value.class, MaintenanceDefaults.Instruction.class, MaintenanceDefaults.Source.class);
            make.setAccessible(true);
            return make.newInstance(value, shipped.instruction, shipped.source);
        } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
    }

    /** The shown English: the number line and every instruction line. */
    private static void englishText() {
        same("45–50 psi (≈ 3.1–3.4 bar)", MaintenanceView.specValue(shipped("S40", MaintenanceDefaults.TIRE_PRESSURE)), "S40 tire pressure");
        same("45–50 psi (≈ 3.1–3.4 bar)", MaintenanceView.specValue(shipped("V40 Pro", MaintenanceDefaults.TIRE_PRESSURE)), "V40 Pro tire pressure");
        same("3.0 ± 0.5 N·m", MaintenanceView.specValue(shipped("GT3 Max", MaintenanceDefaults.BOLTS_FOLDING)), "GT3 Max stem screw");
        same("3.0 ± 0.5 N·m", MaintenanceView.specValue(shipped("K100 Max", MaintenanceDefaults.BOLTS_FOLDING)), "K100 Max stem screw");
        same("4.8 ± 0.2 N·m", MaintenanceView.specValue(shipped("V25i Pro", MaintenanceDefaults.BOLTS_FOLDING)), "V25i Pro stem screw");
        same("", MaintenanceView.specValue(shipped("S40", MaintenanceDefaults.STEERING)), "no number for steering");
        Map<MaintenanceDefaults.Instruction, String> lines = new EnumMap<>(MaintenanceDefaults.Instruction.class);
        lines.put(MaintenanceDefaults.Instruction.INFLATE, "Inflate the tire until its pressure is in this range.");
        lines.put(MaintenanceDefaults.Instruction.TREAD, "Check whether the tire is cracked, deformed or worn.");
        lines.put(MaintenanceDefaults.Instruction.STEM_SCREW, "Tighten the screw that connects the handlebar assembly to the stem.");
        lines.put(MaintenanceDefaults.Instruction.BRAKE_NUT, "With the scooter off and not charging, turn the nut on the screw rod counterclockwise if the brake is too tight, clockwise if it is too loose.");
        lines.put(MaintenanceDefaults.Instruction.BRAKE_DISC, "With the scooter off and not charging, loosen the screw, pull the end of the brake cable tight, then pull the disc brake rocker arm outwards if the brake is too tight or push it forwards if it is too loose, and tighten the screw again.");
        lines.put(MaintenanceDefaults.Instruction.BRAKE_BOTH, "First make sure the scooter is off and not charging. Disc brake: loosen the screw, pull the end of the brake cable tight, then pull the rocker arm outwards if too tight or push it forwards if too loose, and tighten the screw again. Mechanical brake: turn the nut on the screw rod counterclockwise if too tight, clockwise if too loose.");
        lines.put(MaintenanceDefaults.Instruction.STEERING, "Turn the handlebar 60° left and right: the turning angle should be correct and the steering free of resistance and sticking.");
        lines.put(MaintenanceDefaults.Instruction.BATTERY, "Fully charge the scooter before leaving it unused for a long time, and turn it on to charge every 60 days.");
        check(lines.size() == MaintenanceDefaults.Instruction.values().length, "every instruction has its line");
        for (Map.Entry<MaintenanceDefaults.Instruction, String> line : lines.entrySet()) same(line.getValue(), MaintenanceView.instruction(line.getKey()), line.getKey().name());
    }

    /** The app's units (km, mi, both) change a row's interval text, never its printed number. */
    private static void unitsDontMatter() {
        MaintenanceDefaults.Interval tires = interval("S40", MaintenanceDefaults.TIRE_TREAD), pressure = interval("S40", MaintenanceDefaults.TIRE_PRESSURE);
        Set<String> intervals = new HashSet<>();
        for (String units : new String[]{"km", "mi", "dual"}) {
            intervals.add(MaintenanceView.interval(MaintenanceView.suggestion(tires), units));
            same("45–50 psi (≈ 3.1–3.4 bar)", MaintenanceView.specValue(MaintenanceDefaults.spec(pressure)), "pressure in " + units);
            same("4.8 ± 0.2 N·m", MaintenanceView.specValue(MaintenanceDefaults.spec(interval("S40", MaintenanceDefaults.BOLTS_FOLDING))), "torque in " + units);
        }
        check(intervals.size() == 3, "the interval itself does follow the units: " + intervals);
    }

    /** In German the numbers take German decimals; the printed digits stay as printed. */
    private static void germanDigits() {
        T.install(new T.Source() {
            public String string(int id) { return null; }
            public String plural(int id, long quantity) { return null; }
            public String language() { return "de"; }
        });
        try {
            same("3,0 ± 0,5 N·m", MaintenanceView.specValue(shipped("GT3", MaintenanceDefaults.BOLTS_FOLDING)), "German torque");
            same("45–50 psi (≈ 3,1–3,4 bar)", MaintenanceView.specValue(shipped("S60", MaintenanceDefaults.TIRE_PRESSURE)), "German pressure");
        } finally {
            T.install(null);
        }
    }

    private static MaintenanceDefaults.Interval interval(String model, String task) {
        for (MaintenanceDefaults.Interval interval : MaintenanceDefaults.forModel(model).intervals) if (interval.task.equals(task)) return interval;
        throw new AssertionError(model + " has no " + task + " interval");
    }

    private static MaintenanceDefaults.Spec shipped(String model, String task) {
        MaintenanceDefaults.Spec spec = MaintenanceDefaults.spec(interval(model, task));
        check(spec != null, model + " " + task + " has a spec");
        return spec;
    }
}
