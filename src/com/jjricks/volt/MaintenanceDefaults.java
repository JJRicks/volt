package com.jjricks.volt;

import java.math.BigDecimal;
import java.util.*;

/**
 * Maintenance intervals a model's manual states, keyed by the {@link NaveeModels} name (maintenance
 * plan, section 2). One entry per interval the manual states; no entry means "not listed", never a
 * guess. Every entry needs a {@link Source}: the manual's title, edition or date, and page.
 *
 * <p>The table holds the intervals NAVEE's public user manuals state (owner answer Q41 C, researched
 * once on 2026-11-06 from NAVEE's Product Resource page, service.naveetech.com/instruction-manual/;
 * Volt itself never goes online for this). Those manuals share one "Scooter Maintenance Schedule
 * (Recommended)" table, with columns Every month / Every 3 months / Every 500 km/6 months /
 * Every 1000 km/1 year / Every 10000 km/3 years. A row's ticks run from one column to the right, and its
 * interval is that first column. Kept: tire pressure, tire tread, the handlebar screws (bolts), brake
 * adjustment, steering, and battery storage where the manual gives one number. Left out: where a manual
 * gives two numbers for the same thing (battery storage "every 30 days" in its text and "every 60 days"
 * in the table), the second screw rows, the charging row, and any model whose manual has no schedule.
 * The UT5 Max is the one model read from a printed copy: NAVEE's online UT5 Max PDF is a Quick User Guide
 * with no schedule (checked 2026-11-08), so its line cites the owner's paper manual, see {@link #PRINTED}.
 * Adding a model later is one reviewed line with its citation, plus a test.
 */
final class MaintenanceDefaults {
    /**
     * Suggested task ids (owner answer Q42: suggested names plus free text). Stable stored values;
     * the screen shows each through its catalog string. A reminder with any other name stores the
     * typed text and an empty task id.
     */
    static final String TIRE_PRESSURE = "tire_pressure", BRAKES = "brakes", BOLTS_FOLDING = "bolts_folding", LIGHTS = "lights",
            CLEAN_DRY = "clean_dry", BATTERY_STORAGE = "battery_storage";
    static final String TIRE_TREAD = "tire_tread", STEERING = "steering";
    static final List<String> TASKS = Collections.unmodifiableList(Arrays.asList(TIRE_PRESSURE, TIRE_TREAD, BRAKES, BOLTS_FOLDING, STEERING, LIGHTS,
            CLEAN_DRY, BATTERY_STORAGE));

    static boolean task(String id) { return TASKS.contains(id); }

    /** Where an interval comes from. All three parts are required. */
    static final class Source {
        final String title, edition, page;
        Source(String title, String edition, String page) {
            this.title = required(title, "title"); this.edition = required(edition, "edition"); this.page = required(page, "page");
        }
    }

    /** One manual interval: distance in km and/or time in days or months. */
    static final class Interval {
        final String model, task; final Double km; final int days, months; final Source source;
        Interval(String model, String task, Double km, int days, int months, Source source) {
            if (source == null) throw new IllegalArgumentException("source");
            if (!task(task)) throw new IllegalArgumentException("task");
            if (km != null && !(km > 0 && km <= MaintenancePolicy.MAX_KM)) throw new IllegalArgumentException("km");
            if (days < 0 || months < 0 || days > 0 && months > 0 || days > MaintenancePolicy.MAX_DAYS || months > MaintenancePolicy.MAX_MONTHS)
                throw new IllegalArgumentException("days/months");
            if (km == null && days == 0 && months == 0) throw new IllegalArgumentException("interval");
            this.model = required(model, "model"); this.task = task; this.km = km; this.days = days; this.months = months; this.source = source;
        }
    }

    enum Kind { LISTED, NOT_LISTED, UNKNOWN_MODEL }

    /** What the "From the {model} manual" row shows: the listed intervals, "No intervals listed yet", or "Unknown model". */
    static final class Result {
        final Kind kind; final List<Interval> intervals;
        private Result(Kind kind, List<Interval> intervals) { this.kind = kind; this.intervals = Collections.unmodifiableList(intervals); }
    }

    /** Each manual's schedule, one line per interval: see the class comment for how the table reads. */
    private static final List<Interval> TABLE = Collections.unmodifiableList(build());

    /**
     * NAVEE prints no edition or revision in these manuals, so the date is the month of the online PDF
     * (its upload folder, /2026/03/). A number, so the caption needs no translation.
     */
    private static final String ONLINE = "2026-03";

    /**
     * The edition of a manual read from a printed copy that states no edition or date (the owner's UT5 Max
     * manual). A dash rather than the month we read it, which would look like the manual's own date: the
     * caption shows this value untranslated, so it can't be a word.
     */
    private static final String PRINTED = "\u2014";

    private static List<Interval> build() {
        List<Interval> t = new ArrayList<>();
        // service.naveetech.com/wp-content/uploads/2026/03/NAVEE-Electric-Scooter-GT3-User-Manual.pdf, -GT3-Pro-, -GT3-Max- (one file each).
        for (String m : new String[]{"GT3", "GT3 Pro", "GT3 Max"})
            schedule(t, m, "NAVEE Electric Scooter " + m + " User Manual", "09", "10", false, true);
        // .../2026/03/NAVEE-Electric-Scooter-ST3-User-Manual.pdf, -ST3-Pro-.
        for (String m : new String[]{"ST3", "ST3 Pro"})
            schedule(t, m, "NAVEE Electric Scooter " + m + " User Manual", "09", "10", false, true);
        // .../2026/03/NAVEE-Electric-Scooter-V25i-Pro-IIV40i-Pro-IIV50i-Pro-II-User-Manual.pdf (NAVEE links it for all three).
        for (String m : new String[]{"V25i Pro II", "V40i Pro II", "V50i Pro II"})
            schedule(t, m, "NAVEE Electric Scooter V25i Pro II/V40i Pro II/V50i Pro II User Manual", "09", "10", false, true);
        // .../2026/03/NAVEE-Kids-Electric-Scooter-K100-Series-User-Manual.pdf (K100, K100 Pro and K100 Max EU).
        for (String m : new String[]{"K100", "K100 Pro", "K100 Max"})
            schedule(t, m, "NAVEE Kids Electric Scooter K100 Series User Manual", "08", "09", false, true);
        // .../2026/03/NAVEE-Elecitric-Scooter-S40-User-Manual-2.pdf, -S60-User-Manual.pdf. Battery storage: 30 or 60 days, left out.
        for (String m : new String[]{"S40", "S60"})
            schedule(t, m, "NAVEE Electric Scooter " + m + " User Manual", "07", "08", true, false);
        // .../2026/03/NAVEE-Electric-Scooter-V40i-ProV50i-Pro-User-Manual-1.pdf. Battery storage left out, as above.
        for (String m : new String[]{"V40i Pro", "V50i Pro"})
            schedule(t, m, "NAVEE Electric Scooter V40i Pro/V50i Pro User Manual", "07", "08", true, false);
        // .../2026/03/NAVEE-Electric-Scooter-V40-i-User-Manual.pdf, -V40-Pro-User-Manual.pdf, -V25-User-Manual.pdf, -V25I-Pro-User-Manual.pdf.
        schedule(t, "V40i", "NAVEE Electric Scooter V40i User Manual", "07", "08", true, false);
        schedule(t, "V40 Pro", "NAVEE Electric Scooter V40 Pro User Manual", "05", "06", true, false);
        schedule(t, "V25", "NAVEE Electric Scooter V25 User Manual", "06", "07", true, false);
        schedule(t, "V25i Pro", "NAVEE Electric Scooter V25i Pro User Manual", "06", "07", true, false);
        // .../2026/03/NAVEE-Elecitric-Scooter-S65-User-Manual.pdf: NAVEE's S65 link, a manual that names the S65C only.
        schedule(t, "S65C", "NAVEE Electric Scooter User Manual, SPU: S65C", "05", "06", true, false);
        // The owner's printed manual, pp. 14-15: no tire pressure row. Battery storage left out until p. 13's storage text is read.
        schedule(t, "UT5 Max", "NAVEE UT5 Max printed manual", PRINTED, "14", "15", false, false);
        return t;
    }

    /**
     * One manual's schedule: the first page holds the tire and screw rows, the second the brake, steering
     * and battery rows. Tire pressure ("Inflate the tire until its pressure reaches 45-50 psi") is in some
     * manuals only; battery storage ("turn it on to charge every 60 days") is kept only where the manual
     * gives that one number.
     */
    private static void schedule(List<Interval> t, String model, String title, String first, String second, boolean pressure, boolean battery) {
        schedule(t, model, title, ONLINE, first, second, pressure, battery);
    }

    private static void schedule(List<Interval> t, String model, String title, String edition, String first, String second, boolean pressure, boolean battery) {
        Source tires = new Source(title, edition, first), rest = new Source(title, edition, second);
        if (pressure) t.add(new Interval(model, TIRE_PRESSURE, null, 0, 1, tires));
        t.add(new Interval(model, TIRE_TREAD, 500.0, 0, 6, tires));
        t.add(new Interval(model, BOLTS_FOLDING, null, 0, 3, tires));
        t.add(new Interval(model, BRAKES, 500.0, 0, 6, rest));
        t.add(new Interval(model, STEERING, 1000.0, 0, 12, rest));
        if (battery) t.add(new Interval(model, BATTERY_STORAGE, null, 60, 0, rest));
    }

    // ---- What a manual prints for a task (2.0.7, N2) -------------------------------------------------

    /**
     * The manual's one instruction line for a task, shortened where it is long. One per wording, so manuals that
     * say the same share it (and its translation).
     */
    enum Instruction { INFLATE, TREAD, STEM_SCREW, BRAKE_NUT, BRAKE_DISC, BRAKE_BOTH, STEERING, BATTERY }

    /**
     * A number a manual prints for a task, kept exactly as printed: its digits and its decimals (4.8 is 48 tenths,
     * 3.0 is 30 tenths and keeps its ".0", 45 is whole).
     */
    static final class Value {
        enum Kind {
            /** A tire pressure range in psi: first is the low end, second the high end. */
            PSI_RANGE,
            /** A screw's torque in N·m: first is the torque, second its tolerance (the ± part). */
            TORQUE_NM
        }
        final Kind kind; final BigDecimal first, second;
        private Value(Kind kind, BigDecimal first, BigDecimal second) {
            if (first == null || second == null || first.signum() <= 0 || second.signum() <= 0) throw new IllegalArgumentException("number");
            if (kind == Kind.PSI_RANGE && first.compareTo(second) > 0) throw new IllegalArgumentException("range");
            if (kind == Kind.TORQUE_NM && second.compareTo(first) >= 0) throw new IllegalArgumentException("tolerance");
            this.kind = kind; this.first = first; this.second = second;
        }
    }

    /** A number printed whole: 45. */
    static BigDecimal whole(long value) { return BigDecimal.valueOf(value); }
    /** A number printed with one decimal, in tenths: tenths(48) is 4.8, tenths(30) is 3.0. */
    static BigDecimal tenths(long value) { return BigDecimal.valueOf(value, 1); }

    static Value psi(BigDecimal low, BigDecimal high) { return new Value(Value.Kind.PSI_RANGE, low, high); }
    static Value torque(BigDecimal nominal, BigDecimal tolerance) { return new Value(Value.Kind.TORQUE_NM, nominal, tolerance); }

    /** One psi in bar, 0.0689475729 (NIST: 6.894757 kPa). */
    private static final BigDecimal BAR_PER_PSI = BigDecimal.valueOf(689_475_729L, 10);

    /** A printed psi figure in bar, rounded half up to one decimal: 45 psi is 3.1 bar, 50 psi is 3.4 bar. */
    static BigDecimal psiToBar(BigDecimal psi) {
        return psi.multiply(BAR_PER_PSI).setScale(1, java.math.RoundingMode.HALF_UP);
    }

    /** What one manual row shows besides its interval: a printed number (or none) and the instruction line. */
    static final class Spec {
        /** Null where the manual prints no number for the task (tire tread, steering). */
        final Value value; final Instruction instruction; final Source source;
        private Spec(Value value, Instruction instruction, Source source) {
            if (instruction == null || source == null) throw new IllegalArgumentException("spec");
            this.value = value; this.instruction = instruction; this.source = source;
        }
    }

    /**
     * One manual's numbers and its brake instruction, read from the same schedule table as the model's intervals
     * (pp. as {@link #build()} cites them). The tread, steering and battery lines are the same in every manual read.
     */
    private static final class Sheet {
        final Value pressure, stemTorque; final Instruction brake;
        Sheet(Value pressure, Value stemTorque, Instruction brake) {
            if (stemTorque == null || stemTorque.kind != Value.Kind.TORQUE_NM || pressure != null && pressure.kind != Value.Kind.PSI_RANGE
                    || brake != Instruction.BRAKE_NUT && brake != Instruction.BRAKE_DISC && brake != Instruction.BRAKE_BOTH) throw new IllegalArgumentException("sheet");
            this.pressure = pressure; this.stemTorque = stemTorque; this.brake = brake;
        }
    }

    /**
     * Each model's sheet, keyed by its name in lower case without spaces ("v40ipro" is the V40i Pro). Read on
     * 2026-12-01 from the same NAVEE PDFs {@link #build()} cites; every value is checked twice against the PDF's text.
     * A model with no sheet shows its intervals only.
     */
    private static final Map<String, Sheet> SHEETS = Collections.unmodifiableMap(sheets());

    private static Map<String, Sheet> sheets() {
        Map<String, Sheet> s = new HashMap<>();
        // GT3, GT3 Pro, GT3 Max, p. 09 (stem screw 3.0 ± 0.5 N·m) and p. 10 (screw-rod nut). No tire pressure in these manuals.
        sheet(s, new Sheet(null, torque(tenths(30), tenths(5)), Instruction.BRAKE_NUT), "gt3", "gt3pro", "gt3max");
        // ST3, ST3 Pro, p. 09 and p. 10, which has a disc brake and a mechanical one.
        sheet(s, new Sheet(null, torque(tenths(30), tenths(5)), Instruction.BRAKE_BOTH), "st3", "st3pro");
        // V25i Pro II/V40i Pro II/V50i Pro II, p. 09 and p. 10.
        sheet(s, new Sheet(null, torque(tenths(30), tenths(5)), Instruction.BRAKE_NUT), "v25iproii", "v40iproii", "v50iproii");
        // K100 series, p. 08 and p. 09 (air-free tires: no pressure).
        sheet(s, new Sheet(null, torque(tenths(30), tenths(5)), Instruction.BRAKE_NUT), "k100", "k100pro", "k100max");
        // S40, S60, p. 07 ("Inflate the tire until its pressure reaches 45-50 psi", stem screw 4.8 ± 0.2 N·m) and p. 08.
        sheet(s, new Sheet(psi(whole(45), whole(50)), torque(tenths(48), tenths(2)), Instruction.BRAKE_NUT), "s40", "s60");
        // V40i Pro/V50i Pro and V40i, p. 07 and p. 08 (disc brake).
        sheet(s, new Sheet(psi(whole(45), whole(50)), torque(tenths(48), tenths(2)), Instruction.BRAKE_DISC), "v40ipro", "v50ipro", "v40i");
        // V40 Pro, p. 05 and p. 06 (disc brake).
        sheet(s, new Sheet(psi(whole(45), whole(50)), torque(tenths(48), tenths(2)), Instruction.BRAKE_DISC), "v40pro");
        // V25, V25i Pro, p. 06 and p. 07.
        sheet(s, new Sheet(psi(whole(45), whole(50)), torque(tenths(48), tenths(2)), Instruction.BRAKE_NUT), "v25", "v25ipro");
        // S65C: none. Its PDF (NAVEE-Elecitric-Scooter-S65-User-Manual.pdf) could not be fetched again on 2026-12-01, so
        // nothing from it is shown until it is read.
        // TODO(UT5 Max): none yet. Its values come from the owner's printed manual, whose specifications page and p. 13
        // (battery storage) are not read yet; NAVEE's online UT5 Max PDF is a quick guide with no schedule. Once they are,
        // add one reviewed line here, for example (values to be read, not these):
        //   sheet(s, new Sheet(null, torque(tenths(<N·m × 10>), tenths(<± × 10>)), Instruction.<its brake>), "ut5max");
        // Its schedule (pp. 14-15) has no tire pressure row, so a pressure from the specifications page would show only
        // once a TIRE_PRESSURE interval exists for it; and a wording no manual above uses needs its own Instruction.
        return s;
    }

    private static void sheet(Map<String, Sheet> sheets, Sheet sheet, String... keys) {
        for (String key : keys) if (sheets.put(key, sheet) != null) throw new IllegalArgumentException(key);
    }

    /** A model name as a sheet key: lower case, no spaces ("UT5 MAX" is "ut5max"). */
    static String sheetKey(String model) {
        StringBuilder key = new StringBuilder();
        if (model != null) for (int i = 0; i < model.length(); i++) if (!Character.isWhitespace(model.charAt(i))) key.append(Character.toLowerCase(model.charAt(i)));
        return key.toString();
    }

    /** The sheet keys, for tests: every one names a model in the table. */
    static Set<String> sheetKeys() { return SHEETS.keySet(); }

    /**
     * What the manual prints for this interval's task: its number and instruction, cited by the interval's own page
     * (the same schedule row). Null for a model without a sheet, and for a task the manual has no line for.
     */
    static Spec spec(Interval interval) {
        Sheet sheet = interval == null ? null : SHEETS.get(sheetKey(interval.model));
        if (sheet == null) return null;
        switch (interval.task) {
            case TIRE_PRESSURE: return sheet.pressure == null ? null : new Spec(sheet.pressure, Instruction.INFLATE, interval.source);
            case TIRE_TREAD: return new Spec(null, Instruction.TREAD, interval.source);
            case BOLTS_FOLDING: return new Spec(sheet.stemTorque, Instruction.STEM_SCREW, interval.source);
            case BRAKES: return new Spec(null, sheet.brake, interval.source);
            case STEERING: return new Spec(null, Instruction.STEERING, interval.source);
            // "turn it on to charge every 60 days": the one battery line kept (see build()), 60 days in every manual read.
            case BATTERY_STORAGE: return interval.days == 60 ? new Spec(null, Instruction.BATTERY, interval.source) : null;
            default: return null;
        }
    }

    private MaintenanceDefaults() { }

    static List<Interval> table() { return TABLE; }

    /** A null or blank name is an unknown model. */
    static Result forModel(String model) { return forModel(model, TABLE); }

    static Result forModel(String model, List<Interval> table) {
        if (model == null || model.trim().isEmpty()) return new Result(Kind.UNKNOWN_MODEL, Collections.<Interval>emptyList());
        List<Interval> found = new ArrayList<>();
        // Case-blind: a scooter's own name reads "UT5 MAX", the model list says "UT5 Max".
        for (Interval interval : table) if (interval.model.equalsIgnoreCase(model.trim())) found.add(interval);
        return found.isEmpty() ? new Result(Kind.NOT_LISTED, found) : new Result(Kind.LISTED, found);
    }

    private static String required(String value, String what) {
        if (value == null || value.trim().isEmpty()) throw new IllegalArgumentException(what);
        return value;
    }
}
